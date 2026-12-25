//
//  LayoutAwareExtractor.swift
//  OpenIntelligence
//
//  Layout-aware PDF text extraction using spatial clustering.
//  Properly handles multi-column layouts by detecting columns algorithmically
//  and reading in correct order (left→right within rows, top→bottom within columns).
//
//  Key insight: PDF text is stored spatially, not in reading order. We must
//  reconstruct reading order from bounding box positions using clustering.
//

import CoreImage
import Foundation
import PDFKit
import Vision
import os

// MARK: - Text Block with Spatial Info

/// A text block with its bounding box for spatial analysis
struct TextBlock: Sendable {
    let text: String
    let boundingBox: CGRect  // Normalized 0-1 coordinates
    let confidence: Float
    let pageNumber: Int
    let id = UUID()

    /// Center X coordinate for column detection
    nonisolated var centerX: CGFloat { boundingBox.midX }

    /// Left edge for line-level ordering
    nonisolated var minX: CGFloat { boundingBox.minX }

    /// Top Y coordinate for vertical ordering (Vision uses bottom-left origin)
    nonisolated var topY: CGFloat { boundingBox.maxY }

    /// Height for line grouping
    nonisolated var height: CGFloat { boundingBox.height }
}

// MARK: - Column Detection

/// Detected column in a document
struct DetectedColumn: Sendable {
    let index: Int
    let xRange: ClosedRange<CGFloat>  // X coordinate range
    var blocks: [TextBlock]

    /// Sort blocks top-to-bottom within this column
    mutating func sortByReadingOrder() {
        blocks.sort { $0.topY > $1.topY }  // Higher Y = higher on page
    }
}

// MARK: - Layout Analysis Result

struct LayoutAnalysisResult: Sendable {
    let pageNumber: Int
    let columns: [DetectedColumn]
    let tables: [TableRegion]
    let readingOrderText: String
    let rawBlocks: [TextBlock]

    /// Number of columns detected
    nonisolated var columnCount: Int { columns.count }

    /// Whether this is a multi-column layout
    nonisolated var isMultiColumn: Bool { columns.count > 1 }
}

/// A detected table region (for special handling)
struct TableRegion: Sendable {
    let boundingBox: CGRect
    let rows: [[String]]
    let pageNumber: Int

    nonisolated var topY: CGFloat { boundingBox.maxY }
    nonisolated var minX: CGFloat { boundingBox.minX }
}

// MARK: - Layout-Aware Extractor

