//
//  AudioTranscriptionService.swift
//  OpenIntelligence
//
//  Transcribe audio and video files for RAG indexing using Speech.framework.
//  Supports: Voice memos, meeting recordings, podcasts, video narration.
//

import AVFoundation
import Combine
import Foundation
import NaturalLanguage
import Speech

/// Result of audio transcription
struct TranscriptionResult: Sendable {
    let text: String
    let duration: TimeInterval
    let language: DetectedLanguage
    let segments: [TranscriptionSegment]
    let confidence: Float

    /// Whether transcription was successful
    var isSuccessful: Bool { !text.isEmpty }

    /// Word count for chunk estimation
    var wordCount: Int {
        text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.count
    }
}

/// A time-stamped segment of transcription
struct TranscriptionSegment: Sendable {
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
    let confidence: Float
}

/// Errors during transcription
enum TranscriptionError: Error, LocalizedError {
    case authorizationDenied
    case recognizerUnavailable
    case unsupportedFormat
    case fileTooLarge(maxSeconds: Int)
    case transcriptionFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .authorizationDenied:
            return "Speech recognition isn't allowed. Turn it on in Settings → Privacy & Security → Speech Recognition."
        case .recognizerUnavailable:
            return "This device can't read speech in the recording's language right now."
        case .unsupportedFormat:
            return "Unsupported audio format. Supported: M4A, AAC, MP3, WAV, AIFF, CAF, MP4, M4V, MOV."
        case let .fileTooLarge(max):
            return "Audio file too long. Maximum duration: \(max / 60) minutes."
        case let .transcriptionFailed(reason):
            return "Transcription failed: \(reason)"
        case .cancelled:
            return "Transcription was cancelled."
        }
    }
}

/// Service for transcribing audio/video files to text
@MainActor
final class AudioTranscriptionService: ObservableObject {
    static let shared = AudioTranscriptionService()

    // MARK: - Published State

    @Published private(set) var isTranscribing = false
    @Published private(set) var progress: Double = 0.0
    @Published private(set) var currentFile: String?

    // MARK: - Configuration

    /// Maximum single-segment duration for speech recognition (10 minutes default)
    let maxSegmentSeconds: Int = 600

    /// Maximum total audio duration for segmented transcription (2 hours default)
    let maxTotalDurationSeconds: Int = 7200

    /// Supported file extensions
    let supportedExtensions: Set<String> = [
        "m4a", "aac", "mp3", "wav", "wave", "caf", "aiff", "aif", "mp4", "mov", "m4v",
    ]

    // MARK: - State

    private var currentTask: SFSpeechRecognitionTask?
    /// Stops a recognition and ends the wait for it, whether or not the recognizer reports being stopped.
    private var stopHandlers: [UUID: () -> Void] = [:]
    private var recognizer: SFSpeechRecognizer?

    private init() {
        // Default to English recognizer
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    // MARK: - Authorization

    /// Check if speech recognition is authorized
    func checkAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    /// Request authorization if not already granted
    func requestAuthorization() async throws {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }

        switch status {
        case .authorized:
            return
        case .denied, .restricted:
            throw TranscriptionError.authorizationDenied
        case .notDetermined:
            throw TranscriptionError.authorizationDenied
        @unknown default:
            throw TranscriptionError.authorizationDenied
        }
    }

    // MARK: - Public API

    /// Check if a file can be transcribed
    func canTranscribe(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return supportedExtensions.contains(ext)
    }

    /// Transcribe an audio or video file
    func transcribe(url: URL, language: NLLanguage = .english) async throws -> TranscriptionResult {
        // Validate authorization
        try await requestAuthorization()

        // Validate file type
        guard canTranscribe(url: url) else {
            throw TranscriptionError.unsupportedFormat
        }

        // Get audio duration
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds

        guard duration <= Double(maxTotalDurationSeconds) else {
            throw TranscriptionError.fileTooLarge(maxSeconds: maxTotalDurationSeconds)
        }

        // Set up recognizer for the target language
        let locale = Locale(identifier: language.rawValue)
        VerificationJournal.record("speech.transcribe", .started, ["engine": "SFSpeechRecognizer", "language": language.rawValue])
        if let speechRecognizer = SFSpeechRecognizer(locale: locale),
           speechRecognizer.isAvailable
        {
            recognizer = speechRecognizer
        } else {
            // English in any region falls back to "en-US". Another language read as English is English words that nobody
            // said, stored under that language's name (2026-12-24).
            guard locale.language.languageCode == .english else {
                Log.warning("[AudioTranscription] No recognizer for \(language.rawValue) now", category: .retrieval)
                throw TranscriptionError.recognizerUnavailable
            }
            recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            guard recognizer?.isAvailable == true else {
                throw TranscriptionError.recognizerUnavailable
            }
        }

        // Update UI state
        isTranscribing = true
        progress = 0.0
        currentFile = url.lastPathComponent

        defer {
            isTranscribing = false
            progress = 1.0
            currentFile = nil
        }

        Log.info("[AudioTranscription] Starting transcription: \(url.lastPathComponent) (\(Int(duration))s)", category: .retrieval)

        // Perform transcription (segment if needed)
        let result: TranscriptionResult
        if duration <= Double(maxSegmentSeconds) {
            result = try await performTranscription(url: url, duration: duration, language: language)
        } else {
            result = try await transcribeInSegments(url: url, duration: duration, language: language)
        }

        Log.info("[AudioTranscription] Complete: \(result.wordCount) words, \(Int(result.confidence * 100))% confidence", category: .retrieval)

        return result
    }

