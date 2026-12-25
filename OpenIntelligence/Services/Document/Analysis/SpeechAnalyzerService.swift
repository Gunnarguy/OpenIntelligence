//
//  SpeechAnalyzerService.swift
//  OpenIntelligence
//
//  Transcribes a recording with `SpeechAnalyzer` and `SpeechTranscriber`, Apple's long-form
//  on-device transcriber (iOS 26, macOS 26), and with `AudioTranscriptionService`
//  (`SFSpeechRecognizer`, also on device) when that one cannot take the file.
//
//  Through 5.6 the first path sat behind `#if canImport(SpeechAnalyzer)`. No module has that name:
//  the type is in `Speech`. So the condition was never true, the code under it was never compiled,
//  and every recording went to the older recognizer. What was under it also called methods the
//  framework does not have (`SpeechAnalyzer(locale:)`, `results(for:)`).
//
//  On iOS 27 and macOS 27 the file is read through `AssetInputSequenceProvider`, which takes any
//  audio track AVFoundation decodes, and each audio track is tried in turn until one holds speech.
//

import AVFoundation
import Combine
import CoreMedia
import Foundation
import NaturalLanguage
import Speech

/// Modern speech analysis result with rich metadata
struct SpeechAnalysisResult: Sendable {
    let text: String
    let duration: TimeInterval
    let language: DetectedLanguage
    let utterances: [AnalyzedUtterance]
    let confidence: Float
    let speakerCount: Int

    var isSuccessful: Bool { !text.isEmpty }
    var wordCount: Int {
        text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.count
    }
}

/// An analyzed utterance with speaker and timing info
struct AnalyzedUtterance: Sendable {
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
    let confidence: Float
    let speakerLabel: String?
}

/// Errors specific to SpeechAnalyzer
enum SpeechAnalysisError: Error, LocalizedError {
    case unavailable
    case analysisUnavailable
    case analysisFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "SpeechAnalyzer isn't available on this device."
        case .analysisUnavailable:
            return "Speech analysis isn't available for the requested configuration."
        case .analysisFailed(let reason):
            return "Speech analysis failed: \(reason)"
        case .cancelled:
            return "Speech analysis was cancelled."
        }
    }
}

/// Modern speech transcription service using SpeechAnalyzer (iOS 26+)
/// Provides streaming transcription, speaker diarization hints, and structured output
@MainActor
final class SpeechAnalyzerService: ObservableObject {
    static let shared = SpeechAnalyzerService()

    // MARK: - Published State

    @Published private(set) var isAnalyzing = false
    @Published private(set) var progress: Double = 0.0
    @Published private(set) var currentFile: String?
    @Published private(set) var liveTranscript: String = ""

    // MARK: - Configuration

    let supportedExtensions: Set<String> = [
        "m4a", "aac", "mp3", "wav", "wave", "caf", "aiff", "aif", "mp4", "mov", "m4v",
    ]
    let maxDurationSeconds: Int = 7200  // 2 hours

    // MARK: - State

    private var currentAnalysisTask: Task<Void, Never>?

    private init() {}

    // MARK: - Availability

    /// Whether the long-form transcriber exists on this device. A language's model can still be
    /// missing; `analyze` finds that out per file.
    var isSpeechAnalyzerAvailable: Bool {
        SpeechTranscriber.isAvailable
    }

