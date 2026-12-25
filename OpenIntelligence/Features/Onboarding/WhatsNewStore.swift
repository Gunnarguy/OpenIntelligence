//
//  WhatsNewStore.swift
//  OpenIntelligence
//
//  Decides whether to show the "what changed" sheet after an update, and holds
//  the release copy.
//
//  The content lives in Swift rather than a bundled file for the same reason
//  `SampleDocumentManager` does: it ships with the binary, cannot go missing, and
//  cannot drift from the version it describes.
//

import Combine
import Foundation

/// One shipped release, as users should hear about it.
struct WhatsNewRelease: Identifiable, Sendable {
    struct Item: Identifiable, Sendable {
        let id = UUID()
        /// SF Symbol shown beside the item.
        let symbol: String
        let title: String
        let detail: String
        /// Shown on a Mac only (5.8): an item about the Mac app means nothing on an iPhone.
        var macOnly: Bool = false
    }

    var id: String { version }

    /// The items this device shows.
    var shownItems: [Item] {
        #if os(macOS)
            items
        #else
            items.filter { !$0.macOnly }
        #endif
    }
    let version: String
    /// One line that says why this update matters. Shown under the title.
    let headline: String
    let items: [Item]
}

@MainActor
final class WhatsNewStore: ObservableObject {
    /// Non-nil when there is something the user has not seen yet.
    @Published var pendingRelease: WhatsNewRelease?

    private let defaults: UserDefaults
    private let currentVersion: String

    private static let lastSeenKey = "whatsNew.lastSeenVersion"

    init(
        defaults: UserDefaults = .standard,
        currentVersion: String? = nil
    ) {
        self.defaults = defaults
        self.currentVersion =
            currentVersion
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    }

    /// Call once when the app becomes active.
    ///
    /// Deliberately silent on a fresh install. Someone opening the app for the very
    /// first time has no "before" to compare against, and the onboarding checklist
    /// already owns that moment, and leading with a changelog would be noise. The first
    /// launch only records the version, so the sheet appears on the first *update*.
    func evaluateOnLaunch() {
        guard !currentVersion.isEmpty else { return }

        let lastSeen = defaults.string(forKey: Self.lastSeenKey)

        guard let lastSeen else {
            // Fresh install: remember where we started, show nothing.
            defaults.set(currentVersion, forKey: Self.lastSeenKey)
            return
        }

        guard lastSeen != currentVersion else { return }

        // Updated since the last launch. Show the notes for the version now running;
        // if this build has none authored, record it silently rather than showing an
        // empty sheet.
        guard let release = Self.releases[currentVersion] else {
            defaults.set(currentVersion, forKey: Self.lastSeenKey)
            return
        }

        pendingRelease = release
    }