    /// Cancel current transcription
    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        isTranscribing = false
    }

    // MARK: - Private Implementation

    private func performTranscription(
        url: URL,
        duration: TimeInterval,
        language: NLLanguage
    ) async throws -> TranscriptionResult {
        guard let recognizer = recognizer else {
            throw TranscriptionError.recognizerUnavailable
        }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = true // Privacy: always on-device

        // Add context hints if available
        request.taskHint = .dictation

        // A cancelled import stops the recognizer. It ran on to the end of the recording (2026-12-24).
        let id = UUID()
        defer { stopHandlers[id] = nil }
        return try await withTaskCancellationHandler {
            try await recognize(request, with: recognizer, duration: duration, language: language, id: id)
        } onCancel: {
            Task { @MainActor in self.stopHandlers[id]?() }
        }
    }

    private func recognize(
        _ request: SFSpeechURLRecognitionRequest,
        with recognizer: SFSpeechRecognizer,
        duration: TimeInterval,
        language: NLLanguage,
        id: UUID
    ) async throws -> TranscriptionResult {
        try await withCheckedThrowingContinuation { continuation in
            var isFinished = false
            let finish: (Result<TranscriptionResult, Error>) -> Void = { result in
                guard !isFinished else { return }
                isFinished = true
                continuation.resume(with: result)
            }
            var segments: [TranscriptionSegment] = []
            var totalConfidence: Float = 0
            var segmentCount = 0

            let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                if let error = error {
                    let nsError = error as NSError
                    if nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 1 {
                        // User cancelled
                        finish(.failure(TranscriptionError.cancelled))
                    } else if Self.saysNoSpeech(nsError) {
                        // In the app's own words: the system's are in the device's language, and its code is gone once
                        // it is wrapped.
                        finish(.failure(TranscriptionError.transcriptionFailed("No speech detected")))
                    } else {
                        finish(.failure(TranscriptionError.transcriptionFailed(error.localizedDescription)))
                    }
                    return
                }

                guard let result = result else { return }

                // Update progress based on transcribed segments
                if result.isFinal {
                    // Extract segments with timestamps
                    for segment in result.bestTranscription.segments {
                        segments.append(TranscriptionSegment(
                            text: segment.substring,
                            startTime: segment.timestamp,
                            endTime: segment.timestamp + segment.duration,
                            confidence: segment.confidence
                        ))
                        totalConfidence += segment.confidence
                        segmentCount += 1
                    }

                    let avgConfidence = segmentCount > 0 ? totalConfidence / Float(segmentCount) : 0.5

                    let transcriptionResult = TranscriptionResult(
                        text: result.bestTranscription.formattedString,
                        duration: duration,
                        language: DetectedLanguage(
                            code: language,
                            confidence: Double(avgConfidence),
                            displayName: Locale.current.localizedString(forLanguageCode: language.rawValue) ?? language.rawValue
                        ),
                        segments: segments,
                        confidence: avgConfidence
                    )

                    finish(.success(transcriptionResult))
                } else {
                    // Update progress
                    Task { @MainActor in
                        self?.progress = Double(result.bestTranscription.segments.count) / max(1, duration / 2)
                    }
                }
            }
            currentTask = task
            stopHandlers[id] = {
                task.cancel()
                finish(.failure(CancellationError()))
            }
        }
    }

    private func transcribeInSegments(
        url: URL,
        duration: TimeInterval,
        language: NLLanguage
    ) async throws -> TranscriptionResult {
        let asset = AVURLAsset(url: url)
        let segmentLength = Double(maxSegmentSeconds)
        let segmentCount = Int(ceil(duration / segmentLength))

        var combinedText: [String] = []
        var combinedSegments: [TranscriptionSegment] = []
        var totalConfidence: Float = 0
        var totalWordCount = 0

        for index in 0 ..< segmentCount {
            try Task.checkCancellation()
            let startSeconds = Double(index) * segmentLength
            let segmentDuration = min(segmentLength, duration - startSeconds)
            let exportURL = try await exportSegment(asset: asset, startSeconds: startSeconds, duration: segmentDuration)

            defer { try? FileManager.default.removeItem(at: exportURL) }

            do {
                let segmentResult = try await performTranscription(
                    url: exportURL,
                    duration: segmentDuration,
                    language: language
                )

                if !segmentResult.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    combinedText.append(segmentResult.text)
                    let offset = startSeconds
                    combinedSegments.append(contentsOf: offsetSegments(segmentResult.segments, by: offset))

                    let wordCount = segmentResult.wordCount
                    totalWordCount += wordCount
                    totalConfidence += segmentResult.confidence * Float(max(1, wordCount))
                } else {
                    Log.warning("[AudioTranscription] Empty transcription for segment \(index + 1)/\(segmentCount)", category: .retrieval)
                }
            } catch {
                if isNoSpeechError(error) {
                    Log.warning("[AudioTranscription] No speech detected in segment \(index + 1)/\(segmentCount)", category: .retrieval)
                } else {
                    throw error
                }
            }

            progress = Double(index + 1) / Double(segmentCount)
        }

        if combinedText.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw TranscriptionError.transcriptionFailed("No speech detected")
        }

        let avgConfidence = totalWordCount > 0 ? totalConfidence / Float(totalWordCount) : 0.5

        return TranscriptionResult(
            text: combinedText.joined(separator: "\n"),
            duration: duration,
            language: DetectedLanguage(
                code: language,
                confidence: Double(avgConfidence),
                displayName: Locale.current.localizedString(forLanguageCode: language.rawValue) ?? language.rawValue
            ),
            segments: combinedSegments,
            confidence: avgConfidence
        )
    }

    /// A stretch of a recording as a file of its own, which the caller removes.
    func exportSegment(
        asset: AVURLAsset,
        startSeconds: TimeInterval,
        duration: TimeInterval
    ) async throws -> URL {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")

        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw TranscriptionError.transcriptionFailed("Failed to initialize audio exporter")
        }

        exporter.timeRange = CMTimeRange(
            start: CMTime(seconds: startSeconds, preferredTimescale: 600),
            duration: CMTime(seconds: duration, preferredTimescale: 600)
        )

        do {
            try await exporter.export(to: outputURL, as: .m4a)
            return outputURL
        } catch {
            if (error as NSError).code == NSUserCancelledError {
                throw TranscriptionError.cancelled
            }
            throw TranscriptionError.transcriptionFailed(error.localizedDescription)
        }
    }

    private func offsetSegments(_ segments: [TranscriptionSegment], by offset: TimeInterval) -> [TranscriptionSegment] {
        segments.map { segment in
            TranscriptionSegment(
                text: segment.text,
                startTime: segment.startTime + offset,
                endTime: segment.endTime + offset,
                confidence: segment.confidence
            )
        }
    }

    func isNoSpeechError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if Self.saysNoSpeech(nsError) { return true }

        if let transcriptionError = error as? TranscriptionError {
            if case let .transcriptionFailed(reason) = transcriptionError {
                return reason.lowercased().contains("no speech")
            }
        }

        return nsError.localizedDescription.lowercased().contains("no speech")
    }

    /// The recognizer's "Failed to recognize any speech.", by the domain and code Apple lists for it
    /// (`SFSpeechRecognitionTask.h`, iOS 27.0 SDK). Through 5.9 the code was looked for in `SFSpeechErrorDomain`, which
    /// has no 1110, so only the English words matched, and on a device in another language one silent stretch of a long
    /// recording failed all of it (2026-12-24).
    nonisolated static func saysNoSpeech(_ error: NSError) -> Bool {
        error.domain == "kAFAssistantErrorDomain" && error.code == 1110
    }
}

// MARK: - DocumentProcessor Extension

extension AudioTranscriptionService {
    /// Convert transcription to a format suitable for chunking
    func transcriptionToDocument(_ result: TranscriptionResult, sourceFile: String) -> String {
        var output = """
        [Audio Transcription]
        Source: \(sourceFile)
        Duration: \(formatDuration(result.duration))
        Language: \(result.language.displayName)
        Confidence: \(Int(result.confidence * 100))%

        ---

        """

        output += result.text

        return output
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}
