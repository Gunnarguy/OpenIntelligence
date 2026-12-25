//
//  StreamingXMLProcessor.swift
//  OpenIntelligence
//
//  Streaming XML processor for large files (100MB+).
//  Uses SAX-style XMLParser to process element-by-element without loading the
//  entire file into memory. Produces pre-chunked text suitable for direct
//  embedding — no intermediate full-document String is ever created.
//
//  Apple Health export.xml special handling:
//  Instead of treating millions of identical <Record> elements as separate text,
//  aggregates them by type into statistical summary chunks:
//    "Heart Rate: 142,891 records (Jan 2020–Feb 2026), range 48–192 bpm, avg 72 bpm"
//  This converts 2.4GB of repetitive XML into ~50–200 dense, queryable chunks.
//  Every record is counted, but its own date and value are not kept, and neither are a
//  workout's <WorkoutStatistics> children.
//
//  Memory budget: ~100MB peak for any file size.
//

import Foundation

/// Streaming XML processor that never loads the full file into memory.
/// Produces pre-chunked text blocks suitable for direct semantic chunking.
nonisolated final class StreamingXMLProcessor: NSObject, XMLParserDelegate {

    // MARK: - Configuration

    /// Maximum chars to accumulate before flushing a chunk
    private let chunkCharLimit = 1200  // ~200 words → well under 310-word embedding limit

    /// Maximum number of output chunks (hard limit from architecture)
    private let maxOutputChunks: Int

    /// Whether the values of attributes are stored as text.
    private let keepsAttributes: Bool

    init(maxOutputChunks: Int = 50_000, keepsAttributes: Bool = true) {
        self.maxOutputChunks = maxOutputChunks
        self.keepsAttributes = keepsAttributes
        super.init()
    }

    /// `chunks` on the concurrent pool. A health export of 2 GB is minutes of reading, and on the main actor the screen
    /// stood still for them (2026-12-24).
    @concurrent
    static func chunksOffMainActor(
        ofXMLAt url: URL, progressHandler: @escaping @Sendable (String) -> Void
    ) async throws -> [StreamingXMLChunk] {
        try chunks(ofXMLAt: url, progressHandler: progressHandler)
    }

    /// Reads a large file, and once more without the values of its attributes when it needs more passages than the limit
    /// with them. That reading is kept, with a passage that says so, only when the text is a tenth or more of the file's
    /// content: 5.9 kept no attributes, and listed a file with everything in them as Complete (2026-12-24).
    static func chunks(
        ofXMLAt url: URL, maxOutputChunks: Int = 50_000, progressHandler: ((String) -> Void)? = nil
    ) throws -> [StreamingXMLChunk] {
        let processor = StreamingXMLProcessor(maxOutputChunks: maxOutputChunks)
        processor.progressHandler = progressHandler
        do {
            return try processor.processLargeXML(at: url)
        } catch DocumentProcessingError.tooManyPassages(let limit) {
            Log.warning(
                "[StreamingXML] More than \(limit) passages with attributes; reading the text without them", category: .ingestion)
            try Task.checkCancellation()
            // One fewer, for the passage that says what is missing.
            let textOnly = StreamingXMLProcessor(maxOutputChunks: maxOutputChunks - 1, keepsAttributes: false)
            textOnly.progressHandler = progressHandler
            guard let chunks = try? textOnly.processLargeXML(at: url), !chunks.isEmpty else {
                try Task.checkCancellation()
                throw DocumentProcessingError.tooManyPassages(limit: limit)
            }
            let kept = chunks.reduce(0) { $0 + $1.text.utf8.count }
            guard kept * 10 >= kept + textOnly.leftOutBytes else {
                throw DocumentProcessingError.tooManyPassages(limit: limit)
            }
            return chunks + [
                StreamingXMLChunk(text: attributesLeftOutNote(limit: limit), section: nil, index: chunks.count)
            ]
        }
    }

    /// The passage that tells a reader, and the model, what a file read without its attributes lacks.
    static func attributesLeftOutNote(limit: Int) -> String {
        "Note from OpenIntelligence, not part of this file: the values written inside its tags (its attributes) were left "
            + "out. With them it needs more than \(limit.formatted(.number)) passages, which is the most one document can "
            + "have. The text between the tags was kept. To keep the values too, split the file into smaller ones and "
            + "import those."
    }

    // MARK: - State

    /// Accumulated text blocks (the output)
    private var chunks: [StreamingXMLChunk] = []

    /// Current text accumulator for generic XML
    private var currentText = ""
    private var currentSection = ""
    private var elementStack: [String] = []

    /// Apple Health aggregation state
    private var isAppleHealth = false
    private var healthRecords: [String: HealthRecordAggregate] = [:]  // type → aggregate
    private var workoutRecords: [WorkoutAggregate] = []
    private var currentWorkoutType = ""

    /// Generic section accumulator for non-Health XML
    private var sectionBuffer = ""
    /// The characters read since the last tag. The parser hands one word over in pieces ("caf", "é"), so they are
    /// joined here; through 5.9 each piece was stored as a word of its own (2026-12-24).
    private var pendingCharacters = ""
    /// How much attribute text a reading without attributes passed over.
    private var leftOutBytes = 0
    private var sectionTitle = ""
    /// The names of the elements still open, outermost first: how deep each stands, and whether its text was cut.
    private var openTitles: [(depth: Int, title: String, isCut: Bool)] = []
    private var sectionCount = 0

    /// Progress tracking
    private var elementsProcessed = 0
    private var bytesEstimate: Int64 = 0
    var progressHandler: ((String) -> Void)?

    /// Error tracking
    private var parseError: Error?

    // MARK: - Output Types

    nonisolated struct StreamingXMLChunk: Sendable {
        let text: String
        let section: String?
        let index: Int
    }

    // MARK: - Date Formatting (shared by all nested types)

    /// Format a date range from ISO date strings to "MMM yyyy – MMM yyyy" or just "MMM yyyy" if same month.
    private static func formatDateRange(earliest: String, latest: String) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")

        let formats = [
            "yyyy-MM-dd HH:mm:ss Z",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd"
        ]

        var earlyStr = String(earliest.prefix(10))
        var lateStr = String(latest.prefix(10))

        let outFmt = DateFormatter()
        outFmt.dateFormat = "MMM yyyy"

        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: earliest) {
                earlyStr = outFmt.string(from: d)
                break
            }
        }
        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: latest) {
                lateStr = outFmt.string(from: d)
                break
            }
        }

        return earlyStr == lateStr ? earlyStr : "\(earlyStr) – \(lateStr)"
    }

    // MARK: - Health Abbreviation Aliases (for BM25 matching)

    /// Maps HK type identifiers (after prefix stripping) to common abbreviations.
    /// These are included in chunk text so BM25 can match user queries like "HRV", "BMI", "SpO2".
    private static let healthAbbreviations: [String: [String]] = [
        "HeartRateVariabilitySDNN": ["HRV", "SDNN", "heart rate variability"],
        "BodyMassIndex": ["BMI", "body mass index"],
        "OxygenSaturation": ["SpO2", "blood oxygen", "oxygen saturation"],
        "VO2Max": ["VO2 Max", "VO2Max", "maximal oxygen consumption"],
        "RestingHeartRate": ["RHR", "resting heart rate"],
        "HeartRate": ["HR", "heart rate", "pulse", "BPM"],
        "WalkingHeartRateAverage": ["walking heart rate", "walking HR"],
        "BloodPressureSystolic": ["BP", "systolic", "blood pressure"],
        "BloodPressureDiastolic": ["BP", "diastolic", "blood pressure"],
        "BloodGlucose": ["blood sugar", "glucose"],
        "BodyFatPercentage": ["body fat", "BF%"],
        "LeanBodyMass": ["lean mass", "LBM"],
        "RespiratoryRate": ["breathing rate", "respiration"],
        "ActiveEnergyBurned": ["active calories", "calories burned", "move ring"],
        "BasalEnergyBurned": ["resting calories", "basal metabolic rate", "BMR"],
        "DistanceWalkingRunning": ["distance", "steps distance", "walking distance"],
        "StepCount": ["steps", "step count", "daily steps"],
        "FlightsClimbed": ["floors", "flights", "stairs"],
        "AppleExerciseTime": ["exercise minutes", "exercise ring"],
        "AppleStandTime": ["stand hours", "stand ring"],
        "SleepAnalysis": ["sleep", "sleep tracking", "sleep duration"],
        "EnvironmentalAudioExposure": ["noise", "decibels", "audio exposure"],
        "HeadphoneAudioExposure": ["headphone volume", "headphone decibels"],
        "WalkingSpeed": ["walking pace", "gait speed"],
        "WalkingStepLength": ["stride length", "step length"],
        "WalkingDoubleSupportPercentage": ["double support", "gait"],
        "WalkingAsymmetryPercentage": ["gait asymmetry", "walking symmetry"],
        "PhysicalEffort": ["physical effort", "exertion"],
        "AppleSleepingBreathingDisturbances": ["breathing disturbances", "sleep apnea"],
        "TimeInDaylight": ["daylight", "sunlight exposure", "outdoor time"],
        "HeartRateRecoveryOneMinute": ["heart rate recovery", "HRR"],
        "DietaryWater": ["water intake", "hydration"],
        "MindfulSession": ["mindfulness", "meditation"],
    ]

    // MARK: - Health Data Aggregation

    /// Aggregated statistics for one health record type (e.g., "HKQuantityTypeIdentifierHeartRate")
    /// Includes yearly breakdown for time-specific queries like "average HRV in 2024".
    private nonisolated struct HealthRecordAggregate {
        var displayName: String
        var abbreviation: String = ""   // e.g., "HRV" — included in chunk text for BM25
        var aliases: [String] = []       // e.g., ["SDNN", "heart rate variability"]
        var count: Int = 0
        /// How many of the records held a number. A night's sleep holds a word instead, which counted as 0 (2026-12-24).
        var numericCount: Int = 0
        /// How many records held each word.
        var wordCounts: [String: Int] = [:]
        var unit: String = ""
        var minValue: Double = .infinity
        var maxValue: Double = -.infinity
        var sum: Double = 0
        var earliestDate: String = ""
        var latestDate: String = ""
        var sourceName: String = ""
        var sampleValues: [Double] = []  // Keep first 10 for distribution

        /// Yearly sub-aggregation for time-specific queries
        var yearlyData: [Int: YearlyAggregate] = [:]

        nonisolated struct YearlyAggregate {
            var count: Int = 0
            var numericCount: Int = 0
            var sum: Double = 0
            var minValue: Double = .infinity
            var maxValue: Double = -.infinity
        }

        mutating func addRecord(value: Double?, word: String? = nil, unit: String, date: String, source: String) {
            count += 1
            self.unit = unit
            if let word { wordCounts[word, default: 0] += 1 }
            if let value {
                numericCount += 1
                sum += value
                if value < minValue { minValue = value }
                if value > maxValue { maxValue = value }
            }
            if earliestDate.isEmpty || date < earliestDate { earliestDate = date }
            if date > latestDate { latestDate = date }
            if sourceName.isEmpty { sourceName = source }
            if let value, sampleValues.count < 10 { sampleValues.append(value) }

            // Extract year for yearly breakdown
            if date.count >= 4, let year = Int(date.prefix(4)), year >= 2000 && year <= 2100 {
                if yearlyData[year] == nil {
                    yearlyData[year] = YearlyAggregate()
                }
                yearlyData[year]?.count += 1
                guard let value else { return }
                yearlyData[year]?.numericCount += 1
                yearlyData[year]?.sum += value
                if value < (yearlyData[year]?.minValue ?? .infinity) {
                    yearlyData[year]?.minValue = value
                }
                if value > (yearlyData[year]?.maxValue ?? -.infinity) {
                    yearlyData[year]?.maxValue = value
                }
            }
        }

        func toChunkText() -> String {
            let avg = numericCount > 0 ? sum / Double(numericCount) : 0
            let dateRange = StreamingXMLProcessor.formatDateRange(earliest: earliestDate, latest: latestDate)

            // Header: display name + abbreviation for searchability
            var text = displayName
            if !abbreviation.isEmpty {
                text += " (\(abbreviation))"
            }
            text += "\n"

            // Aliases line — critical for BM25 matching
            if !aliases.isEmpty {
                text += "Also known as: \(aliases.joined(separator: ", "))\n"
            }

            text += "Total records: \(count.formatted())\n"
            text += "Date range: \(dateRange)\n"
            if minValue != .infinity {
                text += "Overall range: \(formatValue(minValue)) – \(formatValue(maxValue)) \(unit)\n"
                text += "Overall average: \(formatValue(avg)) \(unit)\n"
            }
            if !wordCounts.isEmpty {
                let words = wordCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(12)
                text += "By kind: \(words.map { "\($0.key) \($0.value.formatted())" }.joined(separator: ", "))\n"
            }
            if !sourceName.isEmpty {
                text += "Primary source: \(sourceName)\n"
            }

            // Yearly breakdown — enables time-specific queries
            let sortedYears = yearlyData.keys.sorted()
            if sortedYears.count > 1 {
                text += "\nYearly breakdown:\n"
                for year in sortedYears {
                    if let yd = yearlyData[year], yd.count > 0 {
                        let yearAvg = yd.sum / Double(max(1, yd.numericCount))
                        if yd.minValue != .infinity {
                            text += "  \(year): \(yd.count.formatted()) records, avg \(formatValue(yearAvg)) \(unit)"
                            text += ", range \(formatValue(yd.minValue))–\(formatValue(yd.maxValue))\n"
                        } else {
                            text += "  \(year): \(yd.count.formatted()) records\n"
                        }
                    }
                }
            }

            return text
        }

        private func formatValue(_ v: Double) -> String {
            if v == v.rounded() { return String(format: "%.0f", v) }
            return String(format: "%.1f", v)
        }

    }

    private nonisolated struct WorkoutAggregate {
        var type: String
        var count: Int = 0
        var totalDurationMinutes: Double = 0
        var totalEnergyKcal: Double = 0
        var totalDistanceKm: Double = 0
        var earliestDate: String = ""
        var latestDate: String = ""

        /// Yearly sub-aggregation
        var yearlyData: [Int: YearlyWorkout] = [:]

        nonisolated struct YearlyWorkout {
            var count: Int = 0
            var durationMinutes: Double = 0
            var energyKcal: Double = 0
            var distanceKm: Double = 0
        }

        func toChunkText() -> String {
            let dateRange = StreamingXMLProcessor.formatDateRange(earliest: earliestDate, latest: latestDate)
            var text = "Workout: \(type)\n"
            text += "Sessions: \(count)\n"
            text += "Date range: \(dateRange)\n"
            if totalDurationMinutes > 0 {
                let hours = totalDurationMinutes / 60
                text += "Total duration: \(String(format: "%.1f", hours)) hours\n"
                text += "Average session: \(String(format: "%.0f", totalDurationMinutes / Double(max(1, count)))) minutes\n"
            }
            if totalEnergyKcal > 0 {
                text += "Total energy burned: \(String(format: "%.0f", totalEnergyKcal)) kcal\n"
            }
            if totalDistanceKm > 0 {
                text += "Total distance: \(String(format: "%.1f", totalDistanceKm)) km\n"
            }

            // Yearly breakdown
            let sortedYears = yearlyData.keys.sorted()
            if sortedYears.count > 1 {
                text += "\nYearly breakdown:\n"
                for year in sortedYears {
                    if let yd = yearlyData[year], yd.count > 0 {
                        let hrs = yd.durationMinutes / 60
                        text += "  \(year): \(yd.count) sessions, \(String(format: "%.1f", hrs)) hours"
                        if yd.energyKcal > 0 {
                            text += ", \(String(format: "%.0f", yd.energyKcal)) kcal"
                        }
                        text += "\n"
                    }
                }
            }

            return text
        }
    }

    // MARK: - Public API

    /// Process a large XML file using streaming SAX parser.
    /// Returns pre-chunked text blocks ready for semantic chunking.
    /// Memory usage: ~100MB regardless of file size.
    func processLargeXML(at url: URL) throws -> [StreamingXMLChunk] {
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        bytesEstimate = fileSize

        Log.info("[StreamingXML] Starting streaming parse of \(url.lastPathComponent) (\(String(format: "%.1f", Double(fileSize) / 1_048_576)) MB)", category: .ingestion)

        // Use InputStream-based parser — never loads full file
        guard let inputStream = InputStream(url: url) else {
            throw DocumentProcessingError.fileNotFound
        }

        let parser = XMLParser(stream: inputStream)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false

        let success = parser.parse()

        if let error = parseError {
            throw error
        }

        if !success, let parserError = parser.parserError {
            // Half a document would be listed as a whole one (2026-12-24).
            if chunks.isEmpty || !isAppleHealth {
                Log.error("[StreamingXML] Parse failed after \(chunks.count) chunks: \(parserError)", category: .ingestion)
                throw DocumentProcessingError.corruptedFile
            } else {
                Log.warning("[StreamingXML] Parse ended with error after \(chunks.count) chunks: \(parserError)", category: .ingestion)
            }
        }

        // Flush any remaining buffered content
        takePendingCharacters()
        flushCurrentSection()
        if let error = parseError {
            throw error
        }

        // If Apple Health, convert aggregates to chunks
        if isAppleHealth {
            finalizeHealthAggregates()
        }

        Log.info("[StreamingXML] Completed: \(chunks.count) chunks from \(elementsProcessed.formatted()) elements", category: .ingestion)

        return chunks
    }

    // MARK: - XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes attributeDict: [String: String]) {

        takePendingCharacters()
        elementStack.append(elementName)
        elementsProcessed += 1

        // Progress logging every 100K elements
        if elementsProcessed % 100_000 == 0 {
            let progress = bytesEstimate > 0
                ? String(format: "%.0f%%", Double(parser.lineNumber) / Double(bytesEstimate / 50) * 100)  // rough estimate
                : "\(elementsProcessed.formatted()) elements"
            Log.info("[StreamingXML] Progress: \(progress) processed", category: .ingestion)
            progressHandler?("Streaming XML: \(elementsProcessed.formatted()) elements...")
            // The file added after a cancelled one waits until this has stopped reading.
            if Task.isCancelled { parseError = CancellationError() }
        }

        // Detect Apple Health export format
        if elementName == "HealthData" || elementName == "ClinicalDocument" {
            if elementName == "HealthData" {
                isAppleHealth = true
                Log.info("[StreamingXML] Detected Apple Health export format — using record aggregation", category: .ingestion)
            }
        }

        // Stop if the text needs more chunks than the limit
        guard parseError == nil else {
            parser.abortParsing()
            return
        }

        if isAppleHealth {
            handleAppleHealthElement(elementName, attributes: attributeDict)
        } else {
            handleGenericXMLElement(elementName, attributes: attributeDict)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard parseError == nil else { return }
        pendingCharacters += string
    }

    private func takePendingCharacters() {
        let trimmed = pendingCharacters.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingCharacters = ""
        guard !trimmed.isEmpty else { return }
        sectionBuffer += trimmed + " "
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        takePendingCharacters()
        elementStack.removeLast()
        if let ended = openTitles.last, ended.depth > elementStack.count {
            openTitles.removeLast()
            // What is left of a section already cut goes under its own name, not the next section's.
            if ended.isCut {
                sectionTitle = ended.title
                flushCurrentSection()
                if !openTitles.isEmpty { openTitles[openTitles.count - 1].isCut = true }
            }
        }

        if !isAppleHealth {
            // For generic XML, flush section when we leave a major element
            let majorElements: Set<String> = [
                "section", "div", "article", "chapter", "entry", "item",
                "record", "row", "paragraph", "p", "body", "component"
            ]
            // A file with none of those (a map's <node>, a database's <Order>) is cut at any element's end once the
            // buffer is half as long again; it used to become one passage as long as the file.
            let isMajor = majorElements.contains(elementName.lowercased())
            if isMajor || sectionBuffer.utf8.count >= chunkCharLimit * 3 / 2 {
                let hadText = !sectionBuffer.isEmpty
                flushIfBufferFull()
                if hadText, sectionBuffer.isEmpty, !openTitles.isEmpty { openTitles[openTitles.count - 1].isCut = true }
            }
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        // Don't treat errors as fatal — we may have already collected good data
        let nsError = parseError as NSError
        if nsError.code == XMLParser.ErrorCode.delegateAbortedParseError.rawValue {
            // We aborted intentionally (chunk limit reached)
            return
        }
        Log.warning("[StreamingXML] Parse error at line \(parser.lineNumber): \(parseError.localizedDescription)", category: .ingestion)
    }

    // MARK: - Apple Health Record Processing

    private func handleAppleHealthElement(_ name: String, attributes: [String: String]) {
        switch name {
        case "Record":
            // Core health record — aggregate by type
            guard let type = attributes["type"] else { return }
            let storedValue = attributes["value"] ?? ""
            let value = Double(storedValue)
            let unit = attributes["unit"] ?? ""
            let date = attributes["startDate"] ?? attributes["creationDate"] ?? ""
            let source = attributes["sourceName"] ?? ""

            let displayName = humanReadableHealthType(type)

            if healthRecords[type] == nil {
                // Look up abbreviation and aliases from the stripped type name
                let strippedName = Self.stripHKPrefix(type)
                let abbrevs = Self.healthAbbreviations[strippedName] ?? []
                let primaryAbbrev = abbrevs.first ?? ""
                healthRecords[type] = HealthRecordAggregate(
                    displayName: displayName,
                    abbreviation: primaryAbbrev,
                    aliases: Array(abbrevs.dropFirst())
                )
            }
            healthRecords[type]?.addRecord(
                value: value, word: value == nil && !storedValue.isEmpty ? Self.readableCategoryValue(storedValue) : nil,
                unit: unit, date: date, source: source)

        case "Workout":
            // Workout sessions
            let type = attributes["workoutActivityType"] ?? "Unknown"
            let duration = Double(attributes["duration"] ?? "") ?? 0
            let energy = Double(attributes["totalEnergyBurned"] ?? "") ?? 0
            let distanceKm = Self.kilometres(
                Double(attributes["totalDistance"] ?? "") ?? 0, unit: attributes["totalDistanceUnit"])
            let date = attributes["startDate"] ?? ""

            let displayType = humanReadableWorkoutType(type)
            let year = (date.count >= 4) ? (Int(date.prefix(4)) ?? 0) : 0

            if let idx = workoutRecords.firstIndex(where: { $0.type == displayType }) {
                workoutRecords[idx].count += 1
                workoutRecords[idx].totalDurationMinutes += duration
                workoutRecords[idx].totalEnergyKcal += energy
                workoutRecords[idx].totalDistanceKm += distanceKm
                if date < workoutRecords[idx].earliestDate || workoutRecords[idx].earliestDate.isEmpty {
                    workoutRecords[idx].earliestDate = date
                }
                if date > workoutRecords[idx].latestDate {
                    workoutRecords[idx].latestDate = date
                }
                // Yearly sub-aggregation
                if year >= 2000 {
                    if workoutRecords[idx].yearlyData[year] == nil {
                        workoutRecords[idx].yearlyData[year] = WorkoutAggregate.YearlyWorkout()
                    }
                    workoutRecords[idx].yearlyData[year]?.count += 1
                    workoutRecords[idx].yearlyData[year]?.durationMinutes += duration
                    workoutRecords[idx].yearlyData[year]?.energyKcal += energy
                    workoutRecords[idx].yearlyData[year]?.distanceKm += distanceKm
                }
            } else {
                var agg = WorkoutAggregate(type: displayType)
                agg.count = 1
                agg.totalDurationMinutes = duration
                agg.totalEnergyKcal = energy
                agg.totalDistanceKm = distanceKm
                agg.earliestDate = date
                agg.latestDate = date
                if year >= 2000 {
                    agg.yearlyData[year] = WorkoutAggregate.YearlyWorkout(
                        count: 1, durationMinutes: duration,
                        energyKcal: energy, distanceKm: distanceKm
                    )
                }
                workoutRecords.append(agg)
            }

        case "ActivitySummary":
            // Daily activity (Move, Exercise, Stand rings)
            let energy = attributes["activeEnergyBurned"] ?? "0"
            let date = attributes["dateComponents"] ?? ""
            for (type, name, attribute, unit) in Self.ringRecords {
                guard let value = Double(attributes[attribute] ?? "") else { continue }
                healthRecords[type, default: HealthRecordAggregate(displayName: name)]
                    .addRecord(value: value, unit: unit, date: date, source: "Apple Watch")
            }

            // Accumulate into a daily activity aggregate
            let type = "__ActivitySummary__"
            if healthRecords[type] == nil {
                healthRecords[type] = HealthRecordAggregate(displayName: "Daily Activity Summary (Move/Exercise/Stand)")
            }
            healthRecords[type]?.addRecord(
                value: Double(energy) ?? 0,
                unit: "kcal active energy",
                date: date,
                source: "Apple Watch"
            )

        case "Correlation":
            // Blood pressure, food intake — multiple child records
            let type = attributes["type"] ?? "Correlation"
            let date = attributes["startDate"] ?? ""
            let displayName = humanReadableHealthType(type)
            if healthRecords[type] == nil {
                let strippedName = Self.stripHKPrefix(type)
                let abbrevs = Self.healthAbbreviations[strippedName] ?? []
                healthRecords[type] = HealthRecordAggregate(
                    displayName: displayName,
                    abbreviation: abbrevs.first ?? "",
                    aliases: Array(abbrevs.dropFirst())
                )
            }
            healthRecords[type]?.addRecord(value: nil, unit: "", date: date, source: attributes["sourceName"] ?? "")

        default:
            break
        }
    }

    /// The rings of a daily summary that have a record of their own: type, name, attribute, unit.
    private static let ringRecords = [
        ("__ActivityExercise__", "Daily Exercise Minutes (Exercise ring)", "appleExerciseTime", "min"),
        ("__ActivityStand__", "Daily Stand Hours (Stand ring)", "appleStandHours", "hours"),
    ]

    /// A distance in the unit the file gives, in kilometres. With no unit it is read as metres, as before.
    static func kilometres(_ distance: Double, unit: String?) -> Double {
        switch unit?.lowercased() {
        case "km": return distance
        case "mi": return distance * 1.609344
        case "yd": return distance * 0.0009144
        case "ft": return distance * 0.0003048
        default: return distance / 1000
        }
    }

    /// "HKCategoryValueSleepAnalysisAsleepCore" as "Sleep Analysis Asleep Core".
    private static func readableCategoryValue(_ value: String) -> String {
        let prefix = "HKCategoryValue"
        return value.hasPrefix(prefix) ? splitCamelCase(String(value.dropFirst(prefix.count))) : value
    }

    // MARK: - Generic XML Element Processing

    /// Attributes that hold markup and no content.
    private static let markupAttributes: Set<String> = [
        "class", "style", "rend", "rendition", "lang", "xml:lang", "xml:space", "xml:id",
    ]
    /// Elements whose bare id is a place in the file, not the number of an order or a part.
    private static let textElements: Set<String> = ["p", "para", "paragraph", "div", "span"]

    private func handleGenericXMLElement(_ name: String, attributes: [String: String]) {
        let isTextElement = Self.textElements.contains(name.lowercased())
        // Track section titles from common attributes. A paragraph's id does not take the open section's place.
        let titleAttrs = ["title", "name", "label", "heading", "id", "caption"]
        for attr in titleAttrs where !(attr == "id" && isTextElement && !openTitles.isEmpty) {
            if let val = attributes[attr], !val.isEmpty {
                sectionTitle = val
                openTitles.append((depth: elementStack.count, title: val, isCut: false))
                break
            }
        }
        // The values are text too: many files keep everything in them (`<item sku="A-12" price="4.50"/>`).
        for (attribute, value) in attributes.sorted(by: { $0.key < $1.key })
        where !value.isEmpty && !attribute.hasPrefix("xmlns") && !attribute.hasPrefix("xsi:")
            && !attribute.hasPrefix("xlink:") && !Self.markupAttributes.contains(attribute.lowercased())
            && !(attribute == "id" && isTextElement)
        {
            let text = "\(attribute): \(value) "
            if keepsAttributes {
                sectionBuffer += text
            } else {
                leftOutBytes += text.utf8.count
            }
        }
    }

    // MARK: - Buffer Management

    private func flushIfBufferFull() {
        guard sectionBuffer.count >= chunkCharLimit else { return }
        flushCurrentSection()
    }

    private func flushCurrentSection() {
        let text = sectionBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        defer {
            sectionBuffer = ""
            // The rest of a section that is still open keeps its name.
            sectionTitle = openTitles.last?.title ?? ""
        }
        guard !text.isEmpty else { return }
        // A few characters left over can be the file's last value ("400 euros"), so they join the passage before them.
        if text.count < 20, let last = chunks.popLast() {
            chunks.append(StreamingXMLChunk(text: last.text + " " + text, section: last.section, index: last.index))
            return
        }

        // Split oversized buffers into multiple chunks
        let maxSingleChunk = chunkCharLimit * 2
        if text.count > maxSingleChunk {
            // Split at sentence boundaries
            let sentences = text.components(separatedBy: ". ")
            var buffer = ""
            for sentence in sentences {
                if buffer.count + sentence.count + 2 > chunkCharLimit && !buffer.isEmpty {
                    addChunk(text: buffer, section: sectionTitle)
                    buffer = ""
                }
                if !buffer.isEmpty { buffer += ". " }
                buffer += sentence
            }
            if !buffer.isEmpty {
                addChunk(text: buffer, section: sectionTitle)
            }
        } else {
            addChunk(text: text, section: sectionTitle)
        }
    }

    private func addChunk(text: String, section: String?) {
        guard chunks.count < maxOutputChunks else {
            parseError = DocumentProcessingError.tooManyPassages(limit: maxOutputChunks)
            return
        }
        chunks.append(StreamingXMLChunk(
            text: text,
            section: section?.isEmpty == true ? nil : section,
            index: chunks.count
        ))
    }

    // MARK: - Apple Health Finalization

    /// Convert all accumulated health aggregates into dense, queryable chunks
    private func finalizeHealthAggregates() {
        // Sort by record count (most data first)
        let sortedRecords = healthRecords.sorted { $0.value.count > $1.value.count }

        // Create a summary overview chunk
        // A daily summary counts once, not once for each ring.
        let ringTypes = Set(Self.ringRecords.map { $0.0 })
        let totalRecords = sortedRecords.reduce(0) { $0 + (ringTypes.contains($1.key) ? 0 : $1.value.count) }
        let totalTypes = sortedRecords.count
        let dateRange: String
        if let earliest = sortedRecords.compactMap({ $0.value.earliestDate }).filter({ !$0.isEmpty }).min(),
           let latest = sortedRecords.compactMap({ $0.value.latestDate }).filter({ !$0.isEmpty }).max() {
            dateRange = StreamingXMLProcessor.formatDateRange(earliest: earliest, latest: latest)
        } else {
            dateRange = "Unknown"
        }

        var overview = "Apple Health Data Overview\n"
        overview += "Total records: \(totalRecords.formatted())\n"
        overview += "Health metric types: \(totalTypes)\n"
        overview += "Date range: \(dateRange)\n"
        overview += "Workout types: \(workoutRecords.count)\n\n"
        overview += "Metric types tracked:\n"
        for (_, agg) in sortedRecords.prefix(30) {
            overview += "• \(agg.displayName): \(agg.count.formatted()) records\n"
        }
        addChunk(text: overview, section: "Apple Health Overview")

        // Create individual chunks for each health metric type
        // Group small-count records together to avoid too many tiny chunks
        var smallRecords: [HealthRecordAggregate] = []
        for (_, agg) in sortedRecords {
            if agg.count >= 100 {
                // Major metric — gets its own chunk
                addChunk(text: agg.toChunkText(), section: agg.displayName)
            } else {
                smallRecords.append(agg)
            }
        }

        // Bundle small records into combined chunks
        if !smallRecords.isEmpty {
            var bundle = "Other Health Metrics (fewer than 100 records each)\n\n"
            for agg in smallRecords {
                let entry = agg.toChunkText()
                if bundle.count + entry.count > chunkCharLimit {
                    addChunk(text: bundle, section: "Other Health Metrics")
                    bundle = "Other Health Metrics (continued)\n\n"
                }
                bundle += entry + "\n"
            }
            if bundle.count > 50 {
                addChunk(text: bundle, section: "Other Health Metrics")
            }
        }

        // Create workout chunks
        if !workoutRecords.isEmpty {
            var workoutText = "Workout Summary\n\n"
            let totalSessions = workoutRecords.reduce(0) { $0 + $1.count }
            workoutText += "Total workout sessions: \(totalSessions)\n"
            workoutText += "Workout types: \(workoutRecords.count)\n\n"

            for workout in workoutRecords.sorted(by: { $0.count > $1.count }) {
                let entry = workout.toChunkText()
                if workoutText.count + entry.count > chunkCharLimit {
                    addChunk(text: workoutText, section: "Workouts")
                    workoutText = "Workout Summary (continued)\n\n"
                }
                workoutText += entry + "\n"
            }
            if workoutText.count > 50 {
                addChunk(text: workoutText, section: "Workouts")
            }
        }

        Log.info("[StreamingXML] Apple Health: \(totalRecords.formatted()) records → \(chunks.count) dense chunks", category: .ingestion)
    }

    // MARK: - HK Prefix Stripping

    /// Strip HealthKit type identifier prefixes, returning the bare type name.
    private static func stripHKPrefix(_ hkType: String) -> String {
        let prefixes = [
            "HKQuantityTypeIdentifier",
            "HKCategoryTypeIdentifier",
            "HKCorrelationTypeIdentifier",
            "HKDataTypeIdentifier"
        ]
        for prefix in prefixes {
            if hkType.hasPrefix(prefix) {
                return String(hkType.dropFirst(prefix.count))
            }
        }
        return hkType
    }

    // MARK: - Acronym-Aware CamelCase Splitting

    /// Convert CamelCase to "Camel Case" while preserving acronyms.
    /// "HeartRateVariabilitySDNN" → "Heart Rate Variability SDNN"
    /// "VO2Max" → "VO2 Max" (digits don't break acronyms)
    /// Handles runs of uppercase letters as a single unit.
    private static func splitCamelCase(_ name: String) -> String {
        let chars = Array(name)
        guard !chars.isEmpty else { return name }
        var result = String(chars[0])

        for i in 1..<chars.count {
            let c = chars[i]
            if c.isUppercase {
                let prevIsUpper = chars[i - 1].isUppercase
                // Look ahead: if next char is lowercase, this uppercase starts a new word
                // even if previous was also uppercase (handle "SDNNTest" → "SDNN Test")
                let nextIsLower = (i + 1 < chars.count) && chars[i + 1].isLowercase
                if !prevIsUpper || nextIsLower {
                    result += " "
                }
            } else if c.isNumber {
                // Don't break between letters and digits in known patterns like "VO2"
                // But DO break if going from digit to uppercase letter
            }
            result.append(c)
        }
        return result
    }

    // MARK: - Human-Readable Type Names

    private func humanReadableHealthType(_ hkType: String) -> String {
        let name = Self.stripHKPrefix(hkType)

        // Acronym-aware CamelCase → readable
        var result = Self.splitCamelCase(name)

        // Post-process common abbreviations that may still need fixing
        let replacements: [(String, String)] = [
            ("Vo2 Max", "VO2 Max"),
            ("Vo2Max", "VO2 Max"),
            ("Spo2", "SpO2"),
            ("Bmi", "BMI"),
            ("Uv", "UV"),
            ("Sdnn", "SDNN"),
            ("S D N N", "SDNN"),   // fallback in case old splitting persists
        ]
        for (from, to) in replacements {
            result = result.replacingOccurrences(of: from, with: to)
        }

        return result
    }

    private func humanReadableWorkoutType(_ hkType: String) -> String {
        var name = hkType
        if name.hasPrefix("HKWorkoutActivityType") {
            name = String(name.dropFirst("HKWorkoutActivityType".count))
        }
        return Self.splitCamelCase(name)
    }
}