/// Extracts text from PDFs using spatial analysis for correct reading order
actor LayoutAwareExtractor {

    static let shared = LayoutAwareExtractor()
    private nonisolated static let visionRenderContext = CIContext(options: [.cacheIntermediates: false])
    private nonisolated static let renderLock = OSAllocatedUnfairLock()

    private init() {}

    // MARK: - Configuration

    /// Minimum gap between columns (as fraction of page width)
    private let columnGapThreshold: CGFloat = 0.03

    /// Minimum column width (as fraction of page width)
    private let minColumnWidth: CGFloat = 0.15

    /// Vertical tolerance for grouping text on same line
    private let lineToleranceRatio: CGFloat = 0.5  // % of average line height

    /// Minimum confidence for text recognition
    private let minConfidence: Float = 0.5

    private struct ReadingElement: Sendable {
        let text: String
        let topY: CGFloat
        let minX: CGFloat
    }

    // MARK: - Public API

    /// Extract text from a PDF page with layout awareness
    /// - Parameters:
    ///   - image: Rendered page image
    ///   - pageNumber: 1-indexed page number
    /// - Returns: Layout analysis with proper reading order
    /// `textLayerWords` are the page's own words where its PDF text layer is good: each block Vision finds is read from
    /// them when the two readings agree (5.8). On a page with a perfect text layer that the layout pass calls
    /// multi-column, its reading-order text was OCR's, so a header read "Int. J. lest. ocl." on one page and "Int. J.
    /// Test. Sci." on the next, and every misread was stored.
    func extractWithLayout(
        from image: CIImage, pageNumber: Int, textLayerWords: [TextLayerWord] = []
    ) async throws
        -> LayoutAnalysisResult
    {
        Log.info(
            "[LayoutAwareExtractor] 🔍 Analyzing page \(pageNumber) layout (image: \(Int(image.extent.width))×\(Int(image.extent.height)))",
            category: .ingestion)

        // Report ANE activity to HUD (Vision uses Neural Engine for text recognition)
        Task { @MainActor in
            HardwareTelemetryState.shared.pulse(.reranking, intensity: 0.7, duration: 0.4)
        }

        // Step 1: Get all text blocks with bounding boxes using Vision
        var blocks = try await recognizeTextBlocks(in: image, pageNumber: pageNumber)
        if !textLayerWords.isEmpty {
            blocks = blocks.map { block in
                guard let layer = StructuredDocumentParser.textLayerText(in: block.boundingBox, words: textLayerWords),
                    StructuredDocumentParser.textLayerAgreesForParagraph(layer, withVision: block.text)
                else { return block }
                return TextBlock(
                    text: layer, boundingBox: block.boundingBox, confidence: block.confidence,
                    pageNumber: block.pageNumber)
            }
        }

        // Every text-layer word reaches the page's text (5.8). Vision's blocks hold only what it recognised with
        // confidence 0.5 or more, and the text layer was read only inside them, so a word in no block was lost: on
        // fbioe-12-1379574 p12 a table row stored "Medium 21.2 2.0" of "Medium - - - 43.2 33.6 21.2 2.0", and its
        // reference pages lost 55 and 62 numbers (2026-11-12). The words no block holds come back as blocks of their
        // own, in place, by the coverage rule the whole-page path uses (`StructuredDocumentParser.uncoveredBlocks`):
        // a word counts as held when a block's box holds its anchor point and the block's text has its tokens.
        var recoveredBlocks: [TextBlock] = []
        if !textLayerWords.isEmpty {
            let regions = blocks.map {
                StructuredDocumentParser.CoveredRegion(
                    box: $0.boundingBox, words: StructuredDocumentParser.coverageTokens($0.text))
            }
            // A recovered run of four or more words whose words the page's blocks already hold (three quarters of
            // them) is not lost text: the box test missed a line its block holds, often read by Vision with a
            // misread word, and adding it again moved the line out of its paragraph (oncotarget-07-17393 p2, p10,
            // p11 and ijms-21-03624 p21 lost 5 passing sentences in the first run, 2026-11-12). Shorter runs, such as
            // a table's numbers, are always kept.
            func sequence(_ text: String) -> [String] {
                let folded = OCRConfiguration.markingScriptsAndFractions(text).precomposedStringWithCompatibilityMapping
                return folded.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            }
            let held = Set(blocks.flatMap { sequence($0.text) })
            let recovered = StructuredDocumentParser.uncoveredBlocks(items: textLayerWords, regions: regions).filter {
                let run = sequence($0.text)
                return run.count < 4 || Double(run.filter(held.contains).count) < Double(run.count) * 0.75
            }
            if !recovered.isEmpty {
                recoveredBlocks = recovered.map {
                    TextBlock(text: $0.text, boundingBox: $0.box, confidence: 1.0, pageNumber: pageNumber)
                }
                Log.info(
                    "[LayoutAwareExtractor] Page \(pageNumber): \(recovered.count) text-layer block(s) no Vision block held, kept",
                    category: .ingestion)
            }
        }

        Log.debug(
            "[LayoutAwareExtractor] Page \(pageNumber): Vision returned \(blocks.count) text blocks",
            category: .ingestion)

        // Log some sample block positions for debugging
        if blocks.count > 0 {
            let sampleBlocks = Array(blocks.prefix(5))
            for (i, block) in sampleBlocks.enumerated() {
                Log.debug(
                    "[LayoutAwareExtractor] Block \(i): X=\(String(format: "%.2f", block.boundingBox.minX))-\(String(format: "%.2f", block.boundingBox.maxX)), text='\(block.text.prefix(30))'",
                    category: .ingestion)
            }
        }

        // A page Vision found nothing on keeps its text-layer words as its blocks.
        if blocks.isEmpty {
            blocks = recoveredBlocks
            recoveredBlocks = []
        }
        guard !blocks.isEmpty else {
            return LayoutAnalysisResult(
                pageNumber: pageNumber,
                columns: [],
                tables: [],
                readingOrderText: "",
                rawBlocks: []
            )
        }

        // Step 2: Detect tables (they need special handling)
        let (tableRegions, nonTableBlocks) = detectAndSeparateTables(blocks: blocks, pageNumber: pageNumber)

        // Step 3: Detect columns using spatial clustering
        var columns = detectColumns(from: nonTableBlocks)

        // The recovered text-layer blocks join the column their centre falls in after the columns are found, not
        // before: added before, a page number or header line on 82 pages changed the columns found, and five sentences
        // that read correctly before came apart (oncotarget-07-17393 p2, p10, p11; ijms-21-03624 p21; 2026-11-12).
        if !recoveredBlocks.isEmpty, columns.isEmpty {
            columns = [DetectedColumn(index: 0, xRange: 0...1, blocks: [])]
        }
        if !recoveredBlocks.isEmpty {
            for block in recoveredBlocks {
                let x = block.boundingBox.midX
                let target =
                    columns.indices.first { columns[$0].xRange.contains(x) }
                    ?? columns.indices.min {
                        abs((columns[$0].xRange.lowerBound + columns[$0].xRange.upperBound) / 2 - x)
                            < abs((columns[$1].xRange.lowerBound + columns[$1].xRange.upperBound) / 2 - x)
                    }!
                columns[target].blocks.append(block)
            }
        }

        // Step 4: Sort blocks within each column by reading order (top to bottom)
        for i in columns.indices {
            columns[i].blocks.sort { $0.topY > $1.topY }  // Higher Y = higher on page
        }

        // Step 5: Build reading order text
        let readingOrderText = buildReadingOrderText(columns: columns, tables: tableRegions)

        Log.info(
            "[LayoutAwareExtractor] Page \(pageNumber): \(columns.count) columns detected, \(blocks.count) blocks, \(tableRegions.count) tables",
            category: .ingestion)

        return LayoutAnalysisResult(
            pageNumber: pageNumber,
            columns: columns,
            tables: tableRegions,
            readingOrderText: readingOrderText,
            rawBlocks: blocks
        )
    }

    /// Extract text from a PDFPage using native PDFKit with layout enhancement
    func extractWithLayout(from page: PDFPage, pageNumber: Int) async throws -> LayoutAnalysisResult {
        // Get text with selection for bounding boxes
        let blocks = extractBlocksFromPDFPage(page, pageNumber: pageNumber)

        guard !blocks.isEmpty else {
            // Fallback to simple string if no blocks detected
            let simpleText = page.string ?? ""
            return LayoutAnalysisResult(
                pageNumber: pageNumber,
                columns: [DetectedColumn(index: 0, xRange: 0...1, blocks: [])],
                tables: [],
                readingOrderText: simpleText,
                rawBlocks: []
            )
        }

        // Same column detection as Vision path
        let (tableRegions, nonTableBlocks) = detectAndSeparateTables(blocks: blocks, pageNumber: pageNumber)
        var columns = detectColumns(from: nonTableBlocks)

        // Sort blocks within each column by reading order (top to bottom)
        for i in columns.indices {
            columns[i].blocks.sort { $0.topY > $1.topY }  // Higher Y = higher on page
        }

        let readingOrderText = buildReadingOrderText(columns: columns, tables: tableRegions)

        return LayoutAnalysisResult(
            pageNumber: pageNumber,
            columns: columns,
            tables: tableRegions,
            readingOrderText: readingOrderText,
            rawBlocks: blocks
        )
    }

    // MARK: - Vision Text Recognition

    private func recognizeTextBlocks(in image: CIImage, pageNumber: Int) async throws -> [TextBlock] {
        // Capture actor-isolated value before entering nonisolated context
        let minConf = self.minConfidence
        let renderedCG = Self.renderLock.withLock {
            let img = Self.visionRenderContext.createCGImage(image, from: image.extent)
            _ = img?.dataProvider?.data
            return img
        }

        guard let cgImage = renderedCG else {
            throw NSError(
                domain: "LayoutAwareExtractor",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to materialize page image for layout OCR"]
            )
        }

        // Use actor-based async throttle to avoid priority inversion warnings
        // VisionOCRThrottle.perform uses AsyncSemaphore internally
        return try await VisionOCRThrottle.perform {
            // Use autoreleasepool to force Vision object cleanup within throttle window
            // This prevents cross-thread deallocation races on Mac
            try autoreleasepool { () -> [TextBlock] in
                // Stays on `VNRecognizeTextRequest` (5.7). Scanned pages are read by `RecognizeDocumentsRequest`
                // (`StructuredDocumentParser`); this is one of the older request's remaining uses, which move to Vision's Swift
                // `RecognizeTextRequest` together, checked against the OCR fixtures in IngestionFormatCoverageTests, not one
                // at a time (roadmap row "Vision: DataDetection results are computed and thrown away, and VisionKit is never
                // imported").
                let request = VNRecognizeTextRequest()

                // === GPU/ANE OPTIMIZED CONFIGURATION ===
                request.revision = VNRecognizeTextRequestRevision3
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                request.recognitionLanguages = ["en-US", "en-GB", "es-ES", "fr-FR", "de-DE"]
                request.minimumTextHeight = 0.0

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try handler.perform([request])

                guard let observations = request.results else {
                    return []
                }

                // Extract ALL data from observations NOW before they're released
                return observations.compactMap { observation -> TextBlock? in
                    guard observation.confidence >= minConf,
                        !LayoutAwareExtractor.isMarginStrip(observation.boundingBox),
                        let text = observation.topCandidates(1).first?.string,
                        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    else {
                        return nil
                    }

                    return TextBlock(
                        text: String(text),  // Force copy
                        boundingBox: observation.boundingBox,
                        confidence: observation.confidence,
                        pageNumber: pageNumber
                    )
                }
            }
        }
    }

    // MARK: - PDFKit Block Extraction

    private func extractBlocksFromPDFPage(_ page: PDFPage, pageNumber: Int) -> [TextBlock] {
        guard let pageText = page.string, !pageText.isEmpty else {
            return []
        }

        var blocks: [TextBlock] = []
        let pageBounds = page.bounds(for: .mediaBox)

        // Use PDFPage's selection API to get character positions
        // We'll build blocks by finding continuous text regions

        // Strategy: Get selections for each line and use their bounds
        let lines = pageText.components(separatedBy: .newlines)
        var searchStart = pageText.startIndex

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            guard !trimmedLine.isEmpty else { continue }

            // Find this line in the page
            if let range = pageText.range(of: trimmedLine, range: searchStart..<pageText.endIndex),
                let selection = page.selection(for: NSRange(range, in: pageText))
            {

                let bounds = selection.bounds(for: page)

                // Normalize to 0-1 coordinates
                let normalizedBounds = CGRect(
                    x: bounds.minX / pageBounds.width,
                    y: bounds.minY / pageBounds.height,
                    width: bounds.width / pageBounds.width,
                    height: bounds.height / pageBounds.height
                )
                if Self.isMarginStrip(normalizedBounds) {
                    searchStart = range.upperBound
                    continue
                }

                blocks.append(
                    TextBlock(
                        text: trimmedLine,
                        boundingBox: normalizedBounds,
                        confidence: 1.0,  // Native text is high confidence
                        pageNumber: pageNumber
                    ))

                searchStart = range.upperBound
            }
        }

        return blocks
    }

    /// Whether a text box is a strip of text set sideways along the page (5.7): far taller than it
    /// is wide, and at the left or right edge or running most of the page's height. Publishers
    /// print a download notice or a journal's name that way, and it was read into the page's
    /// text, where it could open a column or become a section heading. Measured on 2026-10-14 with
    /// Vision on a journal article's pages, rendered at the app's scale: the notice down the right
    /// edge of pages 2 to 8 was one box 0.011 to 0.013 of the page wide and 0.958 tall, at x 0.968
    /// to 0.981; rotated labels inside a figure (0.015 by 0.042, 0.013 by 0.094) and every body
    /// line stay. Boxes are in Vision's normalized page coordinates.
    nonisolated static func isMarginStrip(_ box: CGRect) -> Bool {
        guard box.height > box.width * 3 else { return false }
        return box.minX < 0.06 || box.maxX > 0.94 || box.height > 0.5
    }

    // MARK: - Column Detection Algorithm

    /// The column a line belongs to: the last one that starts at or before its left edge, with 2% of the page's width to
    /// spare, and the first for a line further left than every column. Such a line joined no column and was lost, and a
    /// line just left of the second column was in both (2026-12-24).
    nonisolated static func columnIndex(leftEdge: CGFloat, columnStarts: [CGFloat]) -> Int {
        columnStarts.lastIndex { leftEdge >= $0 - 0.02 } ?? 0
    }

    /// Detect columns using X-coordinate histogram clustering
    /// Uses LEFT EDGE of bounding boxes for more reliable column detection
    private func detectColumns(from blocks: [TextBlock]) -> [DetectedColumn] {
        guard !blocks.isEmpty else { return [] }

        // Use LEFT EDGE (minX) not center - more reliable for column detection
        // because left-aligned text in columns has consistent left edges
        let leftEdges = blocks.map { $0.boundingBox.minX }.sorted()

        // Build histogram of left edges to find column starts
        // Columns show up as peaks in the histogram
        let binWidth: CGFloat = 0.02  // 2% of page width per bin
        var histogram: [Int: Int] = [:]  // bin -> count

        for edge in leftEdges {
            let bin = Int(edge / binWidth)
            histogram[bin, default: 0] += 1
        }

        // Find peaks (bins with significant counts)
        let threshold = max(3, blocks.count / 20)  // At least 3 blocks or 5% of total
        let peaks = histogram.filter { $0.value >= threshold }
            .keys.sorted()
            .map { CGFloat($0) * binWidth }

        Log.debug(
            "[LayoutAwareExtractor] Found \(peaks.count) column left-edge peaks at X: \(peaks.map { String(format: "%.2f", $0) })",
            category: .ingestion)

        // If we found clear column starts, use them as boundaries
        if peaks.count >= 2 {
            // Check if peaks are sufficiently separated (>20% page width apart)
            var columnStarts: [CGFloat] = [peaks[0]]
            for peak in peaks.dropFirst() {
                if peak - columnStarts.last! > 0.20 {
                    columnStarts.append(peak)
                }
            }

            if columnStarts.count >= 2 {
                // Create columns from detected starts
                var columns: [DetectedColumn] = []
                for (idx, start) in columnStarts.enumerated() {
                    let end: CGFloat = idx + 1 < columnStarts.count ? columnStarts[idx + 1] - 0.01 : 1.0

                    let columnBlocks = blocks.filter {
                        Self.columnIndex(leftEdge: $0.boundingBox.minX, columnStarts: columnStarts) == idx
                    }

                    if !columnBlocks.isEmpty {
                        columns.append(
                            DetectedColumn(
                                index: columns.count,
                                xRange: start...end,
                                blocks: columnBlocks
                            ))
                    }
                }

                if columns.count >= 2 {
                    Log.info("[LayoutAwareExtractor] ✅ Detected \(columns.count)-column layout", category: .ingestion)
                    return columns
                }
            }
        }

        // Fallback: gap-based detection using centers
        let xCenters = blocks.map { $0.centerX }.sorted()

        // Find gaps in X distribution that indicate column boundaries
        var gaps: [(position: CGFloat, size: CGFloat)] = []
        for i in 1..<xCenters.count {
            let gap = xCenters[i] - xCenters[i - 1]
            if gap > columnGapThreshold {
                let gapCenter = (xCenters[i] + xCenters[i - 1]) / 2
                gaps.append((position: gapCenter, size: gap))
            }
        }

        // Sort gaps by size (largest gaps are most likely column boundaries)
        let significantGaps =
            gaps
            .filter { $0.size > columnGapThreshold }
            .sorted { $0.size > $1.size }

        // Create column boundaries
        var boundaries: [CGFloat] = [0.0]
        for gap in significantGaps.prefix(3) {  // Max 4 columns
            boundaries.append(gap.position)
        }
        boundaries.append(1.0)
        boundaries.sort()

        // Remove columns that are too narrow
        var validBoundaries: [CGFloat] = [boundaries[0]]
        for i in 1..<boundaries.count {
            if boundaries[i] - validBoundaries.last! >= minColumnWidth {
                validBoundaries.append(boundaries[i])
            }
        }
        if validBoundaries.last! < 1.0 {
            validBoundaries.append(1.0)
        }

        // Assign blocks to columns
        var columns: [DetectedColumn] = []
        for i in 0..<(validBoundaries.count - 1) {
            let xMin = validBoundaries[i]
            let xMax = validBoundaries[i + 1]

            let columnBlocks = blocks.filter { block in
                block.centerX >= xMin && block.centerX < xMax
            }

            if !columnBlocks.isEmpty {
                columns.append(
                    DetectedColumn(
                        index: columns.count,
                        xRange: xMin...xMax,
                        blocks: columnBlocks
                    ))
            }
        }

        // If no columns detected (single column layout), use all blocks
        if columns.isEmpty {
            columns.append(
                DetectedColumn(
                    index: 0,
                    xRange: 0...1,
                    blocks: blocks
                ))
        }

        return columns
    }

    // MARK: - Table Detection

    /// Detect table regions and separate from regular text
    private func detectAndSeparateTables(blocks: [TextBlock], pageNumber: Int) -> ([TableRegion], [TextBlock]) {
        guard blocks.count >= 4 else { return ([], blocks) }

        let avgHeight = blocks.map { $0.height }.reduce(0, +) / CGFloat(blocks.count)
        let lineThreshold = max(0.015, avgHeight * lineToleranceRatio)

        // Row-then-left-to-right, expressed as a transitive comparison.
        //
        // The intent here is legitimate, unlike the reading-order sort this file also
        // carried: blocks on the same visual row *should* order left to right. But
        // writing that as `abs(lhs.topY - rhs.topY) > threshold` inside the comparator
        // is not a strict weak ordering — three blocks stepping down by half a
        // threshold each make the outer pair ordered while both inner pairs compare
        // equal — and `sorted(by:)` is documented as producing an unspecified result
        // when given one.
        //
        // Quantising into row buckets keeps the grouping and makes the comparison
        // transitive, so the same page sorts the same way every time.
        let sortedBlocks = blocks.sorted { lhs, rhs in
            let lhsRow = (lhs.topY / lineThreshold).rounded(.down)
            let rhsRow = (rhs.topY / lineThreshold).rounded(.down)
            if lhsRow != rhsRow { return lhsRow > rhsRow }
            return lhs.minX < rhs.minX
        }

        var rows: [[TextBlock]] = []
        var currentRow: [TextBlock] = []
        var currentY: CGFloat?

        func flushRow() {
            guard !currentRow.isEmpty else { return }
            rows.append(currentRow.sorted { $0.minX < $1.minX })
            currentRow.removeAll(keepingCapacity: true)
        }

        for block in sortedBlocks {
            if let previousY = currentY, abs(block.topY - previousY) >= lineThreshold {
                flushRow()
            }
            currentRow.append(block)
            currentY = block.topY
        }
        flushRow()

        var tables: [TableRegion] = []
        var tableBlockIDs: Set<UUID> = []
        var rowIndex = 0

        while rowIndex < rows.count {
            let columnCount = rows[rowIndex].count

            guard columnCount >= 2 else {
                rowIndex += 1
                continue
            }

            var tableRows: [[TextBlock]] = [rows[rowIndex]]
            var nextIndex = rowIndex + 1

            while nextIndex < rows.count {
                let nextColumnCount = rows[nextIndex].count
                if nextColumnCount >= 2 && abs(nextColumnCount - columnCount) <= 1 {
                    tableRows.append(rows[nextIndex])
                    nextIndex += 1
                } else {
                    break
                }
            }

            if tableRows.count >= 2,
                hasConsistentColumnAlignment(tableRows),
                shouldTreatAsTable(tableRows, totalBlockCount: blocks.count)
            {
                let allTableBlocks = tableRows.flatMap { $0 }
                let minX = allTableBlocks.map(\.minX).min() ?? 0
                let maxX = allTableBlocks.map { $0.boundingBox.maxX }.max() ?? 1
                let minY = allTableBlocks.map { $0.boundingBox.minY }.min() ?? 0
                let maxY = allTableBlocks.map(\.topY).max() ?? 1

                tables.append(
                    TableRegion(
                        boundingBox: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY),
                        rows: tableRows.map { $0.map(\.text) },
                        pageNumber: pageNumber
                    ))

                for block in allTableBlocks {
                    tableBlockIDs.insert(block.id)
                }

                Log.debug(
                    "[LayoutAwareExtractor] Page \(pageNumber): detected table with \(tableRows.count) rows × \(columnCount) columns",
                    category: .ingestion
                )
            }

            rowIndex = nextIndex
        }

        let remaining = blocks.filter { !tableBlockIDs.contains($0.id) }
        return (tables, remaining)
    }

    // MARK: - Reading Order Construction

    /// Build text in proper reading order from detected columns
    /// Orders two already-line-grouped elements within a column: down the page, then
    /// left to right only for an exact vertical tie.
    ///
    /// This replaces an epsilon comparison that was both wrong and **not a strict weak
    /// ordering**:
    ///
    /// ```swift
    /// if abs(lhs.topY - rhs.topY) > 0.02 { return lhs.topY > rhs.topY }
    /// return lhs.minX < rhs.minX
    /// ```
    ///
    /// Two defects, and the second is why the output was undefined rather than merely
    /// imprecise.
    ///
    /// **The threshold was larger than the thing it was comparing.** A journal page
    /// carries roughly 55 lines, so consecutive lines sit about 0.015 apart in
    /// normalised coordinates — under 0.02. The vertical test therefore never fired
    /// between adjacent lines and `minX` decided their order instead, which is
    /// meaningless inside a single column: it sorts by left edge, so an indented or
    /// hyphenated line jumps ahead of the line above it.
    ///
    /// **It was non-transitive.** With lines at 0.500, 0.485 and 0.470, the first two
    /// compare "equal" and so do the last two, yet the outer pair compares ordered.
    /// A comparator that does that is not a strict weak ordering, and `sorted(by:)`
    /// is documented as producing an unspecified result when given one.
    ///
    /// Device evidence, 2026-08-24: Vision's transcript for page 1 read
    /// "…dynamics that regulate diverse aspects of motivation-related behavior.
    /// Dopamine and serotonin transiently modulate moment-to-moment behavior at
    /// timescales ranging from sub-second to minutes…" while the stored text emitted
    /// those lines in the order 2, 1, 4, 3. No text was lost and nothing was read
    /// across a gutter — every word was present and correctly recognised, in the wrong
    /// order, which is why a printable-ratio and entropy gate passed it and why
    /// language detection reported non-English on scrambled word sequences.
    ///
    /// No epsilon is needed here at all: `groupBlocksByLine` has already collapsed a
    /// physical line into one element using a tolerance derived from real glyph
    /// height, so two distinct elements are two distinct lines by construction.
    nonisolated static func readingOrderPrecedes(
        lhsTopY: CGFloat, lhsMinX: CGFloat,
        rhsTopY: CGFloat, rhsMinX: CGFloat
    ) -> Bool {
        if lhsTopY != rhsTopY { return lhsTopY > rhsTopY }
        return lhsMinX < rhsMinX
    }

    private func buildReadingOrderText(columns: [DetectedColumn], tables: [TableRegion]) -> String {
        let sortedColumns = columns.sorted { $0.xRange.lowerBound < $1.xRange.lowerBound }
        guard !sortedColumns.isEmpty else {
            return
                tables
                .sorted {
                    Self.readingOrderPrecedes(lhsTopY: $0.topY, lhsMinX: $0.minX, rhsTopY: $1.topY, rhsMinX: $1.minX)
                }
                .map(renderTableText)
                .joined(separator: "\n\n")
        }

        var renderedSections: [String] = []
        var assignedTableIndexes = Set<Int>()

        // In true multi-column layouts, prose should stay within each column's reading flow.
        // Only order elements vertically inside a column, then move to the next column.
        for column in sortedColumns {
            var elements: [ReadingElement] = []

            // Group blocks by approximate Y position (same line)
            let lineGroups = groupBlocksByLine(column.blocks)

            // Sort line groups top-to-bottom
            let sortedLines = lineGroups.sorted { $0.key > $1.key }  // Higher Y = top

            for (_, lineBlocks) in sortedLines {
                // Sort blocks within line left-to-right
                let sortedLineBlocks = lineBlocks.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                let lineText = sortedLineBlocks.map { $0.text }.joined(separator: " ")
                let trimmedLine = lineText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedLine.isEmpty else { continue }

                elements.append(
                    ReadingElement(
                        text: trimmedLine,
                        topY: sortedLineBlocks.map(\.topY).max() ?? 0,
                        minX: sortedLineBlocks.map(\.minX).min() ?? 0
                    ))
            }

            for (tableIndex, table) in tables.enumerated()
            where assignedColumnIndex(for: table, columns: sortedColumns) == column.index {
                assignedTableIndexes.insert(tableIndex)
                elements.append(
                    ReadingElement(
                        text: renderTableText(table),
                        topY: table.topY,
                        minX: table.minX
                    ))
            }

            let orderedElements = elements.sorted {
                Self.readingOrderPrecedes(lhsTopY: $0.topY, lhsMinX: $0.minX, rhsTopY: $1.topY, rhsMinX: $1.minX)
            }

            let columnText =
                orderedElements
                .map(\.text)
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if !columnText.isEmpty {
                renderedSections.append(columnText)
            }
        }

        let orphanTables = tables.enumerated()
            .filter { !assignedTableIndexes.contains($0.offset) }
            .sorted {
                Self.readingOrderPrecedes(
                    lhsTopY: $0.element.topY, lhsMinX: $0.element.minX,
                    rhsTopY: $1.element.topY, rhsMinX: $1.element.minX
                )
            }
            .map { renderTableText($0.element) }

        renderedSections.append(contentsOf: orphanTables)
        return renderedSections.joined(separator: "\n\n")
    }

    private func assignedColumnIndex(for table: TableRegion, columns: [DetectedColumn]) -> Int? {
        guard !columns.isEmpty else { return nil }

        // Wide tables often span the page and shouldn't be forced into a single column flow.
        if columns.count > 1 && table.boundingBox.width >= 0.7 {
            return nil
        }

        let overlappingColumns = columns.compactMap { column -> (index: Int, overlap: CGFloat, distance: CGFloat)? in
            let overlap = horizontalOverlapWidth(between: table.boundingBox, and: column.xRange)
            guard overlap > 0 else { return nil }

            let columnMidX = (column.xRange.lowerBound + column.xRange.upperBound) / 2
            let distance = abs(table.boundingBox.midX - columnMidX)
            return (index: column.index, overlap: overlap, distance: distance)
        }

        if let bestOverlap = overlappingColumns.max(by: { lhs, rhs in
            if abs(lhs.overlap - rhs.overlap) > 0.001 {
                return lhs.overlap < rhs.overlap
            }
            return lhs.distance > rhs.distance
        }) {
            return bestOverlap.index
        }

        return columns.min(by: { lhs, rhs in
            let lhsMidX = (lhs.xRange.lowerBound + lhs.xRange.upperBound) / 2
            let rhsMidX = (rhs.xRange.lowerBound + rhs.xRange.upperBound) / 2
            return abs(table.boundingBox.midX - lhsMidX) < abs(table.boundingBox.midX - rhsMidX)
        })?.index
    }

    private func horizontalOverlapWidth(between rect: CGRect, and range: ClosedRange<CGFloat>) -> CGFloat {
        let overlapMin = max(rect.minX, range.lowerBound)
        let overlapMax = min(rect.maxX, range.upperBound)
        return max(0, overlapMax - overlapMin)
    }

    /// Group blocks that appear on the same line based on Y position
    private func groupBlocksByLine(_ blocks: [TextBlock]) -> [CGFloat: [TextBlock]] {
        guard !blocks.isEmpty else { return [:] }

        // Calculate average line height
        let avgHeight = blocks.map { $0.height }.reduce(0, +) / CGFloat(blocks.count)
        let lineTolerance = avgHeight * lineToleranceRatio

        var groups: [CGFloat: [TextBlock]] = [:]

        // Two things here are load-bearing and neither was true before 2026-08-24.
        //
        // 1. Blocks are consumed top-to-bottom rather than in whatever order Vision
        //    returned them, so a line's group is keyed by its own topmost block
        //    instead of by whichever block happened to arrive first.
        // 2. A block joins the *nearest* line within tolerance, chosen from sorted
        //    keys, rather than the first key `Dictionary.keys` happens to yield.
        //
        // `groups.keys.first { ... }` iterates in hash order, so when a block sat
        // within tolerance of more than one line it joined an arbitrary one. The
        // grouping therefore depended on input order and on the hash seed, which is
        // per-process: the same page could group differently between runs, and the
        // rendered lines came out transposed against the source.
        //
        // Device evidence, 2026-08-24. Vision's own transcript for page 1 reads
        // "…dynamics that regulate diverse aspects of motivation-related behavior.
        // Dopamine and serotonin transiently modulate moment-to-moment behavior at
        // timescales ranging from sub-second to minutes…" — correct and continuous.
        // What this function produced for the same page emitted those lines in the
        // order 2, 1, 4, 3: adjacent pairs swapped. The text was never lost or read
        // across the gutter; it was reordered here, which is why it survived a
        // printable-ratio and entropy quality gate and read as an extraction defect.
        for block in blocks.sorted(by: { $0.topY > $1.topY }) {
            let nearestKey = groups.keys
                .filter { abs($0 - block.topY) < lineTolerance }
                .sorted()
                .min(by: { abs($0 - block.topY) < abs($1 - block.topY) })

            if let key = nearestKey {
                groups[key]?.append(block)
            } else {
                groups[block.topY] = [block]
            }
        }

        return groups
    }

    private func hasConsistentColumnAlignment(_ rows: [[TextBlock]]) -> Bool {
        guard rows.count >= 2 else { return false }

        let referenceXs = rows[0].map(\.centerX)
        let alignmentThreshold: CGFloat = 0.05

        for row in rows.dropFirst() {
            let rowXs = row.map(\.centerX)
            var alignedCount = 0

            for x in rowXs {
                if referenceXs.contains(where: { abs($0 - x) < alignmentThreshold }) {
                    alignedCount += 1
                }
            }

            if alignedCount < max(1, row.count / 2) {
                return false
            }
        }

        return true
    }

    private func shouldTreatAsTable(_ rows: [[TextBlock]], totalBlockCount: Int) -> Bool {
        let cellTexts =
            rows
            .flatMap { $0 }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cellTexts.isEmpty else { return false }

        let maxColumns = rows.map(\.count).max() ?? 0
        let headerCells =
            rows.first?
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty } ?? []
        let headerLikeFirstRow =
            !headerCells.isEmpty
            && headerCells.allSatisfy {
                isShortTableCell($0) && $0.rangeOfCharacter(from: .decimalDigits) == nil
            }

        let numericCellRatio =
            Double(
                cellTexts.filter {
                    $0.rangeOfCharacter(from: .decimalDigits) != nil
                }.count) / Double(cellTexts.count)
        let shortCellRatio = Double(cellTexts.filter(isShortTableCell).count) / Double(cellTexts.count)
        let narrativeCellRatio = Double(cellTexts.filter(isNarrativeTableCell).count) / Double(cellTexts.count)
        let tableCoverage = Double(rows.flatMap { $0 }.count) / Double(max(1, totalBlockCount))

        let looksNarrativeColumns =
            maxColumns == 2
            && numericCellRatio < 0.15
            && narrativeCellRatio >= 0.5
            && !headerLikeFirstRow
        let looksTabular =
            maxColumns >= 3
            || numericCellRatio >= 0.2
            || headerLikeFirstRow
            || (shortCellRatio >= 0.7 && narrativeCellRatio <= 0.35)

        return looksTabular && !looksNarrativeColumns && tableCoverage >= 0.55
    }

    private func renderTableText(_ table: TableRegion) -> String {
        guard !table.rows.isEmpty else { return "" }

        var output = "[Table]\n"
        let firstRow = table.rows[0]
        output += "| " + firstRow.joined(separator: " | ") + " |\n"
        output += "|" + firstRow.map { _ in "---" }.joined(separator: "|") + "|\n"

        for row in table.rows.dropFirst() {
            output += "| " + row.joined(separator: " | ") + " |\n"
        }

        output += "[/Table]"
        return output
    }

    private func isShortTableCell(_ text: String) -> Bool {
        let wordCount = text.split(whereSeparator: \.isWhitespace).count
        return wordCount <= 4 && text.count <= 36
    }

    private func isNarrativeTableCell(_ text: String) -> Bool {
        let wordCount = text.split(whereSeparator: \.isWhitespace).count
        let punctuationCount = text.unicodeScalars.filter {
            CharacterSet(charactersIn: ".,;:!?").contains($0)
        }.count
        return wordCount >= 8 || punctuationCount >= 2
    }
}

