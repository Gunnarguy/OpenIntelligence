//
//  FoundationModelTokenBudget.swift
//  OpenIntelligence
//
//  Created by Gunnar Hostetler on 6/8/26.
//

import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Thread-safe helper that centralizes token budget, transcript token estimation,
/// character-to-token fallback ratios, and output reserve logic for on-device and cloud
/// foundation models conforming to WWDC26 Apple Intelligence specs.
public struct FoundationModelTokenBudget: Sendable {
    
    // MARK: - Constants
    
    /// Default token budget for context packing
    public nonisolated static let defaultTokenBudget = 3200
    
    /// Default context length window for standard model session
    public nonisolated static let baseContextLength = 4096
    
    #if DEBUG
    /// Debug builds only: the on-device window `contextSize(isAppleFMOnDevice: true)` reports instead of the
    /// model's own. `DeepThinkRetrievalGoldenTests` records retrieval under 4,096 and 8,192 tokens (Apple's
    /// documented window and the one a Mac on macOS 27 reported) because the window sets how many neighbouring
    /// passages parent expansion admits. Nil, the default, reads the model.
    nonisolated(unsafe) public static var onDeviceContextSizeOverrideForTesting: Int?
    #endif

    /// Returns the context window size (tokens) based on execution mode/location.
    public nonisolated static func contextSize(isAppleFMOnDevice: Bool) -> Int {
        #if DEBUG
        if isAppleFMOnDevice, let forced = onDeviceContextSizeOverrideForTesting { return forced }
        #endif
        if isAppleFMOnDevice {
            // The model reads 0 while it is unavailable to the app, which includes the app being in the background
            // (5.8, 2026-11-19): on the owner's iPhone an answer resumed after he left the app was packed with
            // "base=0 ... 800 chars", its lead passage cut to 412 of 1,137 characters, and it said the manual gave no
            // temperature for chicken; asked again in front it read 8,192 and answered 165°F. Packing uses the last
            // real reading in this launch, or Apple's documented 4,096 before there is one.
            let live = liveOnDeviceContextSize
            if live > 0 {
                lastOnDeviceContextLock.withLock { lastOnDeviceContext = live }
                return live
            }
            return lastOnDeviceContextLock.withLock { lastOnDeviceContext } ?? baseContextLength
        }
        // PCC contextSize is async on iOS/macOS 27. Callers performing a
        // routing decision must prefer `LiveFoundationModelCapabilityProvider`.
        return 32768
    }
    
