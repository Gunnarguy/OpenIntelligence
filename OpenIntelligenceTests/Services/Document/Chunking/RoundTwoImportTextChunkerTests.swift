//
//  RoundTwoImportTextChunkerTests.swift
//  OpenIntelligenceTests
//
//  The section, the page and the size a passage is given by the chunker itself, not by its helpers (second round,
//  2026-12-24).
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoImportTextChunkerTests: XCTestCase {

    private func config(target: Int, min: Int, max: Int, overlap: Int) -> SemanticChunker.ChunkingConfig {
        var config = SemanticChunker.ChunkingConfig()
        config.targetSize = target
        config.minSize = min
        config.maxSize = max
        config.overlap = overlap
        config.useTopicDetection = false
        return config
    }

    // MARK: - Sections

    /// Lines of data under a heading are not headings, all the way through the chunker.
    func testLinesOfDataUnderAHeadingDoNotTakeItsPlace() {
        let sentence = "The samples were weighed twice a day and the mean of both readings was written down. "
        let body = ["0.34 ± 0.1 g/g", "65 kDa band", "187341 Included in the review"].map {
            String(repeating: sentence, count: 8) + "\n\($0)\n"
        }.joined()
        let chunks = SemanticChunker().chunkText(
            "## Results\n\n" + body + String(repeating: sentence, count: 8), documentId: UUID(),
            config: config(target: 80, min: 30, max: 120, overlap: 10))
        XCTAssertGreaterThan(chunks.count, 3)
        for chunk in chunks {
            XCTAssertEqual(chunk.metadata.sectionTitle, "Results", String(chunk.content.prefix(60)))
        }
    }

    /// Three sections, each longer than a passage: every passage carries its own section, not only the one that opens it.
    func testEveryPassageOfASectionCarriesItsHeading() {
        let sections = [
            ("Cleaning", "Wipe the casing with a damp cloth and let it dry before the next use."),
            ("Storage", "Keep the unit in a dry room away from direct sunlight and strong magnets."),
            ("Disposal", "Take the battery out and hand it in at a collection point near you."),
        ]
        let text = sections.map { title, sentence in
            "## \(title)\n\n" + Array(repeating: sentence, count: 20).joined(separator: " ")
        }.joined(separator: "\n\n")
        let chunks = SemanticChunker().chunkText(
            text, documentId: UUID(), config: config(target: 100, min: 40, max: 150, overlap: 0))
        for (title, sentence) in sections {
            let own = chunks.filter { chunk in
                chunk.content.contains(sentence) && !sections.contains { $0.1 != sentence && chunk.content.contains($0.1) }
            }
            XCTAssertGreaterThan(own.count, 1, title)
            for chunk in own { XCTAssertEqual(chunk.metadata.sectionTitle, title) }
        }
    }

    // MARK: - Pages

    /// A passage starts with the last words of the one before it, and was given the page those words are on.
    func testAPassageIsGivenThePageItsOwnTextStartsOn() throws {
        let first = Array(repeating: "Wipe the casing with a damp cloth and let it dry.", count: 12).joined(separator: " ")
        let second = Array(repeating: "Keep the unit in a dry room away from the sun.", count: 12).joined(separator: " ")
        let text = first + "\n\n" + second
        let start = text.index(text.startIndex, offsetBy: first.count + 2)
        let pages: [Int: Range<String.Index>] = [
            1: text.startIndex..<text.index(text.startIndex, offsetBy: first.count), 2: start..<text.endIndex,
        ]
        let chunks = SemanticChunker().chunkText(
            text, documentId: UUID(), config: config(target: 60, min: 20, max: 90, overlap: 15), pageNumbers: pages)
        XCTAssertGreaterThan(chunks.count, 2)
        var end = 0
        for chunk in chunks {
            // Its own text starts where the passage before it ended, after any spaces.
            var own = text.index(text.startIndex, offsetBy: max(end, chunk.metadata.startOffset))
            while own < text.endIndex, text[own].isWhitespace { own = text.index(after: own) }
            if own < text.endIndex { XCTAssertEqual(chunk.metadata.pageNumber, own < start ? 1 : 2) }
            end = max(end, chunk.metadata.endOffset)
        }
        XCTAssertEqual(chunks.last?.metadata.pageNumber, 2)
    }

    // MARK: - Size

    /// The passage size set for a library is the size its passages come out at. Read as a piece of a larger file, so no
    /// text is stored.
    func testTheSizeSetForALibrarySetsTheSizeOfItsPassages() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("round-two-chunks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("handbook.txt")
        // One sentence over and over: a passage may also end early where the topic changes, and with a number in each
        // sentence that happened often enough to hide the setting.
        let sentences = Array(repeating: "The crew checked the pump, wrote down the reading and closed the valve.", count: 200)
        try Data(sentences.joined(separator: " ").utf8).write(to: url)

        func averageWords(target: Int) async throws -> Int {
            let (_, chunks) = try await DocumentProcessor().processDocument(
                at: url,
                chunkOverride: DocumentProcessor.ChunkingOverride(strategy: nil, targetWordWindow: target, overlapWords: 0),
                textPiece: DocumentProcessor.TextPiece())
            let full = chunks.dropLast()
            XCTAssertFalse(full.isEmpty)
            return full.map { $0.text.split(separator: " ").count }.reduce(0, +) / Swift.max(full.count, 1)
        }
        let small = try await averageWords(target: 120)
        let large = try await averageWords(target: 260)
        XCTAssertGreaterThanOrEqual(small, 80)
        XCTAssertLessThanOrEqual(small, 170)
        XCTAssertGreaterThan(large, small + 40)
    }

    /// A file imported the moment the app opens is measured with the embedding model's tokenizer. Through 5.9 the
    /// tokenizer was still loading then, and an estimate of three characters a token cut this passage, 307 tokens
    /// against a limit of 430, in two.
    func testAPassageMeasuredWhileTheTokenizerLoadsStaysWhole() async throws {
        let text = Array(repeating: "The crew checked the pump, wrote down the reading and closed the valve.", count: 20)
            .joined(separator: " ")
        XCTAssertGreaterThan(text.count / 3, DocumentProcessor.safeTokenLimit, "the estimate would leave this whole too")
        let processor = DocumentProcessor()
        let passage = DocumentProcessor.ProcessedChunk(
            text: text, parentText: nil, metadata: ChunkMetadata(chunkIndex: 0, startPosition: 0, endPosition: text.count))
        let kept = await processor.enforceTokenLimitOnChunks([passage])
        XCTAssertEqual(kept.map(\.text), [text])
    }

    /// The embedder's count is the model's own from the first passage on. The estimate gives 474 for this one.
    func testTheEmbeddersCountWaitsForItsTokenizer() async {
        let text = String(repeating: "The crew checked the pump, wrote down the reading and closed the valve. ", count: 20)
        let provider = CoreMLSentenceEmbeddingProvider()
        await provider.waitForTokenizer()
        XCTAssertLessThan(provider.countTokens(text), text.count / 4)
    }
}
