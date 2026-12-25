//
//  RoundTwoDocumentsLibrarySettingsTests.swift
//  OpenIntelligenceTests
//
//  What Save in Library Settings writes (`LibrarySettingsForm`): only what the person changed since the sheet opened,
//  and a new date only when a setting changed (2026-12-24). How two dated copies merge is `LibrarySettingsSyncTests`.
//  And which files in the import queue make a new translation language wait. Not covered: the sheet itself, its rebuild
//  question, and two devices.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class RoundTwoDocumentsLibrarySettingsTests: XCTestCase {
    private let id = UUID()
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    /// The same each time it is read, dates included.
    private var library: KnowledgeContainer {
        KnowledgeContainer(
            id: id, name: "Taxes", icon: "folder.fill", colorHex: "#111111", createdAt: day, autoAdaptDimension: false,
            chunkingDirective: ChunkingDirective(
                source: .manual, strategy: "balanced", targetWordWindow: 200, overlapWords: 20, updatedAt: day),
            preferredTranslationLanguage: "es", syncMode: .iCloudShared)
    }

    /// Opens the sheet on `opened`, changes the form, and saves over `current`.
    private func save(
        opened: KnowledgeContainer, over current: KnowledgeContainer? = nil, taggingDefault: Bool = true,
        _ change: (inout LibrarySettingsForm) -> Void = { _ in }
    ) -> KnowledgeContainer {
        let form = LibrarySettingsForm(opened, taggingDefault: taggingDefault)
        var edited = form
        change(&edited)
        var result = current ?? opened
        edited.write(to: &result, opened: form, taggingDefault: taggingDefault)
        return result
    }

    func testSavingWithNothingChangedWritesNothing() {
        XCTAssertEqual(save(opened: library), library)
        XCTAssertFalse(LibrarySettingsForm.differ(library, save(opened: library)))

        // A choice this device's default happens to match stays a choice, and a passage size over the limit stays as
        // it was saved.
        var other = library
        other.autoTagOnIngestion = true
        other.chunkingDirective = ChunkingDirective(
            source: .manual, strategy: "precise", targetWordWindow: 900, overlapWords: 400)
        XCTAssertEqual(save(opened: other, taggingDefault: true), other)

        // A library with sizes of its own turned off and none saved gets none, so Save offers no rebuild.
        var plain = library
        plain.chunkingDirective = nil
        XCTAssertNil(save(opened: plain).chunkingDirective)
    }

    /// Another device's rename arrives while the sheet is open, and only the colour is changed here.
    func testAChangeMadeElsewhereWhileTheSheetIsOpenIsKept() {
        var renamed = library
        renamed.name = "Taxes 2026"
        renamed.retrievalConfig = .highAccuracy
        let saved = save(opened: library, over: renamed) { $0.colorHex = "#222222" }
        XCTAssertEqual(saved.name, "Taxes 2026")
        XCTAssertEqual(saved.retrievalConfig, .highAccuracy)
        XCTAssertEqual(saved.colorHex, "#222222")
        XCTAssertTrue(LibrarySettingsForm.differ(renamed, saved))
    }

    func testEachChangeIsWritten() {
        let saved = save(opened: library, taggingDefault: true) {
            $0.name = "  Receipts "
            $0.icon = "doc.fill"
            $0.autoTagOnIngestion = false
            $0.preferredTranslationLanguage = "auto"
        }
        XCTAssertEqual(saved.name, "Receipts")
        XCTAssertEqual(saved.icon, "doc.fill")
        XCTAssertEqual(saved.autoTagOnIngestion, false)
        XCTAssertNil(saved.preferredTranslationLanguage)
        XCTAssertEqual(saved.chunkingDirective, library.chunkingDirective)
    }

    func testABlankNameKeepsTheOldOne() {
        XCTAssertEqual(save(opened: library) { $0.name = "  " }, library)
    }

    func testPassageSizesAreSavedTogether() {
        let resized = save(opened: library) { $0.targetWordWindow = 150 }
        XCTAssertEqual(resized.chunkingDirective?.source, .manual)
        XCTAssertEqual(resized.chunkingDirective?.targetWordWindow, 150)
        XCTAssertEqual(resized.chunkingDirective?.overlapWords, 20)
        XCTAssertEqual(resized.chunkingDirective?.strategy, "balanced")

        let automatic = save(opened: library) { $0.autoAdaptDimension = true }
        XCTAssertTrue(automatic.autoAdaptDimension)
        XCTAssertNil(automatic.chunkingDirective)
    }

    /// A rebuild leaves out a document that is in the queue, so it would keep the old translation language.
    func testFilesInTheQueueMakeANewLanguageWait() {
        let first = UUID()
        func file(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/oi-test/\(name)") }
        func row(_ name: String, in library: UUID?, _ stage: IngestionStage, device: String? = nil) -> IngestionItem {
            IngestionItem(url: file(name), containerId: library, leaseOwnerDeviceId: device, stage: stage)
        }
        let listed = [Document(filename: "a.pdf", fileURL: file("a.pdf"), contentType: .pdf, containerId: id)]
        func waiting(_ rows: [IngestionItem], in library: UUID? = nil) -> Int {
            ContainerSettingsSheet.filesInProgress(
                in: library ?? id, documents: listed, items: rows, firstLibrary: first)
        }

        XCTAssertEqual(waiting([]), 0)
        // Its own rebuild, waiting or paused, and a new file on its way in.
        XCTAssertEqual(waiting([row("a.pdf", in: id, .queued), row("new.pdf", in: id, .paused)]), 2)
        XCTAssertEqual(waiting([row("a.pdf", in: id, .complete), row("new.pdf", in: id, .failed)]), 0)
        XCTAssertEqual(waiting([row("new.pdf", in: UUID(), .embedding)]), 0, "another library's import")
        // Another device's import holds up only a document listed here.
        XCTAssertEqual(waiting([row("new.pdf", in: id, .embedding, device: "another")]), 0)
        XCTAssertEqual(waiting([row("a.pdf", in: id, .embedding, device: "another")]), 1)
        // A row with no library is the first library's.
        XCTAssertEqual(waiting([row("new.pdf", in: nil, .queued)]), 0)
        XCTAssertEqual(waiting([row("new.pdf", in: nil, .queued)], in: first), 1)
    }

    /// Turning sync on, or picking another model, isn't one of the settings a sync merges by date.
    func testSyncModeAndTheEmbeddingModelAreNotDated() {
        var changed = library
        changed.syncMode = .localOnly
        changed.embeddingProviderId = "another"
        changed.embeddingDim = 512
        XCTAssertFalse(LibrarySettingsForm.differ(library, changed))
        changed.colorHex = "#333333"
        XCTAssertTrue(LibrarySettingsForm.differ(library, changed))
    }
}
