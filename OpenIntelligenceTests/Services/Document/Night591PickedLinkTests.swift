//
//  Night591PickedLinkTests.swift
//  OpenIntelligenceTests
//
//  A picked symbolic link is added as the file it leads to (5.9.1). Through 5.9 the app stored the link itself, so the
//  document was lost with the original, and dating the new copy dated the original (found 2026-12-25).
//  A Finder alias too, which 5.9 stored as the small alias file.
//  Not covered: a Mac, where the suite runs in the person's own container, and what its sandbox lets a link reach.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class Night591PickedLinkTests: XCTestCase {
    private var folder: URL!
    private let text = Data("Quillberry note: the meter is read on the first of each month.".utf8)
    private let longAgo = Date(timeIntervalSince1970: 1_600_000_000)

    override func setUp() async throws {
        #if os(macOS)
            throw XCTSkip("on a Mac the suite runs in the person's own container")
        #else
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("Links-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #endif
    }

    override func tearDown() async throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func original() throws -> URL {
        let file = folder.appendingPathComponent("original-\(UUID().uuidString.prefix(8)).txt")
        try text.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: file.path)
        return file
    }

    private func link(to target: URL) throws -> URL {
        let link = folder.appendingPathComponent("link-\(UUID().uuidString.prefix(8)).txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        return link
    }

    /// What is at a place itself: a link isn't followed.
    private func kind(of file: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.type] as? FileAttributeType
    }

    private func modified(_ file: URL) throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
    }

    func testALinkIsStoredAsTheFileItLeadsTo() throws {
        let ways: [(name: String, copy: (URL) throws -> URL)] = [
            ("the picker, a drop and the open panel", { try XCTUnwrap(ImportedFileStaging.copyIntoWorkspace([$0]).files.first) }),
            ("an action", { try IntentSupport.copyIntoImports($0) }),
        ]
        for way in ways {
            let file = try original()
            // A link to a link too.
            for picked in [try link(to: file), try link(to: link(to: file))] {
                let stored = try way.copy(picked)
                defer { try? FileManager.default.removeItem(at: stored) }

                XCTAssertEqual(kind(of: stored), .typeRegular, way.name)
                XCTAssertEqual(stored.lastPathComponent, picked.lastPathComponent, "\(way.name): the picked name")
                XCTAssertEqual(try Data(contentsOf: stored), text, way.name)
                XCTAssertEqual(try modified(file), longAgo, "\(way.name) dated the person's own file")
            }
        }
    }

    func testALinkThatLeadsNowhereOrToAFolderIsRefusedWithTheReason() throws {
        let dead = try link(to: folder.appendingPathComponent("gone.txt"))
        let toAFolder = try link(to: folder)
        for (picked, reason) in [
            (dead, "This is a link to a file that can't be opened from here. Add the original file instead."),
            (toAFolder, "This is a link to a folder. Add the folder itself instead."),
        ] {
            let staged = ImportedFileStaging.copyIntoWorkspace([picked])
            XCTAssertEqual(staged.files, [])
            XCTAssertEqual(staged.failures, ["\(picked.lastPathComponent): \(reason)"])
            XCTAssertThrowsError(try IntentSupport.copyIntoImports(picked)) {
                XCTAssertEqual($0.localizedDescription, reason)
            }
            let place = AppSupportPaths.importedDocumentsDirectoryURL().appendingPathComponent(picked.lastPathComponent)
            XCTAssertNil(kind(of: place), "it was stored all the same")
        }
    }

    /// A Finder alias, which can be told from a file by nothing in its name.
    private func alias(to target: URL, named name: String) throws -> URL {
        let alias = folder.appendingPathComponent(name)
        let data = try target.bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(data, to: alias)
        guard try alias.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == true else {
            throw XCTSkip("this system doesn't make alias files")
        }
        return alias
    }

    func testAnAliasIsStoredAsTheFileItLeadsTo() throws {
        let file = try original()
        for (name, storedName) in [
            ("alias-\(UUID().uuidString.prefix(8)).txt", nil), ("\(file.lastPathComponent) alias", file.lastPathComponent),
        ] {
            let staged = ImportedFileStaging.copyIntoWorkspace([try alias(to: file, named: name)])
            let stored = try XCTUnwrap(staged.files.first, "\(staged.failures)")
            defer { try? FileManager.default.removeItem(at: stored) }
            XCTAssertEqual(stored.lastPathComponent, storedName ?? name)
            XCTAssertEqual(try Data(contentsOf: stored), text)
            XCTAssertEqual(try modified(file), longAgo, "the person's own file was dated")
        }
    }

    /// Pages can save a document as a folder. "Add the folder itself instead" was no help, since that is refused too.
    func testAnAliasThatCantBeFollowedIsRefusedWithTheReason() throws {
        let gone = try original()
        let toGone = try alias(to: gone, named: "gone alias")
        try FileManager.default.removeItem(at: gone)
        let package = folder.appendingPathComponent("Letter.pages", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        guard try package.resourceValues(forKeys: [.isPackageKey]).isPackage == true else {
            throw XCTSkip("this system doesn't take a .pages folder for a document")
        }
        for (picked, reason) in [
            (toGone, "This is an alias of a file that can't be opened from here. Add the original file instead."),
            (try alias(to: folder, named: "folder alias"), "This is an alias of a folder. Add the folder itself instead."),
            (
                try alias(to: package, named: "Letter.pages alias"),
                "This is an alias of a kind of file that can't be imported. Export it as a PDF and add that instead."
            ),
            (
                try link(to: package),
                "This is a link to a kind of file that can't be imported. Export it as a PDF and add that instead."
            ),
        ] {
            let staged = ImportedFileStaging.copyIntoWorkspace([picked])
            XCTAssertEqual(staged.files, [])
            XCTAssertEqual(staged.failures, ["\(picked.lastPathComponent): \(reason)"])
        }
    }

    /// Chat only logged it. The composer shows these lines in Chat's notice.
    func testAFilePickedInChatIsCopiedOrSaysWhyNot() throws {
        let attachments = folder.appendingPathComponent("ChatAttachments", isDirectory: true)
        let dead = try link(to: folder.appendingPathComponent("gone.txt"))
        let good = try link(to: original())

        let picked = ChatAttachmentFiles.copy([dead, good], in: attachments)

        XCTAssertEqual(picked.files.map(\.lastPathComponent), [good.lastPathComponent])
        XCTAssertEqual(try picked.files.map { try Data(contentsOf: $0) }, [text])
        XCTAssertEqual(picked.files.map(kind(of:)), [.typeRegular])
        XCTAssertEqual(
            picked.shortfall(folderLimit: 500),
            ["\(dead.lastPathComponent): This is a link to a file that can't be opened from here. Add the original file instead."])
    }

    /// The import itself copies a file nothing copied before it.
    func testAnImportedLinkIsStoredAsTheFileItLeadsTo() async throws {
        let engine = try await night591RebuildEngine()
        let library = try engine.containerService.createContainer(name: "Links \(UUID().uuidString.prefix(8))").id
        addTeardownBlock { @MainActor in
            for document in engine.documents where document.containerId == library {
                try? await engine.removeDocument(document)
            }
            engine.containerService.deleteContainer(id: library)
        }
        let file = try original()

        let result = await engine.ingestDocuments([try link(to: file)], containerId: library)

        XCTAssertEqual(result.successCount, 1)
        let document = try XCTUnwrap(engine.documentsForContainer(library).first)
        XCTAssertEqual(kind(of: document.fileURL), .typeRegular)
        XCTAssertEqual(try modified(file), longAgo, "the import dated the person's own file")
    }
}
