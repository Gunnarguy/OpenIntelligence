//
//  MacServicesProvider.swift
//  OpenIntelligence
//

#if os(macOS)
    import AppKit

    /// The Mac's Services menu (5.7). Select text in any app and choose Ask OpenIntelligence or Add
    /// to OpenIntelligence; select files in Finder and choose Add to OpenIntelligence from Quick
    /// Actions or Services.
    ///
    /// `Info.plist` lists the three under `NSServices`. Each entry's `NSMessage` names a method here,
    /// which the system calls as `<message>:userData:error:` on the main thread.
    final class MacServicesProvider: NSObject {
        static let shared = MacServicesProvider()

        /// The selected text goes into the chat's field, not sent, so it can be read and changed
        /// first.
        @objc func askAboutSelection(
            _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
        ) {
            guard let text = Self.selectedText(on: pasteboard) else {
                VerificationJournal.record("services.request", .failed, ["service": "ask", "error": "noText"])
                error.pointee = "OpenIntelligence received no text." as NSString
                return
            }
            Log.info("[Services] Ask: \(text.count) characters", category: .ui)
            VerificationJournal.record("services.request", .ok, ["service": "ask"])
            NSApplication.shared.activate()
            Self.showWindowIfNoneIsOpen(link: AppLink.url(for: .chat))
            AppNavigationRequest.post(.ask(text))
        }

        /// The selected text is kept as a note and imported like any file handed to the app.
        @objc func addSelectionToLibrary(
            _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
        ) {
            guard let text = Self.selectedText(on: pasteboard) else {
                VerificationJournal.record("services.request", .failed, ["service": "addText", "error": "noText"])
                error.pointee = "OpenIntelligence received no text." as NSString
                return
            }
            do {
                let note = try PastedContentStaging.storeText(text)
                Log.info("[Services] Add text: \(text.count) characters", category: .ingestion)
                VerificationJournal.record(
                    "services.request", .ok, ["service": "addText", "type": note.pathExtension.lowercased()])
                NSApplication.shared.activate()
                Self.showWindowIfNoneIsOpen(link: AppLink.url(for: .documents))
                AppNavigationRequest.post(.importFiles([note]))
            } catch let failure {
                Log.error(
                    "[Services] The text could not be saved: \(failure.localizedDescription)", category: .ingestion)
                VerificationJournal.record("services.request", .failed, ["service": "addText", "error": "saveFailed"])
                error.pointee = "OpenIntelligence couldn't save the text." as NSString
            }
        }

        /// Files selected in Finder, copied into the app off the main actor (a file in iCloud Drive
        /// that is not downloaded is downloaded while it is copied) and imported.
        @objc func addFilesToLibrary(
            _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
        ) {
            let files = Self.fileURLs(on: pasteboard)
            guard !files.isEmpty else {
                VerificationJournal.record("services.request", .failed, ["service": "addFiles", "error": "noFiles"])
                error.pointee = "OpenIntelligence received no files." as NSString
                return
            }
            NSApplication.shared.activate()
            Task {
                let staged = await ImportedFileStaging.copyIntoWorkspaceOffMainActor(files)
                Log.info("[Services] Add files: \(staged.count) of \(files.count) copied", category: .ingestion)
                VerificationJournal.record(
                    "services.request", staged.isEmpty ? .failed : .ok,
                    ["service": "addFiles", "files": "\(files.count)", "staged": "\(staged.count)"])
                guard !staged.isEmpty else { return }
                Self.showWindowIfNoneIsOpen(link: AppLink.url(for: .documents))
                AppNavigationRequest.post(.importFiles(staged))
            }
        }

        /// With every window closed (the system launched the app for a request, or the app is finishing
        /// work before it quits) a request would wait for a window nobody opens. Opening one of the
        /// app's own links makes SwiftUI open a window for it. Only a main window counts: through 5.9 the
        /// Settings or Atlas window did too, and neither takes a request (2026-12-24).
        static func showWindowIfNoneIsOpen(link: URL) {
            guard MacShellCommands.bringForward() == nil else { return }
            NSWorkspace.shared.open(link)
        }

        /// A clicked notification can be what launched the app, and be handled before the launch's own window is on
        /// screen: a link opened then would open a second one. Waits for it until five seconds after the launch.
        static func waitForLaunchWindow() async {
            guard let launched = NSRunningApplication.current.launchDate else { return }
            while MacShellCommands.front == nil, Date().timeIntervalSince(launched) < 5 {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }

        /// The text a service was handed, trimmed, or nil when there is none.
        static func selectedText(on pasteboard: NSPasteboard) -> String? {
            guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !text.isEmpty
            else { return nil }
            return text
        }

        static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
            let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            return (objects as? [URL]) ?? []
        }
    }

    /// Hands the services to the system once the app has launched: "Service requests can arrive
    /// immediately after the service provider is set" (`NSApplication.servicesProvider`).
    ///
    /// Closing the last window quits the app (5.9). Before, the app kept running with no window, no
    /// Dock icon and no app menu, so the menu bar item stayed and nothing on screen could quit it
    /// (the owner's Mac, 2026-12-08: `lsappinfo` listed the windowless app as `BackgroundOnly`
    /// 15 hours after its window was closed). When the last window closes while the engine is
    /// working on this Mac (an answer, an import or rebuild, the summaries and tags written after one, a deletion,
    /// a library's analysis), the app stays open and quits once the engine has been idle for ten
    /// seconds, unless a window is opened again. Only closing a window arms that quit: minimising a
    /// window or hiding the app never does.
    final class OpenIntelligenceMacAppDelegate: NSObject, NSApplicationDelegate {
        /// The wait for the engine to finish after the last window closed, if one is running.
        private var quitWhenIdle: Task<Void, Never>?

        func applicationDidFinishLaunching(_ notification: Notification) {
            NSApplication.shared.servicesProvider = MacServicesProvider.shared
        }

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
            guard Self.engineIsBusy else { return true }
            Log.info("[App] Last window closed while the engine works: quitting when it is done", category: .ui)
            quitWhenIdle?.cancel()
            quitWhenIdle = Task { @MainActor in
                var idleChecks = 0
                // Five idle checks two seconds apart: the engine's flags can drop for a moment between
                // one piece of work and the next (a removal's timer firing, a refresh a finished import
                // asks for).
                while idleChecks < 5 {
                    try? await Task.sleep(for: .seconds(2))
                    if Task.isCancelled || Self.windowIsOpen { return }
                    // The menu bar panel pauses the wait rather than ending it, so the app still quits
                    // after the panel closes.
                    idleChecks = Self.engineIsBusy || Self.menuBarPanelIsOpen ? 0 : idleChecks + 1
                }
                Log.info("[App] Engine idle with no window open: quitting", category: .ui)
                NSApplication.shared.terminate(nil)
            }
            return false
        }

        /// Work this Mac is doing that a quit would cut short: its import queue running (an import a
        /// quit stops resumes at the next launch, but closing a window should not be what stops it), the
        /// summaries and tags written after an import, a deletion waiting in its undo window or running,
        /// a library's analysis, and an answer being written (2026-12-24; the chat holds it, not the engine).
        /// Items in the shared queue that another device is importing are not this Mac's work and do not
        /// count, so they are read from the runner, not from the queue.
        private static var engineIsBusy: Bool {
            let engine = AppServices.shared.ragService
            return engine.isProcessing || engine.ingestionTask != nil || deferredEnrichmentIsRunning
                || engine.hasUnfinishedRemovals || engine.isAnalysingALibrary || AppStateReporting.answerIsRunning
        }

        /// A window the person can see or bring back from the Dock.
        private static var windowIsOpen: Bool {
            NSApplication.shared.windows.contains { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }
        }

        /// The menu bar panel, open and in use: a visible key window that cannot be a main window.
        private static var menuBarPanelIsOpen: Bool {
            NSApplication.shared.windows.contains { !$0.canBecomeMain && $0.isVisible && $0.isKeyWindow }
        }
    }
#endif
