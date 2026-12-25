import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif
#if os(macOS)
    import AppKit
#endif

/// SwiftUI wrapper around `UIActivityViewController` (Share Sheet).
///
/// Used for sharing chat messages and user-generated report payloads.
#if canImport(UIKit)
    struct ActivityView: UIViewControllerRepresentable {
        let activityItems: [Any]
        var applicationActivities: [UIActivity]? = nil
        /// The title and icon the sheet shows above its apps (5.7).
        var preview: ShareSheetPreview? = nil

        func makeUIViewController(context _: Context) -> UIActivityViewController {
            let controller = UIActivityViewController(
                activityItems: PreviewedShareItem.items(activityItems, preview: preview),
                applicationActivities: applicationActivities)
            // Where the share went (5.8 journal): Apple's activity id, or "thirdParty" for another app's (its id names
            // an app the person has), and whether a picture was in it.
            if VerificationJournal.isEnabled {
                let items = activityItems.count
                let png = activityItems.contains { ($0 as? URL)?.pathExtension.lowercased() == "png" }
                controller.completionWithItemsHandler = { activity, completed, _, error in
                    let id = activity?.rawValue
                    VerificationJournal.record(
                        "share.sheet", error != nil ? .failed : completed ? .ok : .cancelled,
                        ["activity": id.map { $0.hasPrefix("com.apple.") ? $0 : "thirdParty" } ?? "none",
                            "items": "\(items)", "png": "\(png)"])
                }
            }
            return controller
        }

        func updateUIViewController(_: UIActivityViewController, context _: Context) {
            // No-op.
        }
    }
#else
    struct ActivityView: View {
        let activityItems: [Any]
        /// The title and icon the share menu shows for the item (5.7).
        var preview: ShareSheetPreview? = nil
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            VStack(spacing: DSSpacing.xl) {
                Image(systemName: "square.and.arrow.up")
                    .scaledFont(size: 32)
                    .foregroundStyle(DSColors.accent)
                
                Text("Share Item")
                    .font(.headline)
                
                if let url = activityItems.first(where: { $0 is URL }) as? URL {
                    ShareLink(item: url) {
                        Label("Share File", systemImage: "doc.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                } else if let string = activityItems.first(where: { $0 is String }) as? String {
                    if let preview, let icon = ShareSheetPreview.appIcon {
                        ShareLink(item: string, preview: SharePreview(preview.title, icon: Image(nsImage: icon))) {
                            Label("Share Text", systemImage: "text.alignleft")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    } else {
                        ShareLink(item: string) {
                            Label("Share Text", systemImage: "text.alignleft")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                } else {
                    Text("No shareable content found.")
                        .foregroundStyle(.secondary)
                }
                
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(DSSpacing.xxl)
            .frame(width: 300)
        }
    }
#endif

#Preview {
    ActivityView(activityItems: ["Sample shared text from OpenIntelligence"])
}

#if os(macOS)
    /// Apple's share menu at the pointer, in the window in front (5.8 Mac redesign). A Mac shares from a menu next to
    /// what is shared; the app opened a sheet holding one large Share button, so sharing took a sheet, a click and a
    /// dismissal.
    @MainActor
    enum MacSharing {
        static func present(_ items: [Any]) {
            guard NSApp.mainWindow?.attachedSheet != nil else { return show(items) }
            // The dialog that asked first is still closing, and a menu opened over it would go with it.
            Task {
                for _ in 0..<20 where NSApp.mainWindow?.attachedSheet != nil {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                show(items)
            }
        }

        private static func show(_ items: [Any]) {
            guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView, !items.isEmpty
            else { return }
            let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let picker = NSSharingServicePicker(items: items)
            picker.show(relativeTo: NSRect(origin: point, size: CGSize(width: 1, height: 1)), of: view, preferredEdge: .minY)
            VerificationJournal.record("share.sheet", ["mac": "picker", "items": "\(items.count)"])
        }
    }

    /// A Save panel over the window for a file the app wrote, such as an exported conversation (5.8 Mac redesign): a
    /// Mac app saves an export where the person picks, where the app showed a sheet with a Share File button.
    @MainActor
    enum MacSavePanel {
        static func save(_ file: URL) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = file.lastPathComponent
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                // AppKit's answer when it can't show the panel at all. It read as Cancel, so nothing was saved and
                // nothing said so (5.9.1).
                if didNotOpen(response) {
                    Log.error("[MacSavePanel] The Save panel didn't open", category: .ui)
                    VerificationJournal.record("export.saved", .failed, ["panel": "didNotOpen"])
                    return warn(about: file.lastPathComponent, reason: "macOS didn't open the Save panel. Try exporting again.")
                }
                guard response == .OK, let destination = panel.url else {
                    VerificationJournal.record("export.saved", .cancelled, [:])
                    return
                }
                do {
                    // Written beside the old file and then swapped in. The old one was removed first, so a save that
                    // then failed lost it (2026-12-24).
                    try Data(contentsOf: file).write(to: destination, options: .atomic)
                    VerificationJournal.record("export.saved", .ok, ["ext": destination.pathExtension])
                } catch {
                    Log.error("[MacSavePanel] Save failed: \(error.localizedDescription)", category: .ui)
                    VerificationJournal.record("export.saved", .failed, ["ext": destination.pathExtension])
                    warn(about: destination.lastPathComponent, reason: error.localizedDescription)
                }
            }
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                panel.beginSheetModal(for: window) { response in MainActor.assumeIsolated { finish(response) } }
            } else {
                panel.begin { response in MainActor.assumeIsolated { finish(response) } }
            }
        }

        /// `NSSavePanel` answers `.abort` "if the panel fails to display" (NSSavePanel.h), which is what an app without
        /// the read-write file entitlement gets.
        static func didNotOpen(_ response: NSApplication.ModalResponse) -> Bool { response == .abort }

        /// Says that a file wasn't saved, and why, once the panel has closed.
        private static func warn(about name: String, reason: String) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "\u{201C}\(name)\u{201D} couldn't be saved"
            alert.informativeText = reason
            DispatchQueue.main.async { _ = alert.runModal() }
        }
    }
#endif

extension View {
    /// The share sheet on iPhone and iPad, and Apple's share menu at the pointer on a Mac (5.8), for whatever `item`
    /// is set to.
    func shareSheet<Item: Identifiable>(
        item: Binding<Item?>,
        items: @escaping (Item) -> [Any],
        preview: @escaping (Item) -> ShareSheetPreview? = { _ in nil }
    ) -> some View {
        #if os(macOS)
            onChange(of: item.wrappedValue?.id) { _, _ in
                guard let value = item.wrappedValue else { return }
                item.wrappedValue = nil
                MacSharing.present(items(value))
            }
        #else
            sheet(item: item) { value in
                ActivityView(activityItems: items(value), preview: preview(value))
            }
        #endif
    }
}
