//
//  SettingsView+Account.swift
//  OpenIntelligence
//
//  Part of SettingsView, moved from SettingsView.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import AppIntents
import SwiftUI
import TipKit

#if canImport(FoundationModels)
import FoundationModels
#endif

#if canImport(AppKit)
import AppKit
#endif

extension SettingsView {
    var statusText: String {
        if deviceCapabilities.supportsFoundationModels {
            return "Apple Intelligence Ready"
        } else {
            // "Preparing AI Models..." was shown for every reason, so it never ended on a device
            // that cannot run Apple Intelligence or has it switched off.
            return AppleIntelligenceCopy.status(for: deviceCapabilities.foundationModelUnavailability)
        }
    }

    // MARK: - Plan usage

    /// What the plans screen's panel shows used, from the counts the limits are checked against (5.8, 2026-11-15).
    /// The Plan & Usage page that showed it was folded into the plans screen, which the Plan & Usage row now opens in
    /// one tap; the page's grandfathered-purchase line went with it, and its Lifetime thanks card, whose Send
    /// Feedback and Write Review buttons are on the Settings list's support card.
    var planUsage: PlanUsage {
        // Conversations are limited in each library, so this is the open library's count.
        PlanUsage(
            documents: ragService.countedDocumentCount,
            libraries: containerService.countedLibraryCount,
            chatsInOpenLibrary: containerService.activeContainer.map { ragService.countedThreadCount(for: $0.id) } ?? 0)
    }

}
