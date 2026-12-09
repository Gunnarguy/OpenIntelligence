//
//  CrashReportMail.swift
//  OpenIntelligence
//

import SwiftUI

#if canImport(MessageUI)
    import MessageUI
#endif
#if os(macOS)
    import AppKit
#endif

/// Emails a saved crash report with the whole report attached (5.9). Through 5.8 the email was a `mailto:` link, which
/// cannot carry a file, so it held only the summary: how the app ended and five frames of one thread. A report from an
/// iPad Air on the iPadOS 27.3 beta (2026-12-09, Notion row 43149a74d54f81c39726ccaba8566859) arrived as four Vision
/// frames under Swift Concurrency, not enough to find the cause, while every thread's call stack stayed on the iPad
/// [code_verified: `CrashReports.mailURL` through 5.8; confidence: high].
///
/// On iPhone and iPad the message opens in Mail's compose sheet (`MFMailComposeViewController`) with the report's JSON
/// attached. With no Mail account set up, the share sheet opens with the file instead, so another mail app can send
/// it. On the Mac, when Mail is the default mail app, the system's email service (`NSSharingService` `.composeEmail`)
/// opens a message with the file. With another mail app as the default (Outlook, Spark), Mail would open to its account
/// setup instead, so that app gets the `mailto:` link with the summary and Finder shows the report to attach. Nothing
/// is sent until the person sends it.
struct CrashReportMail: Identifiable {
    let report: URL
    var id: URL { report }
}

extension View {
    /// Opens a message with `mail`'s report attached whenever it is set, and clears it when the message closes.
    func crashReportMail(_ mail: Binding<CrashReportMail?>) -> some View {
        modifier(CrashReportMailModifier(mail: mail))
    }
}

private struct CrashReportMailModifier: ViewModifier {
    @Binding var mail: CrashReportMail?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        #if canImport(MessageUI) && os(iOS)
            content.sheet(item: $mail) { mail in
                CrashReportComposer(report: mail.report) { self.mail = nil }
                    .ignoresSafeArea()
            }
        #elseif os(macOS)
            content.onChange(of: mail?.id) { _, report in
                guard let report else { return }
                CrashReportMail.composeOnMac(report)
                mail = nil
            }
        #else
            content.onChange(of: mail?.id) { _, report in
                guard let report else { return }
                openURL(CrashReports.mailURL(for: report, to: OpenIntelligenceLinks.feedbackEmailAddress))
                mail = nil
            }
        #endif
    }
}

#if canImport(MessageUI) && os(iOS)
    /// Mail's compose sheet with the report attached, or the share sheet with the file when Mail cannot send.
    private struct CrashReportComposer: UIViewControllerRepresentable {
        let report: URL
        let finished: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

        func makeUIViewController(context: Context) -> UIViewController {
            guard MFMailComposeViewController.canSendMail(), let data = try? Data(contentsOf: report) else {
                VerificationJournal.record("crashReport.mail", ["route": "share"])
                let share = UIActivityViewController(activityItems: [report], applicationActivities: nil)
                share.completionWithItemsHandler = { _, _, _, _ in context.coordinator.finished() }
                return share
            }
            VerificationJournal.record("crashReport.mail", ["route": "compose", "bytes": "\(data.count)"])
            let compose = MFMailComposeViewController()
            compose.mailComposeDelegate = context.coordinator
            compose.setToRecipients([OpenIntelligenceLinks.feedbackEmailAddress])
            compose.setSubject(CrashReports.mailSubject(for: report))
            compose.setMessageBody(CrashReports.mailBody(for: report, attached: true), isHTML: false)
            compose.addAttachmentData(data, mimeType: "application/json", fileName: report.lastPathComponent)
            return compose
        }

        func updateUIViewController(_ controller: UIViewController, context: Context) {}

        final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
            let finished: () -> Void
            init(finished: @escaping () -> Void) { self.finished = finished }

            func mailComposeController(
                _ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?
            ) {
                VerificationJournal.record("crashReport.mail.finished", ["result": "\(result.rawValue)"])
                finished()
            }
        }
    }
#endif

#if os(macOS)
    extension CrashReportMail {
        /// Mail with the report attached when Mail is the default mail app; otherwise the default app gets the `mailto:`
        /// link, which carries the summary only, and Finder shows the report so it can be attached.
        static func composeOnMac(_ report: URL) {
            let body = CrashReports.mailBody(for: report, attached: true)
            let mailto = CrashReports.mailURL(for: report, to: OpenIntelligenceLinks.feedbackEmailAddress)
            let defaultMailApp = NSWorkspace.shared.urlForApplication(toOpen: mailto).flatMap { Bundle(url: $0)?.bundleIdentifier }
            if defaultMailApp == "com.apple.mail", let service = NSSharingService(named: .composeEmail),
                service.canPerform(withItems: [body, report])
            {
                service.recipients = [OpenIntelligenceLinks.feedbackEmailAddress]
                service.subject = CrashReports.mailSubject(for: report)
                VerificationJournal.record("crashReport.mail", ["route": "compose"])
                service.perform(withItems: [body, report])
            } else {
                VerificationJournal.record("crashReport.mail", ["route": "mailto", "app": defaultMailApp ?? "none"])
                NSWorkspace.shared.open(mailto)
                NSWorkspace.shared.activateFileViewerSelecting([report])
            }
        }
    }
#endif