// MARK: - Integration with DocumentProcessor

extension LayoutAwareExtractor {

    /// High-level extraction that combines layout analysis with structure detection
    /// Returns text optimized for RAG chunking
    func extractForRAG(from image: CIImage, nativeText: String?, pageNumber: Int) async throws -> String {
        // Try layout-aware extraction
        let layoutResult = try await extractWithLayout(from: image, pageNumber: pageNumber)

        Log.debug(
            "[LayoutAwareExtractor] Page \(pageNumber): \(layoutResult.rawBlocks.count) blocks, \(layoutResult.columnCount) columns detected",
            category: .ingestion)

        if !layoutResult.tables.isEmpty {
            Log.info(
                "[LayoutAwareExtractor] Page \(pageNumber): detected \(layoutResult.tables.count) table region(s), preserving layout-aware table reconstruction",
                category: .ingestion
            )
            return layoutResult.readingOrderText
        }

        // If we detected multiple columns, use our reading order
        if layoutResult.isMultiColumn {
            Log.info(
                "[LayoutAwareExtractor] Page \(pageNumber): ✅ Multi-column detected (\(layoutResult.columnCount) cols), using layout-aware order",
                category: .ingestion)
            // Log first 200 chars of reading order text for debugging
            let preview = String(layoutResult.readingOrderText.prefix(200))
            Log.debug(
                "[LayoutAwareExtractor] Page \(pageNumber) layout text preview: \(preview)...", category: .ingestion)
            return layoutResult.readingOrderText
        }

        // Single column - native text is probably fine
        if let native = nativeText, !native.isEmpty {
            Log.debug(
                "[LayoutAwareExtractor] Page \(pageNumber): Single column, using native text", category: .ingestion)
            return native
        }

        // Fall back to layout result
        return layoutResult.readingOrderText
    }
}