    /// Whether a recording can be transcribed in this language on this device, with nothing to download: by the newer
    /// transcriber, or by the older recognizer.
    func canTranscribe(in language: String) async -> Bool {
        let locale = Locale(identifier: language)
        if SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition == true { return true }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized, SpeechTranscriber.isAvailable,
            let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        else { return false }
        let transcriber = SpeechTranscriber(
            locale: supported, transcriptionOptions: [], reportingOptions: [],
            attributeOptions: [.transcriptionConfidence])
        do {
            return try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) == nil
        } catch {
            return false
        }
    }

    // MARK: - The language of a recording

    /// The most of a recording one sample of its language reads.
    nonisolated static let languageSampleSeconds = 20.0

    /// Where a recording's language is sampled: a third and two thirds of the way in, since one often starts with
    /// silence, music or a greeting. The two never overlap. One no longer than a sample is read whole.
    nonisolated static func languageSamples(of duration: TimeInterval) -> [(start: TimeInterval, seconds: TimeInterval)] {
        guard duration > languageSampleSeconds else { return [(0, duration)] }
        let seconds = min(languageSampleSeconds, duration / 3)
        return [duration / 3, duration * 2 / 3].map { ($0 - seconds / 2, seconds) }
    }

    /// The first language, unless the samples with speech in them are clearly surer of the same other one. One of them
    /// alone can be a quoted clip, and the rest of the recording would then be read in the clip's language and lost. The
    /// next sample is heard only when the ones before it don't settle it.
    ///
    /// A sample with no speech says nothing of the language, and neither does one that couldn't be taken (`hear` gives
    /// nil). With no speech in any, it is `unheard`. An empty answer is another matter: two languages can't be compared
    /// here, and the first stays.
    static func agreedLanguage(
        first: String, unheard: String, samples: Int,
        hear: (Int) async throws -> [(language: String, confidence: Float)]?
    ) async rethrows -> String {
        var chosen: String?
        for sample in 0..<samples {
            guard let heard = try await hear(sample) else { continue }
            if !heard.isEmpty, heard.allSatisfy({ $0.confidence == 0 }) { continue }
            guard let surer = surerLanguage(heard), surer != first, chosen == nil || surer == chosen else { return first }
            chosen = surer
        }
        return chosen ?? unheard
    }

    /// Which of these languages a recording is most likely in, by transcribing short samples of it in each and comparing
    /// how sure the transcriber is. The first is the answer unless the samples agree on another (`agreedLanguage`), and
    /// also when only one can be tried here. With no speech in the samples it is English, as through 5.9. Music is such a
    /// sample: the English model heard no speech in 12 of 12 ringtones without singing (a Mac, macOS 27.2, 2026-12-24).
    /// Nothing is downloaded and nothing leaves the device.
    ///
    /// Through 5.9 an unmarked recording was read in English on every device. Reading it in the device's language instead,
    /// tried on 2026-12-24 and never released, turned an English lecture on a German iPhone into German words nobody said.
    func likeliestLanguage(of url: URL, among languages: [String]) async throws -> String? {
        guard let first = languages.first, languages.count > 1 else { return languages.first }
        // Asked here as the older recognizer asks: without permission neither transcriber reads the sample.
        guard canAnalyze(url: url), await AudioTranscriptionService.shared.checkAuthorization() else { return first }

        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0,
            duration <= Double(maxDurationSeconds)
        else { return first }
        let spans = Self.languageSamples(of: duration)
        let unheard = languages.first { $0.hasPrefix("en") } ?? first
        let chosen = try await Self.agreedLanguage(first: first, unheard: unheard, samples: spans.count) { index in
            let span = spans[index]
            var sample = url
            if span.seconds < duration {
                do {
                    sample = try await AudioTranscriptionService.shared.exportSegment(
                        asset: asset, startSeconds: span.start, duration: span.seconds)
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    Log.warning(
                        "[SpeechAnalyzer] No sample could be taken of \(url.lastPathComponent): "
                            + error.localizedDescription, category: .retrieval)
                    return nil
                }
            }
            defer { if sample != url { try? FileManager.default.removeItem(at: sample) } }
            return try await confidences(in: sample, duration: span.seconds, languages: languages)
        }
        Log.info("[SpeechAnalyzer] Language of \(url.lastPathComponent): \(chosen)", category: .retrieval)
        return chosen
    }

    /// How sure a transcriber is of a sample in each language, the first language's figure first, or nothing when it and
    /// another can't both be heard here. One transcriber for all of them, since each has a scale of its own: the newer
    /// one, or the older one when the newer has no model for the first language or for any other.
    private func confidences(
        in sample: URL, duration: TimeInterval, languages: [String]
    ) async throws -> [(language: String, confidence: Float)] {
        for newer in [true, false] {
            var heard: [(language: String, confidence: Float)] = []
            for language in languages {
                try Task.checkCancellation()
                let confidence = try await sampleConfidence(
                    of: sample, duration: duration, language: language, newer: newer)
                if let confidence { heard.append((language, confidence)) } else if language == languages.first { break }
            }
            guard heard.count > 1 else { continue }
            let figures = heard.map { "\($0.language) \(Int($0.confidence * 100))%" }.joined(separator: ", ")
            Log.info("[SpeechAnalyzer] A sample was heard as \(figures)", category: .retrieval)
            VerificationJournal.record(
                "speech.language", .ok,
                ["engine": newer ? "SpeechAnalyzer" : "SFSpeechRecognizer", "heard": figures])
            return heard
        }
        return []
    }

    /// The first language, unless another is surer by a tenth and at least 55% sure.
    ///
    /// Measured with the English model on a Mac (macOS 27.2, 2026-12-24), 12 to 18 s clips of the system's voices: English
    /// speech scored 59 to 97%, the lowest with a strong French accent, and German, French, Spanish, Dutch, Portuguese,
    /// Swedish and Japanese speech 2 to 42%. No other language's model was on that Mac.
    nonisolated static func surerLanguage(_ heard: [(language: String, confidence: Float)]) -> String? {
        guard let first = heard.first else { return nil }
        guard let other = heard.dropFirst().max(by: { $0.confidence < $1.confidence }),
            other.confidence >= 0.55, other.confidence >= first.confidence + 0.1
        else { return first.language }
        return other.language
    }

    /// How sure a transcriber is of a sample in a language: 0 when it hears no speech, nil when it can't read it here
    /// or gives its words no confidence.
    private func sampleConfidence(
        of url: URL, duration: TimeInterval, language: String, newer: Bool
    ) async throws -> Float? {
        do {
            if newer {
                guard let result = try await performSpeechAnalysis(url: url, duration: duration, language: language)
                else { return nil }
                return result.isSuccessful && result.confidence == 0 ? nil : result.confidence
            }
            guard SFSpeechRecognizer(locale: Locale(identifier: language))?.supportsOnDeviceRecognition == true else {
                return nil
            }
            let result = try await AudioTranscriptionService.shared.transcribe(
                url: url, language: .init(rawValue: language))
            guard result.isSuccessful else { return 0 }
            return result.confidence == 0 ? nil : result.confidence
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return AudioTranscriptionService.shared.isNoSpeechError(error) ? 0 : nil
        }
    }

    // MARK: - Public API

    /// Check if a file can be analyzed
    func canAnalyze(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return supportedExtensions.contains(ext)
    }

    /// Transcribes an audio or video file: with `SpeechTranscriber` when it can take the file, and
    /// with the older recognizer otherwise, or when the first attempt fails.
    func analyze(url: URL, language: String = "en-US") async throws -> SpeechAnalysisResult {
        guard canAnalyze(url: url) else {
            throw TranscriptionError.unsupportedFormat
        }

        // Get audio duration
        let asset = AVFoundation.AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds

        guard duration <= Double(maxDurationSeconds) else {
            throw TranscriptionError.fileTooLarge(maxSeconds: maxDurationSeconds)
        }

        isAnalyzing = true
        progress = 0.0
        currentFile = url.lastPathComponent
        liveTranscript = ""

        defer {
            isAnalyzing = false
            progress = 1.0
            currentFile = nil
            HardwareTelemetryState.shared.sustain(.ragOrchestration, active: false)
        }

        HardwareTelemetryState.shared.sustain(.ragOrchestration, active: true, intensity: 0.8)
        Log.info("[SpeechAnalyzer] Starting analysis: \(url.lastPathComponent) (\(Int(duration))s)", category: .retrieval)

        do {
            if let result = try await performSpeechAnalysis(url: url, duration: duration, language: language) {
                return result
            }
            Log.info(
                "[SpeechAnalyzer] Not used for \(url.lastPathComponent): using the older recognizer",
                category: .retrieval)
        } catch is CancellationError {
            // Unchanged, so the import's own `catch is CancellationError` sees it.
            throw CancellationError()
        } catch {
            // A cancelled import does not start a second transcription.
            if Task.isCancelled { throw CancellationError() }
            // The import is not lost to a failure of the newer path.
            Log.warning(
                "[SpeechAnalyzer] Failed on \(url.lastPathComponent) (\(error.localizedDescription)): "
                    + "using the older recognizer",
                category: .retrieval)
        }

        do {
            return try await legacyTranscription(url: url, duration: duration, language: language)
        } catch {
            // The recognizer reports its own error when it is stopped; an import that was cancelled did not fail.
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    /// Cancel current analysis
    func cancel() {
        currentAnalysisTask?.cancel()
        currentAnalysisTask = nil
        isAnalyzing = false
    }

    // MARK: - SpeechAnalyzer and SpeechTranscriber

    /// Returns nil when this path cannot take the file here: the transcriber is not on the device,
    /// the language is not one it supports, the language's model would have to be downloaded first,
    /// or the file has no audio this path can read. The caller then uses the older recognizer.
    ///
    /// On iOS 27 and macOS 27 the recording is read through `AssetInputSequenceProvider`, a track at
    /// a time. Measured on a Mac on 2026-10-14 (`BenchmarkRuns/2026-10-14-asset-transcriber-probe`):
    /// an MP4 whose audio is Opus opened as an `AVAudioFile` and then failed to read (OSStatus -1),
    /// and the asset input transcribed it; and in a video with a silent first audio track and the
    /// speech on the second, both inputs read only the first and found nothing, and reading each
    /// track in turn found the speech. Before 27, and on 27 when the asset input fails, the file is
    /// opened as an `AVAudioFile` and its first track read.
    ///
    /// A missing model is not downloaded from here. `AssetInventory.assetInstallationRequest`
    /// returns a request only when something has to be installed; `AssetInventory.status` read
    /// "supported" on a Mac whose English model was installed and transcribing (measured
    /// 2026-10-09), so the request is the test.
    private func performSpeechAnalysis(
        url: URL,
        duration: TimeInterval,
        language: String
    ) async throws -> SpeechAnalysisResult? {
        // The framework asks no permission to transcribe a file on the device. The app still keeps
        // to the answer the person gave it: only when Speech Recognition is allowed. Anything else
        // goes to the older path, which asks, or throws on a refusal, as it did through 5.6.
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
            SpeechTranscriber.isAvailable,
            let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
        else { return nil }

        func makeTranscriber() -> SpeechTranscriber {
            SpeechTranscriber(
                locale: locale,
                transcriptionOptions: [],
                reportingOptions: [],
                attributeOptions: [.transcriptionConfidence]
            )
        }
        guard try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber()]) == nil else {
            return nil
        }

        var transcribed: [AnalyzedUtterance]?
        if #available(iOS 27.0, macOS 27.0, *) {
            do {
                transcribed = try await transcribeEachTrack(of: url, duration: duration, makeTranscriber: makeTranscriber)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                Log.warning(
                    "[SpeechAnalyzer] The asset input failed on \(url.lastPathComponent) "
                        + "(\(error.localizedDescription)): opening it as an audio file",
                    category: .retrieval)
                liveTranscript = ""
            }
        }
        if transcribed == nil {
            guard let audioFile = try? AVAudioFile(forReading: url) else { return nil }
            transcribed = try await transcribe(with: makeTranscriber(), duration: duration) { analyzer in
                try await analyzer.analyzeSequence(from: audioFile)
            }
        }
        let utterances = transcribed ?? []

        let fullText = utterances.map(\.text).joined(separator: " ")
        let avgConfidence =
            utterances.isEmpty ? 0 : utterances.map(\.confidence).reduce(0, +) / Float(utterances.count)

        HardwareTelemetryState.shared.batchProgress(.ragOrchestration, progress: 1.0, isComplete: true)
        if utterances.isEmpty {
            // Nothing was said in the recording. The importer turns an empty result into an error;
            // it is not announced as a success here.
            Log.info("[SpeechAnalyzer] No speech found in \(url.lastPathComponent)", category: .retrieval)
            VerificationJournal.record(
                "speech.transcribe",
                ["engine": "SpeechAnalyzer", "words": "0", "language": String(language.prefix { $0 != "-" && $0 != "_" })])
        } else {
            VerificationJournal.record(
                "speech.transcribe", .ok,
                ["engine": "SpeechAnalyzer", "words": "\(fullText.split(separator: " ").count)",
                    "confidence": "\(Int(avgConfidence * 100))",
                    "language": String(language.prefix { $0 != "-" && $0 != "_" })])
            Log.info(
                "[SpeechAnalyzer] Complete: \(fullText.split(separator: " ").count) words in "
                    + "\(utterances.count) utterance(s), \(Int(avgConfidence * 100))% confidence",
                category: .retrieval)
        }

        let languageCode = locale.language.languageCode?.identifier ?? language
        return SpeechAnalysisResult(
            text: fullText,
            duration: duration,
            language: DetectedLanguage(
                code: .init(rawValue: languageCode),
                confidence: Double(avgConfidence),
                displayName: Locale.current.localizedString(forLanguageCode: languageCode) ?? language
            ),
            utterances: utterances,
            confidence: avgConfidence,
            speakerCount: 1
        )
    }

    /// Each audio track in turn through the asset input, until one holds speech. nil when the file
    /// has no audio track. A track that fails is passed over; when none held speech and one failed,
    /// that failure is thrown, and the caller opens the file as an `AVAudioFile`.
    @available(iOS 27.0, macOS 27.0, *)
    private func transcribeEachTrack(
        of url: URL,
        duration: TimeInterval,
        makeTranscriber: () -> SpeechTranscriber
    ) async throws -> [AnalyzedUtterance]? {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return nil }
        var failure: Error?
        for (index, track) in tracks.enumerated() {
            let transcriber = makeTranscriber()
            do {
                let utterances = try await transcribe(with: transcriber, duration: duration) { analyzer in
                    let provider = try await AssetInputSequenceProvider.provider(
                        from: asset, track: track, compatibleWith: [transcriber])
                    return try await analyzer.analyzeSequence(provider.analyzerInputs)
                }
                if !utterances.isEmpty { return utterances }
                if tracks.count > 1 {
                    Log.info(
                        "[SpeechAnalyzer] No speech in audio track \(index + 1) of \(tracks.count) of "
                            + "\(url.lastPathComponent)",
                        category: .retrieval)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                Log.warning(
                    "[SpeechAnalyzer] Audio track \(index + 1) of \(tracks.count) of \(url.lastPathComponent) "
                        + "could not be read: \(error.localizedDescription)",
                    category: .retrieval)
                failure = failure ?? error
                // What the failed track got as far as is not left on screen as the transcript.
                liveTranscript = ""
            }
        }
        if let failure { throw failure }
        return []
    }

    /// One analyzer over what `feed` gives it, and the transcriber's final results, in order.
    private func transcribe(
        with transcriber: SpeechTranscriber,
        duration: TimeInterval,
        feed: (SpeechAnalyzer) async throws -> CMTime?
    ) async throws -> [AnalyzedUtterance] {
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collecting = Task { () throws -> [AnalyzedUtterance] in
            var utterances: [AnalyzedUtterance] = []
            for try await result in transcriber.results where result.isFinal {
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let confidences = result.text.runs.compactMap { $0.transcriptionConfidence }
                let confidence = confidences.isEmpty ? 0 : confidences.reduce(0, +) / Double(confidences.count)
                let utterance = AnalyzedUtterance(
                    text: text,
                    startTime: result.range.start.seconds,
                    endTime: result.range.end.seconds,
                    confidence: Float(confidence),
                    speakerLabel: nil
                )
                utterances.append(utterance)
                self.noteTranscribed(utterance, duration: duration)
            }
            return utterances
        }

        do {
            if let lastSample = try await feed(analyzer) {
                try await analyzer.finalizeAndFinish(through: lastSample)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            // Ends the results sequence, so the collecting task cannot wait forever.
            await analyzer.cancelAndFinishNow()
            collecting.cancel()
            throw error
        }
        return try await collecting.value
    }

    private func noteTranscribed(_ utterance: AnalyzedUtterance, duration: TimeInterval) {
        liveTranscript += (liveTranscript.isEmpty ? "" : " ") + utterance.text
        guard duration > 0 else { return }
        progress = min(1.0, utterance.endTime / duration)
        HardwareTelemetryState.shared.batchProgress(.ragOrchestration, progress: progress, isComplete: false)
    }

    // MARK: - Legacy Fallback (SFSpeechRecognizer)

    private func legacyTranscription(
        url: URL,
        duration: TimeInterval,
        language: String
    ) async throws -> SpeechAnalysisResult {
        // Delegate to existing AudioTranscriptionService
        let legacyResult = try await AudioTranscriptionService.shared.transcribe(
            url: url,
            language: .init(rawValue: language)
        )

        // Convert to SpeechAnalysisResult
        return SpeechAnalysisResult(
            text: legacyResult.text,
            duration: legacyResult.duration,
            language: legacyResult.language,
            utterances: legacyResult.segments.map { segment in
                AnalyzedUtterance(
                    text: segment.text,
                    startTime: segment.startTime,
                    endTime: segment.endTime,
                    confidence: segment.confidence,
                    speakerLabel: nil
                )
            },
            confidence: legacyResult.confidence,
            speakerCount: 1
        )
    }
}

