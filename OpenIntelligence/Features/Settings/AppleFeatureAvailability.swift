//
//  AppleFeatureAvailability.swift
//  OpenIntelligence
//

import Foundation

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Which Apple Intelligence features can run on this device now, and a short reason for one that can't (5.9.1,
/// 2026-12-24). Through 5.9 Settings listed every feature as on, on every device.
///
/// Spotlight Indexing, Background Maintenance, Speech Analysis, Translation and App Tips aren't here, because none of
/// them needs Apple's language model.
struct AppleFeatureAvailability {
    /// Whether Apple's model can run, and why not.
    var modelRuns: Bool
    var modelReason: AppleIntelligenceUnavailability?
    /// Whether Quotes only is selected.
    var quotesOnly = false
    /// Whether the system says the device supports Writing Tools and Image Playground.
    var systemWritingTools = true
    var systemImagePlayground = true
    /// Why Illustrate would refuse to open, when a privacy choice stops it (`IllustrateGate`).
    var illustrateRefusal: IllustrateGate.Refusal?

    /// Each is nil when the feature can run.
    var writingTools: String? { modelReasonText ?? (systemWritingTools ? nil : "Not supported on this device") }
    /// Siri reads what's on the screen through Apple Intelligence
    /// (developer.apple.com/documentation/appintents/apple-intelligence-and-siri-ai, read 2026-12-24).
    var screenAwareness: String? { modelReasonText }
    var contentTagging: String? { modelReasonText }
    /// With Apple's model selected the suggestions come from the answer's structure even where the model can't run.
    var smartReplies: String? { quotesOnly ? "Not made while Quotes only is selected" : nil }

    var imagePlayground: String? {
        if let modelReasonText { return modelReasonText }
        guard systemImagePlayground else { return "Image Playground isn't available right now" }
        switch illustrateRefusal {
        case .onDevicePicked: return "Needs Private Cloud Compute, and On-Device is picked"
        case .neverAllowed: return "Needs Private Cloud Compute, and its permission is Never"
        case nil: return nil
        }
    }

    /// True where nothing the person does can turn the model on, so a switch for it is off and can't be moved.
    var modelNeverRuns: Bool { !modelRuns && modelReason == .deviceNotEligible }

    private var modelReasonText: String? { modelRuns ? nil : AppleIntelligenceCopy.status(for: modelReason) }

    /// Whether this device supports Writing Tools. The system says yes even when the person hasn't turned it on.
    static var systemSupportsWritingTools: Bool {
        #if canImport(AppKit)
            return NSWritingToolsCoordinator.isWritingToolsAvailable
        #elseif canImport(UIKit)
            return UIWritingToolsCoordinator.isWritingToolsAvailable
        #else
            return false
        #endif
    }

    /// What this device and these settings allow now.
    static func current(capabilities: DeviceCapabilities, settings: SettingsStore?) -> AppleFeatureAvailability {
        var refusal: IllustrateGate.Refusal?
        if case .refused(let reason) = IllustrateGate.decide(
            runsInPrivateCloudCompute: IllustrateGate.systemUsesPrivateCloudCompute,
            picksOnDevice: SavedAnswerRoute.picksOnDevice(store: settings),
            staysOnDevice: SavedAnswerRoute.staysOnDevice(store: settings))
        {
            refusal = reason
        }
        return AppleFeatureAvailability(
            modelRuns: capabilities.supportsFoundationModels,
            modelReason: capabilities.foundationModelUnavailability,
            quotesOnly: settings?.selectedModel == .onDeviceAnalysis,
            systemWritingTools: systemSupportsWritingTools,
            systemImagePlayground: ImagePlaygroundService.shared.isAvailable,
            illustrateRefusal: refusal)
    }
}
