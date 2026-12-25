//
//  AppCommands.swift
//  OpenIntelligence
//

import SwiftUI

/// Menu and keyboard commands: the menu bar on the Mac, and the same shortcuts on an iPad with a
/// keyboard. Through 5.6 the app had none of its own, so a new conversation, an import and each tab
/// could be reached only by pointer or touch.
///
/// Every command posts a destination to `AppNavigationRequest`, the same queue links and actions
/// use, so a command can do nothing a link cannot.
struct OpenIntelligenceCommands: Commands {
    #if os(macOS)
        /// The window in front's requests (5.8 Mac redesign, `MacShellCommands`).
        @FocusedObject private var macCommands: MacShellCommands?
    #endif

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Conversation") {
                MenuCommandJournal.record("newConversation")
                post(.newConversation(libraryId: nil), opening: .chat)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("Add Documents\u{2026}") {
                MenuCommandJournal.record("addDocuments")
                post(.addDocument, opening: .documents)
            }
            .keyboardShortcut("o", modifiers: .command)
        }

        #if !os(macOS)
            // On the Mac the `Settings` scene gives the app menu its Settings… item and Command-comma (5.8).
            CommandGroup(replacing: .appSettings) {
                Button("Settings\u{2026}") {
                    MenuCommandJournal.record("settings")
                    AppNavigationRequest.post(.settings)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        #endif

        CommandMenu("Go") {
            Button("Chat") {
                MenuCommandJournal.record("chat")
                post(.chat, opening: .chat)
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("Documents") {
                MenuCommandJournal.record("documents")
                post(.documents, opening: .documents)
            }
            .keyboardShortcut("2", modifiers: .command)

            #if os(macOS)
                // The Mac window's four areas are Command-1 to Command-4, in the sidebar's order (5.8 Mac redesign);
                // the Import Queue moves to Option-Command-3 there.
                Button("Atlas") {
                    MenuCommandJournal.record("atlas")
                    show(.visualizations)
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("Database") {
                    MenuCommandJournal.record("database")
                    show(.database)
                }
                .keyboardShortcut("4", modifiers: .command)

                Button("Import Queue") {
                    MenuCommandJournal.record("importQueue")
                    post(.importQueue, opening: .documents)
                }
                .keyboardShortcut("3", modifiers: [.command, .option])
            #else
                Button("Import Queue") {
                    MenuCommandJournal.record("importQueue")
                    AppNavigationRequest.post(.importQueue)
                }
                .keyboardShortcut("3", modifiers: .command)
            #endif

            Divider()

            Button("Find in Library\u{2026}") {
                MenuCommandJournal.record("findInLibrary")
                post(.search, opening: .documents)
            }
            .keyboardShortcut("f", modifiers: .command)

            Button("Next Library") {
                MenuCommandJournal.record("nextLibrary")
                LibrarySwitching.post(step: 1)
            }
            .keyboardShortcut("]", modifiers: .command)

            Button("Previous Library") {
                MenuCommandJournal.record("previousLibrary")
                LibrarySwitching.post(step: -1)
            }
            .keyboardShortcut("[", modifiers: .command)
        }
    }

    /// Posts what a command asks for. On a Mac the main window comes forward for it, or one is opened when only the
    /// Settings or Atlas window is there: the command did nothing then through 5.9 (2026-12-24).
    private func post(_ destination: AppDestination, opening screen: AppDestination) {
        #if os(macOS)
            MacServicesProvider.showWindowIfNoneIsOpen(link: AppLink.url(for: screen))
        #endif
        AppNavigationRequest.post(destination)
    }

    #if os(macOS)
        /// Atlas and Database, which no destination names: in the window in front, or the main window comes forward.
        private func show(_ area: ContentView.Tab) {
            if let macCommands { macCommands.areaRequest = area } else { MacShellCommands.show(area) }
        }
    #endif
}

/// The menu or keyboard command that ran (5.8 journal, `menu.command`). A click and its shortcut run the same action,
/// so the journal can't say which was used.
enum MenuCommandJournal {
    static func record(_ command: String) {
        VerificationJournal.record("menu.command", ["command": command])
    }
}

/// Which library "Next Library" and "Previous Library" go to: the list in the order the app keeps
/// it, wrapping at both ends, without the libraries a Focus filter hides (5.7). With one library,
/// or none active, there is nowhere to go.
enum LibrarySwitching {
    nonisolated static func target(from active: UUID, in libraries: [UUID], step: Int) -> UUID? {
        guard libraries.count > 1, let index = libraries.firstIndex(of: active) else { return nil }
        let count = libraries.count
        return libraries[((index + step) % count + count) % count]
    }

    @MainActor
    static func post(step: Int) {
        let libraries = IntentSupport.libraries()
        guard let target = target(from: libraries.activeContainerId, in: libraries.pickableContainers.map(\.id), step: step)
        else { return }
        #if os(macOS)
            MacServicesProvider.showWindowIfNoneIsOpen(link: AppLink.url(for: .documents))
        #endif
        AppNavigationRequest.post(.library(target))
    }
}