// MARK: - Document Conversion

extension SpeechAnalyzerService {
    /// Convert analysis result to a format suitable for chunking
    func analysisToDocument(_ result: SpeechAnalysisResult, sourceFile: String) -> String {
        var header = [
            "[Audio Analysis]",
            "Source: \(sourceFile)",
            "Duration: \(formatDuration(result.duration))",
            "Language: \(result.language.displayName)",
        ]
        // Zero means the transcriber reported no confidence. A figure nobody measured is not indexed.
        if result.confidence > 0 {
            header.append("Confidence: \(Int(result.confidence * 100))%")
        }
        // Written only when speakers were told apart, which neither transcriber does: every transcript said "Speakers: 1",
        // an interview's too (2026-12-24).
        if result.speakerCount > 1 { header.append("Speakers: \(result.speakerCount)") }
        var output = header.joined(separator: "\n") + "\n\n---\n"

        output += result.text

        // Append speaker-tagged segments if multiple speakers detected
        if result.speakerCount > 1 {
            output += "\n\n--- Speaker Timeline ---\n\n"
            var currentSpeaker: String?
            for utterance in result.utterances {
                if let speaker = utterance.speakerLabel, speaker != currentSpeaker {
                    currentSpeaker = speaker
                    output += "\n[\(speaker)] "
                }
                output += utterance.text + " "
            }
        }

        return output
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}
