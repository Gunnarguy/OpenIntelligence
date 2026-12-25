//
//  Night591OpenedFilesTests.swift
//  OpenIntelligenceTests
//
//  A file opened from another app and left without choosing is offered again at the next launch (5.9.1). Through 5.9
//  its copy stayed in the app's storage with nothing listing it. Some of these use the app's own folders and remove what
//  they made, so none runs on a Mac, where those are the person's. Not covered: the panel at launch, which takes a file
//  handed over by another app and a second launch, and the import review's buttons.
//

import XCTest

@testable import OpenIntelligence

final class Night591OpenedFilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("Night591OpenedFilesTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #endif
    }

    override func tearDownWithError() throws {
        guard folder != nil else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    private func leave(_ name: String, in holder: String, made: Date) throws -> URL {
        let place = folder.appendingPathComponent(holder, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appendingPathComponent(name)
        try Data("text".utf8).write(to: file)
        try FileManager.default.setAttributes([.creationDate: made], ofItemAtPath: place.path)
        return file
    }

    func testWhatEarlierRunsLeftIsFoundOldestFirstAndKept() async throws {
        let now = Date()
        // 5.9 named each folder with a UUID alone.
        try leave("Second.pdf", in: UUID().uuidString, made: now.addingTimeInterval(-60))
        try leave("First.pdf", in: UUID().uuidString, made: now.addingTimeInterval(-3_600))
        try leave("Third.pdf", in: "\(UUID().uuidString)_\(UUID().uuidString)", made: now)
        try leave(".DS_Store", in: UUID().uuidString, made: now)

        let left = await ImportedFileStaging.leftFromAnEarlierRun(in: folder)
        XCTAssertEqual(left.map(\.lastPathComponent), ["First.pdf", "Second.pdf", "Third.pdf"])
        let again = await ImportedFileStaging.leftFromAnEarlierRun(in: folder)
        XCTAssertEqual(again.count, 3, "looking for them removed some")
    }

    func testAFolderThatIsNotThereHoldsNothing() async {
        let left = await ImportedFileStaging.leftFromAnEarlierRun(in: folder.appendingPathComponent("none"))
        XCTAssertEqual(left, [])
    }

    /// A file opened a moment ago is on screen already, so it isn't offered a second time.
    func testAFileOpenedInThisRunIsNotOfferedAgain() async throws {
        let source = folder.appendingPathComponent("night591-\(UUID().uuidString).txt")
        try Data("text".utf8).write(to: source)
        let copies = await ImportedFileStaging.copyForViewingOffMainActor([source])
        defer { ImportedFileStaging.discardViewingCopies(copies) }
        let copy = try XCTUnwrap(copies.first)
        XCTAssertNotEqual(copy.path, source.path, "no copy was made")

        XCTAssertFalse(ImportedFileStaging.isFromAnEarlierRun(copy))
        let left = await ImportedFileStaging.leftFromAnEarlierRun()
        XCTAssertFalse(left.contains { $0.lastPathComponent == copy.lastPathComponent })
    }

    /// What an earlier run left waits while a file opened in this one does.
    func testAFileOfThisRunHoldsTheOthersBack() async throws {
        try leave("Earlier.pdf", in: UUID().uuidString, made: Date())
        let earlierOnly = await ImportedFileStaging.holdsFilesOfThisRun(in: folder)
        XCTAssertFalse(earlierOnly)

        let copies = await ImportedFileStaging.copyForViewingOffMainActor([try source("now")])
        defer { ImportedFileStaging.discardViewingCopies(copies) }
        XCTAssertEqual(copies.count, 1)
        let opened = await ImportedFileStaging.holdsFilesOfThisRun()
        XCTAssertTrue(opened)
    }

    /// A copy the app's end cut short isn't offered as the whole file, and doesn't stay in the app's storage.
    func testACopyCutShortIsNeverOffered() async throws {
        let cutShort = try leave(ImportedFileStaging.unfinishedCopyName, in: UUID().uuidString, made: Date())
        try leave("Whole.pdf", in: UUID().uuidString, made: Date())
        let left = await ImportedFileStaging.leftFromAnEarlierRun(in: folder)
        XCTAssertEqual(left.map(\.lastPathComponent), ["Whole.pdf"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cutShort.path))
    }

    func testAFinishedCopyHasTheFilesNameAndNothingBesideIt() async throws {
        let original = try source("whole")
        let copies = await ImportedFileStaging.copyForViewingOffMainActor([original])
        defer { ImportedFileStaging.discardViewingCopies(copies) }
        let copy = try XCTUnwrap(copies.first)
        XCTAssertEqual(copy.lastPathComponent, original.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: original))
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: copy.deletingLastPathComponent().path),
            [original.lastPathComponent])
    }

    // MARK: - Adding

    /// Copies files as "Open in" does, then as Add does. All of it is removed when the test ends.
    private func added(_ names: [String]) async throws -> (copies: [URL], staged: [URL]) {
        let copies = await ImportedFileStaging.copyForViewingOffMainActor(try names.map(source))
        let staged = await ImportedFileStaging.stageOpened(copies).files
        addTeardownBlock {
            ImportedFileStaging.discardViewingCopies(copies)
            staged.forEach { try? FileManager.default.removeItem(at: $0) }
        }
        guard copies.count == names.count, staged.count == names.count else { throw CocoaError(.fileWriteUnknown) }
        return (copies, staged)
    }

    private func isThere(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    private func names(_ files: [URL]) -> [String] { files.map(\.lastPathComponent).sorted() }

    /// The viewing copy can be the only one on the device. It went as its file was queued at first, and with an import
    /// ahead of it that filled the plan, the file then failed and was lost.
    func testAViewingCopyStaysUntilItsOwnFileIsInTheLibrary() async throws {
        let (copies, staged) = try await added(["first", "second"])
        for copy in copies { XCTAssertTrue(isThere(copy), "gone before it was imported") }

        ImportedFileStaging.importEnded(of: try source("another"), error: nil)
        ImportedFileStaging.importEnded(of: staged[0], error: DocumentQuotaError(limit: 5))
        for copy in copies { XCTAssertTrue(isThere(copy), "gone, and its own file isn't imported") }
        XCTAssertNil(ImportedFileStaging.failure(of: copies[0]), "a full plan was said to be the file's fault")

        ImportedFileStaging.importEnded(of: staged[0], error: nil)
        XCTAssertFalse(isThere(copies[0]), "its file is in the library")
        XCTAssertTrue(isThere(copies[1]))
    }

    /// The import queue is what says that an import has ended.
    @MainActor
    func testTheQueueSaysWhenAFileIsInTheLibrary() async throws {
        keepTheAppsSavedImportQueue()
        let said = RAGService.importEnded
        defer { RAGService.importEnded = said }
        var ended: [URL] = []
        RAGService.importEnded = { file, _ in ended.append(file) }
        let engine = RAGService()
        engine.asksThroughRelay = true  // Reads no saved imports.
        let file = try source("queued")
        var rebuild = IngestionItem(url: try source("rebuild"))
        rebuild.metrics.isRebuild = true
        let item = IngestionItem(url: file)
        engine.ingestionItems = [item, rebuild]
        defer { engine.ingestionItems = [] }

        engine.updateIngestionItem(id: item.id, filename: "a", stage: .storing, detail: "Storing", savesQueue: false)
        XCTAssertEqual(ended, [], "not in the library yet")
        for id in [item.id, item.id, rebuild.id] {
            engine.updateIngestionItem(id: id, filename: "a", stage: .complete, detail: "Complete", savesQueue: false)
        }
        XCTAssertEqual(ended.map(\.lastPathComponent), [file.lastPathComponent], "once, and not for a rebuild")
    }

    func testAFailedImportsReasonIsKeptWithTheFileUntilItIsAddedAgain() async throws {
        let (copies, staged) = try await added(["locked"])
        ImportedFileStaging.importEnded(of: staged[0], error: CocoaError(.fileReadCorruptFile))
        XCTAssertTrue(isThere(copies[0]))
        XCTAssertEqual(
            ImportedFileStaging.failure(of: copies[0]), CocoaError(.fileReadCorruptFile).localizedDescription)
        XCTAssertNil(ImportedFileStaging.failure(of: try source("another")))

        let again = await ImportedFileStaging.stageOpened(copies)
        defer { again.files.forEach { try? FileManager.default.removeItem(at: $0) } }
        XCTAssertNil(ImportedFileStaging.failure(of: copies[0]), "the reason of an earlier try")
    }

    /// The app can close at any moment after Add.
    func testTheNextLaunchAsksOnlyAboutFilesNothingDecides() async throws {
        let (copies, staged) = try await added(["imported", "queued", "neither"])
        let untouched = await ImportedFileStaging.copyForViewingOffMainActor([try source("never-added")])
        defer { ImportedFileStaging.discardViewingCopies(untouched) }

        let asked = ImportedFileStaging.undecided(
            copies + untouched, documents: [staged[0], staged[1]], importing: [staged[1]])
        XCTAssertEqual(asked, [copies[2]] + untouched)
        XCTAssertFalse(isThere(copies[0]), "its document is in the library")
        XCTAssertTrue(isThere(copies[1]), "the queue hasn't imported it yet, and a rebuild lists its document meanwhile")
    }

    /// Cancel in the import review, or a kind the review can't import.
    func testAFileTheReviewLeavesOutWaitsForAnAnswerAgain() async throws {
        let (copies, staged) = try await added(["cancelled", "kept"])
        XCTAssertEqual(names(ImportedFileStaging.takeBack([staged[0]])), names([copies[0]]))
        XCTAssertTrue(isThere(copies[0]))
        XCTAssertNil(ImportedFileStaging.workspaceFile(madeFrom: copies[0]))
        XCTAssertNotNil(ImportedFileStaging.workspaceFile(madeFrom: copies[1]))
    }

    /// What an Add left behind is found by its viewing copy, so that the file added again isn't "Report-2.pdf".
    func testTheFileAnEarlierAddLeftIsFoundAgain() async throws {
        let (copies, staged) = try await added(["report"])
        let found = try XCTUnwrap(ImportedFileStaging.workspaceFile(madeFrom: copies[0]))
        XCTAssertEqual(found.standardizedFileURL.path, staged[0].standardizedFileURL.path)
        try FileManager.default.removeItem(at: found)
        let again = await ImportedFileStaging.stageOpened(copies)
        defer { again.files.forEach { try? FileManager.default.removeItem(at: $0) } }
        XCTAssertEqual(names(again.files), names(staged))
    }

    /// A cancelled import's file is removed, and the next file of that name gets its place.
    func testAnotherFileOfTheSameNameDoesNotTakeTheViewingCopy() async throws {
        let (copies, staged) = try await added(["replaced"])
        // The old file is kept elsewhere, so its number can't be given to the new one.
        try FileManager.default.moveItem(at: staged[0], to: folder.appendingPathComponent("cancelled.txt"))
        try Data("another file".utf8).write(to: staged[0])
        XCTAssertNil(ImportedFileStaging.workspaceFile(madeFrom: copies[0]))
        ImportedFileStaging.importEnded(of: staged[0], error: nil)
        XCTAssertTrue(isThere(copies[0]), "the other file's import took it")
    }

    /// One that can't be copied, on a full disk say, doesn't keep the others out.
    func testOneThatCannotBeCopiedIsSaid() async throws {
        let copies = await ImportedFileStaging.copyForViewingOffMainActor([try source("good")])
        defer { ImportedFileStaging.discardViewingCopies(copies) }
        let staged = await ImportedFileStaging.stageOpened([folder.appendingPathComponent("none/Missing.pdf")] + copies)
        defer { staged.files.forEach { try? FileManager.default.removeItem(at: $0) } }
        XCTAssertEqual(staged.files.count, 1)
        XCTAssertEqual(staged.failures.count, 1)
    }

    // MARK: - The panel

    /// Don't Add removed every waiting copy at first, with one that came while the panel was closing among them.
    @MainActor
    func testAnAnswerIsOnlyAboutTheFilesOnScreen() {
        let shown = [folder.appendingPathComponent("a/A.pdf"), folder.appendingPathComponent("b/B.pdf")]
        let later = folder.appendingPathComponent("c/C.pdf")
        XCTAssertEqual(OpenedFilesSheet.takeAnswered(from: shown), [], "closed with nothing tapped")
        OpenedFilesSheet.answer(shown)
        XCTAssertEqual(OpenedFilesSheet.takeAnswered(from: shown + [later]), shown)
        XCTAssertEqual(OpenedFilesSheet.takeAnswered(from: shown + [later]), [], "answered twice")
    }

    func testThePanelSaysWhichFilesWereOpenedEarlier() throws {
        let usual = "Tap a file to look at it. Nothing is added until you add it."
        XCTAssertEqual(OpenedFilesSheet.footer(files: 1, openedEarlier: 0), usual)
        XCTAssertEqual(
            OpenedFilesSheet.footer(files: 1, openedEarlier: 1),
            "You opened this file earlier and it wasn't added. " + usual)
        XCTAssertEqual(
            OpenedFilesSheet.footer(files: 2, openedEarlier: 2),
            "You opened these files earlier and they weren't added. " + usual)
        // Files opened just now joined by some an earlier run left.
        XCTAssertEqual(
            OpenedFilesSheet.footer(files: 2, openedEarlier: 1),
            "You opened 1 of these files earlier and it wasn't added. " + usual)
        XCTAssertEqual(
            OpenedFilesSheet.footer(files: 3, openedEarlier: 2),
            "You opened 2 of these files earlier and they weren't added. " + usual)

        let file = try source("detail")
        XCTAssertFalse(OpenedFilesSheet.detail(of: file).contains("opened earlier"))
        XCTAssertEqual(
            OpenedFilesSheet.detail(of: file, openedEarlier: true), OpenedFilesSheet.detail(of: file) + ", opened earlier")
    }

    /// A file of a kind the app can't import came back at every launch with no word why.
    func testThePanelSaysWhichFilesCannotBeImported() throws {
        XCTAssertEqual(
            OpenedFilesSheet.footer(files: 1, openedEarlier: 1, unreadable: 1),
            "You opened this file earlier and it wasn't added. Tap a file to look at it. This kind of file can't be "
                + "imported. Convert it to another kind and open that instead.")
        XCTAssertEqual(
            OpenedFilesSheet.footer(files: 3, openedEarlier: 0, unreadable: 1),
            "Tap a file to look at it. Nothing is added until you add it. 1 of these files can't be imported as it is.")
        let file = try source("detail")
        XCTAssertTrue(OpenedFilesSheet.detail(of: file, unreadable: true).hasSuffix(", can't be imported as it is"))
    }

    @MainActor
    func testFilesWaitingForRoomAreSaidToWait() {
        let one = ContentView.openedFilesMessage(waiting: 1)
        XCTAssertEqual(one.title, "Waiting for Room in Your Plan")
        XCTAssertEqual(
            one.failures,
            ["A file you opened waits in OpenIntelligence, because your plan has room for no more documents. Remove a "
                + "document or upgrade, and OpenIntelligence shows it to you again."])
        let three = ContentView.openedFilesMessage(waiting: 3).failures.joined()
        XCTAssertTrue(three.hasPrefix("3 files you opened wait in OpenIntelligence, "), three)
        XCTAssertTrue(three.hasSuffix("shows them to you again."), three)
    }

    private func source(_ name: String) throws -> URL {
        let file = folder.appendingPathComponent("night591-\(name)-\(UUID().uuidString).txt")
        try Data("text of \(name)".utf8).write(to: file)
        return file
    }
}