    /// The window this device reports for Apple's on-device model, for text a person reads, or nil where the model
    /// is unavailable, where `SystemLanguageModel.default.contextSize` reads 0 (5.7). Apple documents 4,096 tokens
    /// (TN3193); a Mac (M3 Pro) on macOS 27 reported 8,192 (measured 2026-10-05).
    public nonisolated static var reportedOnDeviceContextSize: Int? {
        #if DEBUG
        if let forced = onDeviceContextSizeOverrideForTesting { return forced }
        #endif
        // Asked first: below 27 the window can read 4,096 with no model on the device (2026-12-24).
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
        }
        #endif
        let size = liveOnDeviceContextSize
        return size > 0 ? size : nil
    }

    /// `SystemLanguageModel.default.contextSize` as the model reports it now: 0 while it is unavailable to the app.
    nonisolated static var liveOnDeviceContextSize: Int {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            return SystemLanguageModel.default.contextSize
        }
        #endif
        return baseContextLength
    }

    private nonisolated static let lastOnDeviceContextLock = NSLock()
    private nonisolated(unsafe) static var lastOnDeviceContext: Int?

    /// Apple's name for the on-device model this device runs ("AFM 3 Core" or "AFM 3 Core Advanced",
    /// `SystemLanguageModel.variant.displayName`, iOS and macOS 27), or nil before 27 or where the model isn't
    /// available. Read from the device, never a table: which device gets which model is Apple's to decide.
    public nonisolated static var reportedOnDeviceModelName: String? {
        #if canImport(FoundationModels)
            if #available(iOS 27.0, macOS 27.0, *) {
                let model = SystemLanguageModel.default
                guard case .available = model.availability else { return nil }
                let name = model.variant.displayName.trimmingCharacters(in: .whitespaces)
                return name.isEmpty ? nil : name
            }
        #endif
        return nil
    }

    /// Returns the dynamic token budget leaving a safety buffer.
    public nonisolated static func tokenBudget(isAppleFMOnDevice: Bool) -> Int {
        let size = contextSize(isAppleFMOnDevice: isAppleFMOnDevice)
        let safetyBuffer = isAppleFMOnDevice ? 800 : 2048
        return max(1000, size - safetyBuffer)
    }
    
    /// Empirically validated on-device Apple FM ratio: ~1.4 chars/token
    public nonisolated static let onDeviceCharsPerToken = 1.4
    
    /// Cloud fallback model ratio: ~2.5 chars/token
    public nonisolated static let cloudFallbackCharsPerToken = 2.5
    
    /// Estimated tokens per character for packing calculations (~0.71 tokens/char)
    public nonisolated static let tokensPerChar = 0.71
    
    // MARK: - Calculations
    
    /// Get the conservative characters-per-token ratio based on execution location.
    public nonisolated static func conservativeCharsPerToken(isAppleFMOnDevice: Bool) -> Double {
        return isAppleFMOnDevice ? onDeviceCharsPerToken : cloudFallbackCharsPerToken
    }
    
    /// Estimate token count conservatively for a given character count.
    public nonisolated static func estimateTokens(charsCount: Int, isAppleFMOnDevice: Bool) -> Int {
        let ratio = conservativeCharsPerToken(isAppleFMOnDevice: isAppleFMOnDevice)
        return max(1, Int(ceil(Double(charsCount) / ratio)))
    }
    
    /// Estimate token count conservatively for a given string.
    public nonisolated static func estimateTokens(for text: String, isAppleFMOnDevice: Bool) -> Int {
        return estimateTokens(charsCount: text.count, isAppleFMOnDevice: isAppleFMOnDevice)
    }
    
    /// ContextPacking-oriented character to token estimation (approx. 0.71 tokens/char).
    public nonisolated static func estimateTokensForCharCount(_ charsCount: Int) -> Int {
        return Int(ceil(Double(charsCount) * tokensPerChar))
    }
    
    // MARK: - Transcript Token Estimation
    
    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    static func snapshot(
        contextSize: Int,
        instructions: String,
        tools: [any Tool] = [],
        transcript: Transcript? = nil,
        evidence: String,
        outputReserve: Int,
        schemaReserve: Int = 0,
        reasoningReserve: Int = 0,
        safetyReserve: Int = 256
    ) async -> ContextBudgetSnapshot {
        if #available(iOS 26.4, macOS 26.4, *) {
            do {
                let model = SystemLanguageModel.default
                async let instructionCount = model.tokenCount(for: Instructions(instructions))
                async let toolCount = model.tokenCount(for: tools)
                async let evidenceCount = model.tokenCount(for: Prompt(evidence))
                let historyCount: Int
                if let transcript {
                    historyCount = try await model.tokenCount(for: Array(transcript))
                } else {
                    historyCount = 0
                }
                let (resolvedInstructions, resolvedTools, resolvedEvidence) = try await (
                    instructionCount,
                    toolCount,
                    evidenceCount
                )
                return ContextBudgetSnapshot(
                    contextSize: contextSize,
                    instructions: resolvedInstructions,
                    tools: resolvedTools,
                    schema: schemaReserve,
                    history: historyCount,
                    evidence: resolvedEvidence,
                    output: outputReserve,
                    reasoning: reasoningReserve,
                    safety: safetyReserve,
                    source: .sdkExact
                )
            } catch {
                // Fall through to conservative estimates. Routing records the
                // source so an estimate is never presented as an exact SDK count.
            }
        }

        return ContextBudgetSnapshot(
            contextSize: contextSize,
            instructions: estimateTokens(for: instructions, isAppleFMOnDevice: true),
            tools: tools.isEmpty ? 0 : 1000,
            schema: schemaReserve,
            history: transcript.map(estimateTranscriptTokens) ?? 0,
            evidence: estimateTokens(for: evidence, isAppleFMOnDevice: true),
            output: outputReserve,
            reasoning: reasoningReserve,
            safety: safetyReserve,
            source: .conservativeFallback
        )
    }

    /// Estimate token count of a Transcript entry list for Apple Foundation Models.
    @available(iOS 26.0, macOS 26.0, *)
    public nonisolated static func estimateTranscriptTokens(_ transcript: Transcript) -> Int {
        var totalChars = 0
        for entry in transcript {
            switch entry {
            case let .instructions(inst):
                totalChars += String(describing: inst).count
            case let .prompt(prompt):
                totalChars += String(describing: prompt).count
            case let .response(resp):
                totalChars += String(describing: resp).count
            case let .toolCalls(calls):
                // Tool calls are typically compact JSON: ~100 chars per tool call average
                totalChars += calls.count * 100
            case let .toolOutput(output):
                totalChars += String(describing: output).count
            #if compiler(>=6.4)
            case let .reasoning(reasoning):
                totalChars += String(describing: reasoning).count
            #endif
            @unknown default:
                totalChars += 50 // Conservative estimate for unknown types
            }
        }
        return max(0, Int(ceil(Double(totalChars) / onDeviceCharsPerToken)))
    }
    #endif
}