    /// Dismiss and do not show this version again.
    func markSeen() {
        defaults.set(currentVersion, forKey: Self.lastSeenKey)
        pendingRelease = nil
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // Release copy
    //
    // Keyed by CFBundleShortVersionString. Wording matches
    // `Docs/USER_CHANGELOG.md` so the store listing, the repo changelog and the
    // in-app sheet all say the same thing.
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

    static let releases: [String: WhatsNewRelease] = [
        // Keyed by CFBundleShortVersionString, and the key must exist or the sheet
        // silently never appears: `evaluateOnLaunch` marks an unknown version as seen and
        // returns. macOS shipped 5.0 as build 379 and is missing everything here; iOS
        // never shipped 5.0 at all, so on iPhone and iPad this is the first 5.x release.
        // 5.3 went live on both platforms on 2026-09-18 with no key here, so every user
        // who updated to it was recorded as seen and shown nothing. The gap is only visible
        // from a later build, which is why `WhatsNewCoverageTests` now fails the build when
        // the newest version in the bundled VersionHistory.md has no entry below.
        "5.9.1": WhatsNewRelease(
            version: "5.9.1",
            headline:
                "5.9.1 is mostly bug fixes. Files added right after you opened 5.9 need to be deleted and added again, and 14 Siri and Shortcuts actions now need your device unlocked.",
            items: [
                .init(
                    symbol: "icloud",
                    title: "If you use iCloud Sync, update every device",
                    detail:
                        "In 5.9, a device that hadn't received iCloud's list of documents or libraries yet could delete files from iCloud that the others still needed. A device that stays on 5.9 can still do that."
                ),
                .init(
                    symbol: "scissors",
                    title: "Files added right after you open the app",
                    detail:
                        "In 5.9, a file added in the first moments after opening the app could have its longer passages cut in two. The text is all there, but those files stay that way until you delete the document and add its file again. Rebuild doesn't fix them, because it uses the passages already stored."
                ),
                .init(
                    symbol: "tray.and.arrow.down",
                    title: "Discard and Undo no longer lose a document",
                    detail:
                        "Discard could delete a finished document with the same contents as a waiting file, or the documents a paused rebuild hadn't reached yet. Undo could bring back a document deleted during a rebuild without its file."
                ),
                .init(
                    symbol: "lock",
                    title: "Siri and Shortcuts actions that need an unlock",
                    detail:
                        "Actions that show what's in your library or delete from it, like Ask My Documents and Export Conversation, now need your device unlocked. An automation that runs one while it's locked asks you first, so one that worked in 5.9 can stop there."
                ),
                .init(
                    symbol: "hand.raised",
                    title: "Just Once covers one question",
                    detail:
                        "In 5.9, with two windows open and a question running in each, Just Once in one could also let the other's question go to Private Cloud Compute without asking. Now it covers only the question you gave it for."
                ),
                .init(
                    symbol: "character.magnify",
                    title: "Keyword search in Japanese, Chinese and Thai",
                    detail:
                        "These are written without spaces, so 5.9 missed most of their words. The app updates your libraries' word index once, and you don't need to add anything again."
                ),
                .init(
                    symbol: "hourglass",
                    title: "A file no longer stays at \"Queued\"",
                    detail:
                        "It happened when you added the file just as another import ended."
                ),
                .init(
                    symbol: "ruler",
                    title: "A range is given whole",
                    detail:
                        "Where the document says \"30-35 psi\", Deep Think or Maximum could answer \"35 psi\"."
                ),
                .init(
                    symbol: "globe",
                    title: "Answers in Chinese, Japanese, Korean and Russian keep their sentences",
                    detail:
                        "Different sentences looked the same to the step that removes repeats, and all but one were dropped."
                ),
                .init(
                    symbol: "exclamationmark.bubble",
                    title: "A message like \"#1 question\" no longer freezes the app",
                    detail:
                        "The message was saved, so the app froze again each time you opened it."
                ),
                .init(
                    symbol: "macwindow",
                    title: "One window no longer ends another window's answer",
                    detail:
                        "With two windows open on a Mac or an iPad, Stop, New Chat, Clear Chat or Go Deeper in one ended the Deep Think or Maximum answer the other was writing."
                ),
                .init(
                    symbol: "icloud",
                    title: "Turning on iCloud Sync no longer removes a library",
                    detail:
                        "If another device had deleted the library from iCloud, turning on sync for the Local Only copy on this one deleted that too. It now stays as Local Only, and the app tells you why."
                )
            ]
        ),
        "5.9": WhatsNewRelease(
            version: "5.9",
            headline:
                "5.9 is about getting the same right answer from the same documents. An answer about one document no longer picks up an earlier answer about another, a number counts only when the document says what it is, and importing a file twice gives the same summary.",
            items: [
                .init(
                    symbol: "checkmark.seal",
                    title: "More right answers in Standard and Deep Think",
                    detail:
                        "I asked 20 test questions twice in each mode. Standard went from 95% right (38 of 40) to 98% (39 of 40), Deep Think from 88% (35 of 40) to 100% (40 of 40), and Maximum from 100% (40 of 40) to 95% (38 of 40). One set of 20 questions, in the iOS 27 Simulator."
                ),
                .init(
                    symbol: "doc.text.magnifyingglass",
                    title: "Asking about one document only reads that document",
                    detail:
                        "Ask About a Document, and a Siri or Shortcuts question about a document, no longer use the chat's earlier answers. With an earlier chat kept, Standard went from 90% right (36 of 40) to 100% (40 of 40)."
                ),
                .init(
                    symbol: "bolt",
                    title: "Questions no longer wait a minute on \"Getting search ready\"",
                    detail:
                        "A first version of search is ready within a few seconds of opening the app, on the CPU, while the faster Neural Engine version gets ready behind it and then takes over. In my tests both put passages in the same order. Before, every question waited for the Neural Engine version, about a minute after an update and sometimes on an ordinary launch."
                ),
                .init(
                    symbol: "number",
                    title: "A number counts only when the document says what it is",
                    detail:
                        "Asked about a warranty no document covers, Standard gave a value from somewhere else in 4 of 18 tries."
                ),
                .init(
                    symbol: "doc.badge.ellipsis",
                    title: "\"Which document\" answers name the document",
                    detail:
                        "The answer names the file it came from, even when other documents are mentioned."
                ),
                .init(
                    symbol: "folder.badge.plus",
                    title: "New Library and Delete work again on the Mac",
                    detail:
                        "In 5.8 they did nothing on the Mac, because the questions they ask were never shown.",
                    macOnly: true
                ),
                .init(
                    symbol: "tablecells",
                    title: "Some PDF tables no longer come in with their columns merged",
                    detail:
                        "79% of 174 table checks on my eight test papers pass now (137), up from 75% (131). Documents you already imported keep the old reading until you import them again."
                ),
                .init(
                    symbol: "globe",
                    title: "A manual printed in many languages gets the right page",
                    detail:
                        "On a 246-page manual in about 15 languages, \"What page is cleaning on?\" named the wrong page. Now Standard and Deep Think both name page 16, the English cleaning section. Documents you already imported keep the old reading until you import them again."
                ),
                .init(
                    symbol: "arrow.triangle.2.circlepath",
                    title: "The same file gets the same summary",
                    detail:
                        "Importing a file twice used to write two different summaries, so two libraries with the same files didn't answer alike."
                ),
                .init(
                    symbol: "doc.viewfinder",
                    title: "A long scanned PDF should no longer end the app on an 8 GB iPad",
                    detail:
                        "In 5.8 iPadOS could end the app partway through one. The import now saves its progress less often, stops redrawing its panel in the background, and draws each page's image once. Text recognition keeps its full speed and waits only while the app is short of memory. I haven't tried it on an 8 GB iPad myself yet."
                ),
                .init(
                    symbol: "xmark.rectangle",
                    title: "Closing the window quits the app",
                    detail:
                        "It used to keep running in the menu bar with no window and nothing that could quit it. The menu bar panel has a Quit button now, and an import that's running finishes before the app quits.",
                    macOnly: true
                ),
                .init(
                    symbol: "envelope",
                    title: "A crash report you email has the whole report attached",
                    detail:
                        "It used to send only a short summary, which often wasn't enough for me to find the cause. On a Mac whose mail app isn't Mail, Finder shows the file to attach. It still has none of your documents, questions or answers, and it leaves only if you send it."
                ),
            ]
        ),
        "5.8": WhatsNewRelease(
            version: "5.8",
            headline:
                "In 5.8 a new search model and a new reranker find the right passage more often in testing, tables come through whole, every citation opens on its exact words, and the app is steadier from launch to answer.",
            items: [
                .init(
                    symbol: "chart.bar.fill",
                    title: "Measured against 5.7",
                    detail:
                        "On 17 mixed test questions asked the same way in both versions, Standard got 15 right where 5.7 got 9, Deep Think 14 where 5.7 got 11, and Maximum 14 where 5.7 got 9. One run each, in the iOS 27 Simulator with Apple's model."
                ),
                .init(
                    symbol: "macwindow",
                    title: "The Mac app works like a Mac app",
                    detail:
                        "A sidebar holds Chat, Documents, Atlas and Database, your libraries and the open library's conversations. Settings is its own window (Command-comma), Documents is a sortable table with details beside it, an answer's details open in a sheet of their own, and Share, Export and Attach use the Mac's own menus and panels.",
                    macOnly: true
                ),
                .init(
                    symbol: "magnifyingglass",
                    title: "A new search model, and a one-time rebuild",
                    detail:
                        "Search now finds passages with IBM's Granite embedding model, licensed for commercial use, in place of MiniLM, whose training data was licensed for research only. In my tests in the app it put a passage from the right document in the top five on 15 of 19 Standard questions, up from 10, and more often in every mode. Each library rebuilds its search index once, by itself, when you open it after the update, keeping the text it already read, so nothing is imported again. A large library takes a while, and on a Mac the rebuild keeps the Mac awake. If you share libraries over iCloud, update every device."
                ),
                .init(
                    symbol: "text.magnifyingglass",
                    title: "Answers find the right passage more often",
                    detail:
                        "The step that re-scores each search's best candidates now uses IBM's Granite reranker. On 246 research-paper questions, the passage holding the answer made the top five 48% of the time with the model the app ships, up from 42%, measured on a Mac. It runs on your device like everything else, and unlike the old one it wasn't trained on data licensed for research only."
                ),
                .init(
                    symbol: "memorychip",
                    title: "The model your device runs, and its window",
                    detail:
                        "Apple says its on-device model AFM 3 Core holds 4K to 8K tokens, and AFM 3 Core Advanced 8K on iPhone Air, iPhone 17 Pro, iPhone 18 Pro, iPhone Duo, M4 or later iPads and M3 or later Macs. The system picks which one a device runs. My M3 Pro Mac runs Advanced at 8,192, and my iPhone 16 Pro Max read 4,096 on iOS 27.0.1 and 8,192 on iOS 27.2.1. Model & Privacy names the model it runs."
                ),
                .init(
                    symbol: "text.append",
                    title: "Long answers no longer stop mid-sentence",
                    detail:
                        "When an answer runs long, Apple's model continues it. Each continuation used to stop after 1,600 more characters, wherever the cut fell, and now runs on into the room the window leaves. If Apple pauses the model while you're away, the answer carries on when you come back, or ends with a line saying it stopped early."
                ),
                .init(
                    symbol: "tablecells",
                    title: "Tables and numbers come through whole",
                    detail:
                        "PDFs are read from their own text wherever they have it, so a table keeps every cell under its column name and far fewer numbers are misread. A table that wrapped a value onto a second line no longer splits in two, and words that sat outside the parts the page scan recognized are kept. On the eight research papers I test import with, it now passes 439 of 515 checks, up from 344 when this work began."
                ),
                .init(
                    symbol: "checkmark.seal",
                    title: "Every citation opens its passage, on the exact words",
                    detail:
                        "Tapping a citation opens any document at the passage, highlighted, with a line saying whether it was found word for word, found in part, or not found. For Word, Excel and the like you see the text the app read from the file. It shows the words are in your document, and whether the answer read them correctly is yours to check."
                ),
                .init(
                    symbol: "brain",
                    title: "Deep Think checks more and waits for you",
                    detail:
                        "Deep Think writes its answer from the passages its searches cited, opens with the answer, checks every claim it lists, and shows Needs Verification only when a claim failed. If you leave while it's working, it finishes when you come back, and if iOS closes the app, the question is asked again the next time you open it. Its panel shows what actually ran."
                ),
                .init(
                    symbol: "flame",
                    title: "Maximum answers from the documents' own words",
                    detail:
                        "Maximum's last step now reads the source passages themselves, not only its notes. On 30 questions asking for a value from a research paper's table it gave the right value on 25, up from 8 without the change. Measured in the iOS 27 Simulator."
                ),
                .init(
                    symbol: "quote.opening",
                    title: "Quotes only really quotes",
                    detail:
                        "When Apple's model isn't available, Quotes only answers with the sentences from your documents, word for word, each with where it came from. No model writes anything, and nothing leaves your device."
                ),
                .init(
                    symbol: "exclamationmark.bubble",
                    title: "No more blank answers, and answers that answer",
                    detail:
                        "If Apple's model stops after a stray number in a Standard answer, the app writes the answer again, and if that fails too it says it couldn't find the answer instead of showing nothing. An answer has to answer the question you asked, and a \"how much\" question gets an amount, not a count."
                ),
                .init(
                    symbol: "bolt",
                    title: "\"Getting search ready\" once, and a steadier app",
                    detail:
                        "The first launch after an update prepares search on the Neural Engine once, and later launches don't redo it. The app no longer freezes for several seconds at launch while it checks a watched folder or waits for iCloud, Chat no longer turns white when you tap its tab again, and taps no longer get lost."
                ),
                .init(
                    symbol: "hand.point.up.left",
                    title: "Small tips, when you need them",
                    detail:
                        "A short tip with a small arrow points out what isn't plain from the screen, like where an answer came from, what Deep Think does or what an icon-only button is for. One shows at a time, at the moment it's useful, and each goes away once you've used it, closed it or seen it three times. Settings › How This Works › Show Me Around brings them back."
                ),
                .init(
                    symbol: "folder.badge.gearshape",
                    title: "Watch a folder",
                    detail:
                        "On Pro and Lifetime, Library Settings has Watch a Folder. New files in it import by themselves, and a changed file replaces the version it imported. Your originals are never changed. On a Mac it checks every few minutes while the app is open, and on iPhone and iPad when you open the app."
                ),
                .init(
                    symbol: "icloud",
                    title: "iCloud libraries stay in step",
                    detail:
                        "A rebuild keeps every document as it is, so your other devices no longer clear and rebuild the same library. Finished imports no longer leave a library marked as still importing, which kept its search index from syncing. Two windows share one engine, and a library's count matches what's in it."
                ),
                .init(
                    symbol: "cpu",
                    title: "Settings show what really happens",
                    detail:
                        "Intelligence Mode and Compute Profile show what each step actually does and hold still as you switch, Active Device shows your device the way Apple and the hardware describe it, with your Mac's model name and the Neural Engine's core count from Apple's specs, and Intelligence Mode no longer lists techniques no mode runs. The X-Ray outlines the chip itself on recent iPhones and iPads, and its labels can be turned off."
                ),
                .init(
                    symbol: "gearshape.2",
                    title: "Settings in fewer, fuller pages",
                    detail:
                        "Model & Privacy holds Apple Intelligence, Private Cloud Compute and where answers are written. General holds Appearance and Notifications, the list is regrouped, Technical Details is one switch for every page, and your plan opens in one tap."
                ),
                .init(
                    symbol: "bubble.left.and.text.bubble.right",
                    title: "A calmer chat",
                    detail:
                        "An answer streams inside its grey bubble from the first word. On iPhone and iPad a swipe in from the left edge opens Evidence Threads, and on a Mac On-Device, Hybrid and PCC are one click in the model menu. After you change a library's documents, earlier answers no longer steer the next one, and New Chat starts clean."
                ),
                .init(
                    symbol: "globe.americas",
                    title: "The Atlas shows only what's real",
                    detail:
                        "Its topics are one list with how much of the library each holds, the counts are the library's own, and the similarity heatmap, which was drawn from random colors, is gone."
                ),
                .init(
                    symbol: "book.closed",
                    title: "The guides don't use your plan",
                    detail:
                        "The app's guides sit in their own OpenIntelligence Guide library, which counts toward neither your documents nor your libraries, so a free plan's five documents and one library are all yours. Rating the app is now Apple's own sheet, and the plans screen says what each plan adds."
                ),
                .init(
                    symbol: "lock.doc",
                    title: "The Guide library stays as it came, and yours starts at Library 1",
                    detail:
                        "The Guide library can't be deleted, emptied or added to, and comes back if it goes missing. A file sent to it goes to your own first library. That library is now Library 1, not General, on every device, and a name you gave it yourself stays."
                ),
                .init(
                    symbol: "number",
                    title: "A number stays with what it belongs to",
                    detail:
                        "A list's numbers reach the model with the names they belong to, so Standard no longer gives one mode's figure for another, and Fact Check marks a number unsupported when the passage gives it to something else. A \"no\" in a passage about something the answer doesn't mention no longer reads as a contradiction."
                ),
                .init(
                    symbol: "speedometer",
                    title: "Tokens per second is the answer's own speed",
                    detail:
                        "The speed under an answer counts only the answer being written, from its first words to its last, not the time spent finding and reading passages. On Deep Think and Maximum it is the final answer's speed."
                ),
            ]
        ),
        "5.7": WhatsNewRelease(
            version: "5.7",
            headline:
                "This one's about getting things in and out of the app.  JSON and JSONL files import as records, Siri and Shortcuts can ask, search and add to your libraries, Spotlight and Visual Intelligence find your documents, and an answer you share takes its sources with it.",
            items: [
                .init(
                    symbol: "curlybraces",
                    title: "JSON and JSONL files import as records",
                    detail:
                        "A .json, .jsonl or .ndjson file used to come in as one long run of raw text, and a .jsonl file couldn't even be chosen in the file picker.  Now each record is its own passage, with its field names and its numbers kept exactly as the file has them."
                ),
                .init(
                    symbol: "tray.and.arrow.down",
                    title: "Very large text and JSONL files import a piece at a time",
                    detail:
                        "A text or JSONL file used to be read, cleaned up and cut into passages all at once, and iOS closed the app on a big one.  Now a file over 8 MB is read a few megabytes at a time, and each piece is indexed and saved before the next one starts.  If an import gets interrupted it picks up where it was, and the import queue has a Pause button."
                ),
                .init(
                    symbol: "mic",
                    title: "Ask out loud",
                    detail:
                        "The chat field has a microphone button on iPhone, iPad and Mac.  Tap it and talk, and your words show up in the field as you speak.  Tap it again to stop, then send when it looks right.  Dictation runs on your device."
                ),
                .init(
                    symbol: "arrow.turn.down.right",
                    title: "Shortcuts actions hand back what they found",
                    detail:
                        "Asking a question from Shortcuts used to show a card and give the shortcut nothing to work with.  Now the ask actions return the answer with its sources, and \"Ask My Documents\" and \"Ask a Library\" let you pick Standard, Deep Think or Maximum."
                ),
                .init(
                    symbol: "hand.raised",
                    title: "Siri asks before using Private Cloud Compute",
                    detail:
                        "When a question you ask with Siri or Shortcuts needs Private Cloud Compute and you haven't said yes or no to it yet, the app comes up and shows the same consent screen the chat does.  If the app can't come up, the question stays on your device."
                ),
                .init(
                    symbol: "plus.rectangle.on.folder",
                    title: "New actions for your libraries",
                    detail:
                        "\"Add to Library\" takes a file, a link or text.  \"Find Passages\" returns the passages matching a search without writing an answer, \"Check a Claim\" tells you whether your documents hold a sentence up, and \"Create Library\", \"Set Active Library\", \"Set Answer Mode\", \"Get Settings\", \"Open Library\" and \"Open Document\" are new too."
                ),
                .init(
                    symbol: "doc.text.magnifyingglass",
                    title: "\"Ask About a Document\" only reads that document",
                    detail:
                        "It used to put the file's name in the question and search the whole library, so the answer could come from a different document.  Now it's searched inside the one you picked and nowhere else."
                ),
                .init(
                    symbol: "camera.viewfinder",
                    title: "Spotlight and Visual Intelligence find your documents",
                    detail:
                        "Spotlight keeps a document until you delete it, and tapping one opens that document.  Point the camera at a label or a printed page, or take a screenshot, and Visual Intelligence lists the documents in your libraries that mention what's in it."
                ),
                .init(
                    symbol: "square.and.arrow.up",
                    title: "A shared answer takes its sources with it",
                    detail:
                        "Share used to send the answer's text and nothing else, so the [S1] and [S2] in it pointed at nothing.  Now the documents and pages it cites are listed under it, with the app's name and its App Store link at the end.  Image makes a card of an answer to post or send."
                ),
                .init(
                    symbol: "arrow.up.doc",
                    title: "Export a conversation",
                    detail:
                        "The chat menu has Export Conversation, as Markdown to read, as JSON Lines for other tools or as a PDF.  Each answer keeps its source list."
                ),
                .init(
                    symbol: "lock.iphone",
                    title: "Long answers on the Lock Screen",
                    detail:
                        "On iPhone and iPad, a question that's still being answered after about ten seconds shows a Live Activity with the step it's on and a Stop button.  Settings, Notifications can also tell you when an import or a long answer is done."
                ),
                .init(
                    symbol: "apps.iphone",
                    title: "A widget",
                    detail:
                        "Add OpenIntelligence to the Home Screen or the Lock Screen.  The small one asks a question, and the medium one has Ask, Add and Scan."
                ),
                .init(
                    symbol: "laptopcomputer",
                    title: "On the Mac",
                    detail:
                        "OpenIntelligence has a menu bar icon for asking, adding documents and searching.  Select text in any app and choose Ask OpenIntelligence from the Services menu, or select files in Finder and choose Add to OpenIntelligence.  The Copy button under an answer copies now, too."
                ),
                .init(
                    symbol: "arrow.triangle.2.circlepath",
                    title: "Handoff, and conversations that follow your library",
                    detail:
                        "What you have open in Chat or Documents on one device can be picked up on your other devices.  In a library set to iCloud Drive, your conversations now sync with it, where before they stayed on the device you had them on."
                ),
                .init(
                    symbol: "map",
                    title: "The Atlas names things from your own documents",
                    detail:
                        "Cluster names used to come from a built-in list of subjects, and they changed from one launch to the next.  Now a cluster is named by the words that set it apart from the rest of the library, each axis is labeled at both ends, and the same library gives the same map every time."
                ),
                .init(
                    symbol: "pause.circle",
                    title: "An interrupted import picks up where it was",
                    detail:
                        "If the phone locks, you leave the app or the app is updated in the middle of a big PDF or text file, the import continues from the last saved piece and skips the pages and embeddings it already had.  If iOS takes back the time an import had in the background, the banner says it's paused, not that it failed."
                ),
                .init(
                    symbol: "doc.richtext",
                    title: "PDFs over 500 MB import",
                    detail:
                        "A PDF bigger than 500 MB used to be turned away, even though big PDFs are read a few pages at a time.  Now any PDF imports, as long as there's room for it on your device."
                ),
                .init(
                    symbol: "text.quote",
                    title: "Labels open the passage they came from",
                    detail:
                        "A label like [S5] in an answer could open nothing, or the passage next to the right one.  Now each label opens the passage the answer was written from, Deep Think included.  Searches no longer pick up stray letters like PA, RE and DO from inside your words, and if the app closes in the middle of an answer there's an Ask again button."
                ),
                .init(
                    symbol: "bolt",
                    title: "The app answers sooner after you open it",
                    detail:
                        "For the first several seconds after opening, the app could freeze while it checked your iCloud libraries, and starting an import could freeze it for two to four seconds.  Both now happen in the background."
                ),
                .init(
                    symbol: "paintbrush",
                    title: "Every screen has the same look",
                    detail:
                        "Spacing, corners and colors were different from screen to screen.  They match now, and color only means something: green, orange and red for status, and one color per answer mode."
                ),
            ]
        ),
        "5.6": WhatsNewRelease(
            version: "5.6",
            headline:
                "This one's about your first few answers.  The citations in an answer open now, numbers and times come through the way your document wrote them, and the Verified badge only shows when a check actually ran and passed.",
            items: [
                .init(
                    symbol: "link",
                    title: "Citations open",
                    detail:
                        "An answer cites its sources as [S1], [S2] and so on, and tapping one did nothing, because the app only made a link out of a bare [3].  Now each one opens the passage it came from."
                ),
                .init(
                    symbol: "number",
                    title: "Numbers and times stay the way your document wrote them",
                    detail:
                        "After the model wrote an answer, a cleanup step that's there to remove repeated sentences rebuilt every answer, repeats or not, and it split the text at every period, so \"$300.00\" came out with a space in the middle and \"10:00 p.m.\" lost its \"m.\"  Now it leaves an answer alone unless it finds a real repeat."
                ),
                .init(
                    symbol: "rectangle.2.swap",
                    title: "Two facts don't get merged into one",
                    detail:
                        "That same cleanup could treat \"E1 is an open circuit\" and \"E2 is a short circuit\" as one sentence said twice and drop one of them.  Sentences with different numbers or codes are never treated as repeats now."
                ),
                .init(
                    symbol: "text.badge.minus",
                    title: "Answers stop ending with my own prompt",
                    detail:
                        "When the app wasn't confident in what it found, some answers ended with a line like \"What sources show, What's missing, Confidence note\", which was part of my own prompt.  That line's gone, and the app asks for one plain sentence about what your documents don't cover instead."
                ),
                .init(
                    symbol: "checkmark.shield",
                    title: "Verified means a check ran and passed",
                    detail:
                        "The badge showed Verified for any answer that wasn't on a short list of failures, so an answer whose checks failed, or never ran, still said Verified.  Now it says Verified, Unverified or Not Checked, and Fact Check counts the claims it actually supported."
                ),
                .init(
                    symbol: "hand.raised",
                    title: "\"Just Once\" means once",
                    detail:
                        "In Deep Think and Maximum, choosing Just Once on the consent sheet carried over, so the next Deep Think or Maximum question could go to Private Cloud Compute without asking.  Now Just Once covers one question."
                ),
                .init(
                    symbol: "iphone.slash",
                    title: "It tells you when your device can't run Apple Intelligence",
                    detail:
                        "Chat used to say \"Enable it in Settings\" even on a device that can't turn Apple Intelligence on, and Settings said \"Preparing AI Models...\" forever.  Now the app tells you which (not supported on this device, turned off, or still downloading) and what still works without it."
                ),
            ]
        ),
        "5.5": WhatsNewRelease(
            version: "5.5",
            headline:
                "One fix and lower prices this time.  A \"how much\" question could get answered with a number from a totally different document, with a Verified badge on it.",
            items: [
                .init(
                    symbol: "scalemass",
                    title: "\"How much\" questions stop grabbing numbers from the wrong document",
                    detail:
                        "On my Mac, \"How much notice do I have to give before I move out?\" came back \"1 lb.\" from an air fryer manual, marked Verified.  Any \"how much\" made the app treat every measurement it found as a possible answer, and a weight like \"1 lb\" could pass for a liquid.  Now it only goes looking for a volume when you ask about fuel, gas, oil, coolant or a tank, or what something holds, so that question goes to the model instead.  The model still got it wrong on my Mac (it said at least 30 days, the lease says 60) and still marked it Verified, so I'm not done with it."
                ),
                .init(
                    symbol: "ruler",
                    title: "Capacities like \"4.5L\" count as liters",
                    detail:
                        "When you ask how much something holds, \"4.5L\" counts the same as \"4.5 L\" now."
                ),
                .init(
                    symbol: "tag",
                    title: "Pro costs less from October 1",
                    detail:
                        "Pro is $4.99 a month or $24.99 a year in the US, down from $5.99 and $29.99, and it's lower in most other countries too.  If you're already subscribed, you renew at the lower price automatically.  Lifetime is $49.99 now, down from its $59.99 regular price, and it's just called Lifetime."
                ),
                .init(
                    symbol: "percent",
                    title: "Each plan does the math for you",
                    detail:
                        "The plans screen shows what Annual saves over twelve months of Monthly and what it works out to per month, and it says when Lifetime costs less than a year of Monthly.  Every number comes from your own App Store's prices, so it's right in your currency."
                ),
            ]
        ),
        "5.4": WhatsNewRelease(
            version: "5.4",
            headline:
                "This one's all about answers.  They're done when the last word shows up, and most Deep Think and Maximum answers write out in front of you now.  5.3 never got this screen (my bad), so what it changed is down below too.",
            items: [
                .init(
                    symbol: "text.cursor",
                    title: "Finished answers don't sit there anymore",
                    detail:
                        "If you asked Standard for one specific fact, it ran a second check after the answer was already written, and the text box stayed locked for 19 seconds to almost three minutes on my Mac.  Now that check only runs when the app's own verification flags something, and you can type your next question while it does."
                ),
                .init(
                    symbol: "text.bubble",
                    title: "Deep Think and Maximum write in front of you",
                    detail:
                        "They used to show nothing until every single step was done, then the whole answer at once.  Now you watch the final answer get written for most questions, with \"Refining…\" while a later step might still improve it.  Short Standard answers stream too."
                ),
                .init(
                    symbol: "bell.badge",
                    title: "You'll know when an answer's done",
                    detail:
                        "On iPhone you get a light tap when it finishes, plus a badge on the Chat tab if you were somewhere else.  The timer keeps running when you come back.  And if iOS cuts off the background time, whatever the answer already wrote stays in the chat with a note saying why."
                ),
                .init(
                    symbol: "doc.text.magnifyingglass",
                    title: "From 5.3: Apple's own detector reads addresses, dates and amounts",
                    detail:
                        "When a page gets read, addresses, phone numbers, dates, money, measurements, flight numbers and tracking numbers get recognized for what they actually are.  My old pattern matching only knew US phone numbers and three currencies (so a European invoice came back with no amounts at all).  Right now this covers text inside tables."
                ),
                .init(
                    symbol: "slider.horizontal.3",
                    title: "From 5.3: Adapt to the question, off until you turn it on",
                    detail:
                        "It's in Model Parameters.  The app picks how careful or how loose an answer should be from what you actually asked, so asking for the same figure twice should get you the same figure, and a comparison gets more room to work.  You can also write your own reasoning profile for answers that go to Private Cloud Compute.  It's off by default because nobody's shown it makes answers better yet, and the three penalty sliders now say straight up that Apple Intelligence ignores them."
                ),
                .init(
                    symbol: "lightbulb.fill",
                    title: "From 5.3: The sample library's questions are back",
                    detail:
                        "They're hand-written for the three sample documents, and one leftover duplicate was enough to switch them off, which is where \"What is nothing?\" came from.  Duplicates get cleaned up now, the hand-written set shows whenever the three samples are there, and a set built before Apple Intelligence was ready gets rebuilt by the model."
                ),
                .init(
                    symbol: "circle.lefthalf.filled",
                    title: "From 5.3: The welcome screens follow light and dark mode",
                    detail:
                        "They were always dark, so light mode gave you a white app with one navy screen stuck at the front of it, and the clock and battery basically vanished on top of it.  Light mode gets its own warm off-white design now, not the dark one flipped."
                ),
            ]
        ),
        "5.3": WhatsNewRelease(
            version: "5.3",
            headline:
                "Lifetime is on sale until September 30, and the app now says so using the App Store's own price for your country. The upgrade screen leads with what a plan actually changes, which is the daily cap on Maximum mode and how much you can keep, not the model. Every plan runs the same model.",
            items: [
                .init(
                    symbol: "tag.fill",
                    title: "When Lifetime is on sale, the app says so",
                    detail:
                        "One line at the top of the Chat and Documents tabs, for anyone who has not bought, with the real percentage and the real last day. Both numbers come from the App Store's own price for your country against the regular price, so the line cannot claim a discount that is not running. Dismiss it and it stays away until a new sale."
                ),
                .init(
                    symbol: "square.stack.3d.up.fill",
                    title: "The upgrade screen leads with what a plan actually changes",
                    detail:
                        "It used to list storage numbers first and say nothing about the model. Every plan runs the same model: Apple Intelligence on your device, Deep Think, and Private Cloud Compute after you approve what would be sent. What Pro and Lifetime change is the daily cap on Maximum mode, three runs a day on the free plan and none on a paid one, plus how many documents and libraries you can keep."
                ),
                .init(
                    symbol: "star.bubble.fill",
                    title: "A thumbs-up now offers to write a review",
                    detail:
                        "Apple's rating sheet gives stars and never a written review, and a written review is what someone reads on the store page. So when you thumb-up an answer, the app asks once per version whether you would rate it, write a review, or send feedback. The Lifetime card also says how many months of Pro Annual its price buys, from the store's own prices."
                ),
                .init(
                    symbol: "lightbulb.fill",
                    title: "The sample library's suggested questions are back",
                    detail:
                        "They were written by hand for the three sample documents, and one leftover duplicate of a sample was enough to switch them off: the app decided the library was no longer the sample library and built questions from templates instead, which is where \"What is nothing?\" came from. Duplicate copies are now removed on the next visit to the Documents tab, the hand-written set shows whenever the library holds the three samples, and a set built before Apple Intelligence was ready gets rebuilt by the model."
                ),
                .init(
                    symbol: "circle.lefthalf.filled",
                    title: "The welcome screens follow your light or dark setting",
                    detail:
                        "They were always dark, whatever the rest of the app was doing, so turning the phone to light mode gave you a white app with one navy screen at the front of it. The status bar was the real casualty: iOS draws the clock and battery in dark ink on a light screen, and the welcome screen underneath was nearly black, so they simply vanished. The light version is a warm off-white rather than the dark one flipped."
                ),
            ]
        ),
        "5.2": WhatsNewRelease(
            version: "5.2",
            headline:
                "Private Cloud Compute is on. Every release since 4.6 carried it compiled out, waiting on iOS and macOS 27. Reading, searching and checking your files still never leave the device. The one step that can, writing the answer, asks you first.",
            items: [
                .init(
                    symbol: "cloud.fill",
                    title: "Questions too big for the on-device model can be written on Apple's servers",
                    detail:
                        "When the passages that answer a question will not fit the model on your device, the writing step can go to Apple's Private Cloud Compute. Everything before it, reading your files, searching them and choosing what to cite, and everything after it, checking the answer against those passages, still happens here. Requires iOS, iPadOS or macOS 27."
                ),
                .init(
                    symbol: "hand.raised.fill",
                    title: "Nothing leaves without asking",
                    detail:
                        "Before anything is sent, a sheet shows what would go: how many passages, how large, and why. Allow it once, allow it always, or keep everything on the device. Pin routing to On-Device in Settings and the question never comes up."
                ),
                .init(
                    symbol: "signpost.right.and.left.fill",
                    title: "Every answer says where it was written",
                    detail:
                        "Expand the metrics bar under an answer to see On-Device or Private Cloud Compute. Apple's servers keep nothing after the answer, the connection is end-to-end encrypted, and the request is not accessible to Apple or to the developer."
                ),
                .init(
                    symbol: "text.badge.checkmark",
                    title: "The app now describes the build you are running",
                    detail:
                        "How It Works and the About screen used to say the app asks before sending to Private Cloud Compute, on builds that could not send anything. They read the wrong check. The built-in guides, the Glossary and the Settings capability list now pick their wording on the same condition the code uses."
                ),
            ]
        ),
        "5.1": WhatsNewRelease(
            version: "5.1",
            headline:
                "Importing a large document on the Mac had become slow enough to be unusable, and the app kept working away while idle. This release is those two, better text recognition on every platform, and built-in guides that finally describe the app you are running. On iPhone and iPad it also brings across the two Mac-only releases before it.",
            items: [
                .init(
                    symbol: "doc.richtext",
                    title: "The Mac was drawing every PDF page four times too large",
                    detail:
                        "Each page was rendered at four times the resolution requested, then copied through an uncompressed image format and straight back, once per page. On a Retina display that was roughly 370 MB written and read per page, for nothing. The iPhone never did this. Each page is now drawn once, at the size asked for."
                ),
                .init(
                    symbol: "moon.zzz",
                    title: "An idle app was re-reading every search index seventeen times a second",
                    detail:
                        "A background timer kept finding one library in a state it could not resolve and reloaded every index on each pass whether or not anything had changed. Left running for a few hours it built a backlog it could never clear and stopped responding. Indexes are now re-read only when they have actually changed on disk."
                ),
                .init(
                    symbol: "arrow.clockwise.circle",
                    title: "A paused import no longer looks lost",
                    detail:
                        "Quitting during a large PDF import and reopening showed the document at zero, as though the work was gone. It never was: the app has always resumed from the last page it finished. But the screen said otherwise, and removing the item is the one action that does discard that progress. A resumed import now reports how many pages it already has."
                ),
                .init(
                    symbol: "character.book.closed",
                    title: "Text recognition is told the document's language instead of guessing it",
                    detail:
                        "The app was asking the system to guess each page's language while also handing it a list of thirteen to choose from. A wrong guess corrects words against the wrong dictionary, which damages text rather than just slowing things down. The language is now worked out once from the document itself. Page images also go to recognition scaled to what is needed to read the smallest real print, instead of at the slowest possible setting."
                ),
                .init(
                    symbol: "book.pages",
                    title: "The built-in guides describe this version of the app",
                    detail:
                        "The three sample documents said complex questions were sent to Private Cloud Compute, which nothing in this build does, and knew nothing about how importing works. They are rewritten from the code: every format the app reads, what happens during an import and after a quit, what each quality mode actually changes, and what Private Cloud Compute will add when it arrives with iOS and macOS 27. If you already imported them, they update in place."
                ),
                .init(
                    symbol: "app.badge",
                    title: "The Mac icon is no longer a square",
                    detail:
                        "Every Mac icon was a solid square filling the whole tile, and the dark version still carried a thin blue rim from the light one. Both are redrawn to sit inside the rounded shape macOS expects. The iPhone and iPad icons were already correct."
                ),
            ]
        ),
        "5.0.2": WhatsNewRelease(
            version: "5.0.2",
            headline:
                "Mac only. There was no way to get a document into the app: the Add Documents button opened nothing, and dragging a file onto the window did nothing either. Both are fixed.",
            items: [
                .init(
                    symbol: "folder.badge.plus",
                    title: "The Add Documents button opened nothing",
                    detail:
                        "The button asked macOS for a file picker at the one moment the system refuses to open one, so the request was discarded and no window ever appeared. The two file buttons inside a chat had the same fault. All three now ask at a point the system accepts."
                ),
                .init(
                    symbol: "arrow.down.doc",
                    title: "Drag files from Finder straight into a library",
                    detail:
                        "Nothing in the app was listening for a dropped file. The whole library area now accepts them, and dropped files go through the same size and plan checks and the same import review as picked ones. Folders are not accepted yet. Drop the files from inside them."
                ),
                .init(
                    symbol: "sidebar.left",
                    title: "Library Settings was unreadable on the Mac",
                    detail:
                        "The screen was drawn as a narrow strip beside a large blank area, squeezed hard enough to break words apart. It was built on an older navigation container that macOS turns into a two-pane layout. It now uses a single column at a sensible width."
                ),
                .init(
                    symbol: "doc.on.doc",
                    title: "The built-in samples were quietly duplicating themselves",
                    detail:
                        "When a sample is corrected in a new version the app replaces your copy, but it was deleting the original and not the duplicate an earlier update had left behind, so each round added one more. Existing duplicates are cleaned up on the next update, and documents you named yourself are never touched."
                ),
            ]
        ),
        "5.0.1": WhatsNewRelease(
            version: "5.0.1",
            headline:
                "Turning the performance up was making the app slower, Macs were being held to iPhone limits, and the Documents tab was waiting on a number it never showed you. This release is those three and the rest of what came after 5.0.",
            items: [
                .init(
                    symbol: "gauge.with.dots.needle.67percent",
                    title: "Turning performance up was making it slower",
                    detail:
                        "Efficiency, Balanced, Performance and Maximum were inverted: climbing the ladder removed hardware instead of adding it, so the setting meant to unlock the machine was quietly holding it back. Each option now says which of the CPU, GPU and Neural Engine it engages, and the selector shows you all four instead of hiding three behind a menu."
                ),
                .init(
                    symbol: "desktopcomputer",
                    title: "Macs were being given iPhone-sized limits",
                    detail:
                        "The app sorts devices into capability tiers, and base M4 and M5 Macs had been demoted for a reason that did not survive checking. They now sit alongside their Pro and Max siblings, which is what their actual throughput supports."
                ),
                .init(
                    symbol: "cpu",
                    title: "It understands Apple chips that do not exist yet",
                    detail:
                        "A chip this build has never heard of used to read as two generations old and fall back to the slowest settings. Newer silicon now scales forward instead. One hardware reading was also reporting a ceiling of 1,073,741,824 threads, which was three separate limits multiplied together."
                ),
                .init(
                    symbol: "bolt.horizontal",
                    title: "The Documents tab stopped waiting on a number it never showed you",
                    detail:
                        "Opening it counted your cached documents first, and that count feeds one row that stays hidden unless the count is above zero. On the device this was traced on it was zero, so the row was never drawn. It cost up to 393 milliseconds on every single open, and it was the slowest thing in a log of nearly six thousand lines."
                ),
                .init(
                    symbol: "tag",
                    title: "The Atlas was labelling a medical paper \"API Reference\"",
                    detail:
                        "Cluster labels were matched on letters rather than words, so \"api\" inside \"therapies\" and \"min\" inside \"dopamine\" were enough to name a group. The same mistake existed in three separate copies of the labelling code. A tag that appears only once in a document also no longer describes it."
                ),
                .init(
                    symbol: "hourglass",
                    title: "\"Analyzing corpus…\" was never analyzing anything",
                    detail:
                        "It was an empty state wearing a progress indicator, and it could not finish because nothing had been started. Choosing a library on the Database screen is also a row of buttons now rather than a menu, which matters when you have eight of them."
                ),
                .init(
                    symbol: "slider.horizontal.3",
                    title: "The Temperature slider did nothing on one setting",
                    detail:
                        "Greedy sampling always takes the most likely next word, so temperature has no effect on it, but the slider stayed live and looked like it was doing something. It is now disabled there and says why. The Deep Think card also described a minimum number of passes that never existed."
                ),
                .init(
                    symbol: "rotate.right",
                    title: "Rotating the device left black rectangles on screen",
                    detail:
                        "The floating hardware readout lives in its own window and was clamping itself against screen bounds that never rotate. The chip and haptic engine outlines stay put when you turn the device, because the hardware does not move. The readout itself now also shows free memory."
                ),
            ]
        ),
        "5.0": WhatsNewRelease(
            version: "5.0",
            headline:
                "Documents were quietly losing parts of themselves, answers were built from a fraction of what was found, and the app was rewriting your library on every launch. This release is the search for all three.",
            items: [
                .init(
                    symbol: "scissors",
                    title: "More than half of every document never reached the search index",
                    detail:
                        "A limit in the text handling cut every passage at about a quarter of what the model could actually read, and the length check returned the same number for every input, so nothing looked wrong. Across a real library, 90% of passages were cut short. This is the main reason your libraries offer to rebuild once."
                ),
                .init(
                    symbol: "brain",
                    title: "The search index was reading the wrong part of the model",
                    detail:
                        "Every document you have ever added was indexed using one position of the AI model instead of averaging the whole passage. It was never broken enough to notice and it made search markedly worse. Your libraries will offer to rebuild once, and searching improves substantially afterwards."
                ),
                .init(
                    symbol: "doc.richtext",
                    title: "Two-column pages are read column by column, not straight across",
                    detail:
                        "Papers, reports and anything set in two columns were read across the gutter, so the end of a line on the left ran into the start of a line on the right. Pages could also come out in the wrong order. Both are fixed, and the stored text now matches what is on the page."
                ),
                .init(
                    symbol: "checkmark.seal",
                    title: "A finished answer can no longer be replaced by a worse one",
                    detail:
                        "A final editing pass could swap a complete, cited answer for a short stub, or strip its citations out, and nothing checked before it did. Every replacement is now checked first. An answer that claims your documents say nothing while citing them is caught and retried."
                ),
                .init(
                    symbol: "books.vertical",
                    title: "Reference lists stopped outranking the papers that cited them",
                    detail:
                        "A bibliography is the strongest keyword match on a page and the weakest evidence, so answers were being built from lists of author names. Reference sections now rank lower, and a document's tags are no longer generated from them."
                ),
                .init(
                    symbol: "text.magnifyingglass",
                    title: "Deep Think was answering from a fraction of what it found",
                    detail:
                        "It retrieved the right passages and then discarded most of them before writing, including the single best one. It now keeps the most relevant evidence and says in the logs what it left out."
                ),
                .init(
                    symbol: "hare",
                    title: "Deep Think is roughly three times faster",
                    detail:
                        "On a smaller library it kept re-reading passages it had already read, word for word, for about a third of its total time. It now stops once it has covered the material, and still reads everything it retrieved."
                ),
                .init(
                    symbol: "wrench.and.screwdriver",
                    title: "Four ways a library could lose its answers while keeping its documents, closed",
                    detail:
                        "A library could look fine and answer nothing, with no warning, sometimes for an entire session. Detection now runs the moment a question comes back empty, and a repair no longer reports success when it was blocked from doing anything."
                ),
                .init(
                    symbol: "arrow.triangle.2.circlepath",
                    title: "Importing certain documents could freeze the whole queue",
                    detail:
                        "One file lookup could deadlock, and everything queued behind it waited forever with no explanation. Fixed at the root. A stuck import can no longer take the rest of the queue down with it."
                ),
                .init(
                    symbol: "arrow.left.arrow.right.square",
                    title: "Switching libraries no longer resets your place or flashes the screen",
                    detail:
                        "The library picker was rebuilding itself from scratch on certain switches, which reset it back to your first library and made the whole screen visibly redraw."
                ),
                .init(
                    symbol: "quote.opening",
                    title: "Citations always point at a real source now",
                    detail:
                        "An answer could cite a source number past the end of its own list, and confidence still reported a reassuring middle number. Citations are checked before you see them, and confidence can now report a genuine failure."
                ),
                .init(
                    symbol: "arrow.triangle.merge",
                    title: "Combining keyword and meaning-based search stopped losing to keyword search alone",
                    detail:
                        "The two are supposed to complement each other. The combined result was ranking worse than plain keyword search by itself. It no longer does."
                ),
                .init(
                    symbol: "character.book.closed",
                    title: "Plain English definitions open reliably, and cover a lot more of the app",
                    detail:
                        "Tapping a term could animate to nothing and leave the back button pointed at a blank screen. That's fixed. Seven new entries too, including the difference between Standard, Deep Think and Maximum, and what confidence and the trust badges actually mean."
                ),
                .init(
                    symbol: "icloud",
                    title: "iCloud sync stopped re-uploading libraries that had not changed",
                    detail:
                        "Every sync rewrote each library's index whether or not anything differed, and each rewrite looked like a change and started another one. Hundreds of megabytes per launch, for nothing."
                ),
                .init(
                    symbol: "bolt",
                    title: "The app starts faster and reaches the first screen sooner",
                    detail:
                        "A 43 MB model loaded on every launch before anything appeared, even if you never asked a question. It now loads the first time it is actually needed."
                ),
                .init(
                    symbol: "bubble.left.and.text.bubble.right",
                    title: "Leaving the chat tab no longer kills the answer",
                    detail:
                        "Switching away mid-answer used to cancel it and throw away everything written so far, with nothing to explain why. The chat also keeps your scroll position instead of jumping to the newest message."
                ),
                .init(
                    symbol: "hand.tap",
                    title: "The document screen is one tap everywhere",
                    detail:
                        "Add, search, settings and both delete actions are five icons on a single row instead of two buttons and a hidden menu. Press-and-hold on a library behaves like the rest of iOS instead of fighting the scroll."
                ),
                .init(
                    symbol: "tablecells",
                    title: "Tables, images and scanned pages survive importing",
                    detail:
                        "Word tables were read into rows and then dropped. Images collapsed to one unbroken line. A fully scanned PDF reported scanning zero pages."
                ),
                .init(
                    symbol: "exclamationmark.triangle",
                    title: "Pages, Numbers and Keynote files now fail clearly",
                    detail: "They were never actually readable. Importing one no longer looks like it worked."
                ),
            ]
        ),
        // iOS 4.8 was developer-rejected and never shipped, so an iPhone coming
        // from 4.7 sees all of this for the first time. macOS 4.8 was approved,
        // so a Mac coming from it only finds the iCloud item new. One list
        // serves both; the alternative is a per-platform key for one bullet.
        "4.9": WhatsNewRelease(
            version: "4.9",
            headline: "Deep Think and Maximum weren't wired up correctly. This release connects them.",
            items: [
                .init(
                    symbol: "brain",
                    title: "Deep Think and Maximum actually reason now",
                    detail: "Previously they returned Standard quality answers after a much longer wait."
                ),
                .init(
                    symbol: "quote.opening",
                    title: "Answers cite their sources in every mode",
                    detail: "Maximum produced none at all."
                ),
                .init(
                    symbol: "iphone",
                    title: "On-Device covers the entire query",
                    detail: "Including the final answer. The model picker now governs every mode, not just Standard."
                ),
                .init(
                    symbol: "gauge.with.dots.needle.33percent",
                    title: "Both modes stop when they're finished",
                    detail: "Typically halving the time Maximum takes."
                ),
                .init(
                    symbol: "doc.on.doc",
                    title: "Documents stop disappearing after import",
                    detail: "One that finished while the library was saving could be dropped from the list."
                ),
                .init(
                    symbol: "icloud",
                    title: "iCloud libraries stop asking you to re-import",
                    detail: "Documents processed on one device now carry over to your others."
                ),
                .init(
                    symbol: "doc.badge.plus",
                    title: "Document import works on Mac",
                    detail: "The file picker there was a placeholder."
                ),
            ]
        ),
    ]
}
