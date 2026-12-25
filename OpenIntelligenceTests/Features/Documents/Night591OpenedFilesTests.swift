//
//  Night591OpenedFilesTests.swift
//  OpenIntelligenceTests
//
//  A file opened from another app and left without choosing is offered again at the next launch (5.9.1). Through 5.9
//  its copy stayed in the app's storage with nothing listing it. Most of these read a folder of the test's own; the ones
//  that copy use the app's folders and remove what they made. Not covered: the panel at launch, which takes a file handed
//  over by another app and a second launch, and the import review between Add and the queue.
//

import XCTest

@testable import OpenIntelligence

final class Night591OpenedFilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Night591OpenedFilesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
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

    /// The app can close during the import review, or the plan can fill up, and the viewing copy can be the only one.
    @MainActor
    func testAViewingCopyStaysUntilItsOwnFileIsQueued() async throws {
        let copies = await ImportedFileStaging.copyForViewingOffMainActor([try source("first"), try source("second")])
        guard copies.count == 2 else { return XCTFail("the files weren't copied") }
        let missing = folder.appendingPathComponent("none/Missing.pdf")
        let staged = await ImportedFileStaging.stageOpened([copies[0], missing, copies[1]])
        defer {
            ImportedFileStaging.discardViewingCopies(copies)
            staged.files.forEach { try? FileManager.default.removeItem(at: $0) }
        }
        XCTAssertEqual(staged.files.count, 2, "one that can't be copied kept the others out")
        XCTAssertEqual(staged.failures.count, 1)
        for copy in copies { XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "gone before it was queued") }

        let first = try XCTUnwrap(staged.files.first)
        XCTAssertEqual(ImportedFileStaging.viewingCopies(behind: [first]), [copies[0]])
        XCTAssertEqual(ImportedFileStaging.viewingCopies(behind: [first]), [], "given twice")
        XCTAssertEqual(ImportedFileStaging.viewingCopies(behind: [try source("another")]), [])
    }

    /// A cancelled review removes the staged file, and the next file of that name gets its place.
    @MainActor
    func testAnotherFileOfTheSameNameDoesNotTakeTheViewingCopy() async throws {
        let copies = await ImportedFileStaging.copyForViewingOffMainActor([try source("replaced")])
        defer { ImportedFileStaging.discardViewingCopies(copies) }
        let staged = await ImportedFileStaging.stageOpened(copies)
        let file = try XCTUnwrap(staged.files.first)
        defer { try? FileManager.default.removeItem(at: file) }
        // The old file is kept elsewhere, so its number can't be given to the new one.
        try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("cancelled.txt"))
        try Data("another file".utf8).write(to: file)
        XCTAssertEqual(ImportedFileStaging.viewingCopies(behind: [file]), [])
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
