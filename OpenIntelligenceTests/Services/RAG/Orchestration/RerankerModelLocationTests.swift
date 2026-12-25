//
//  RerankerModelLocationTests.swift
//  OpenIntelligenceTests
//
//  The reranker loads from one fixed path, so Core ML's compiled form is found again (5.8).
//

import CoreML
import XCTest
import os

@testable import OpenIntelligence

final class RerankerModelLocationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rml-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel(_ name: String, weights: String, program: String = "program v1") throws -> URL {
        let model = root.appendingPathComponent("bundle/\(name).mlmodelc", isDirectory: true)
        try? FileManager.default.removeItem(at: model)
        try FileManager.default.createDirectory(
            at: model.appendingPathComponent("weights"), withIntermediateDirectories: true)
        try Data(program.utf8).write(to: model.appendingPathComponent("model.mil"))
        try Data(weights.utf8).write(to: model.appendingPathComponent("weights/weight.bin"))
        return model
    }

    func testSameModelGivesTheSamePathEveryTime() throws {
        let model = try makeModel("ReRankerModel", weights: "w1")
        let support = root.appendingPathComponent("support")
        let first = try XCTUnwrap(RerankerModelLocation.stableCopy(of: model, under: support))
        let second = try XCTUnwrap(RerankerModelLocation.stableCopy(of: model, under: support))
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first.deletingLastPathComponent(), model.deletingLastPathComponent())
        XCTAssertEqual(try Data(contentsOf: first.appendingPathComponent("weights/weight.bin")), Data("w1".utf8))
    }

    func testTheCopyIsNotMadeAgain() throws {
        let model = try makeModel("ReRankerModel", weights: "w1")
        let support = root.appendingPathComponent("support")
        let first = try XCTUnwrap(RerankerModelLocation.stableCopy(of: model, under: support))
        let stamp = try FileManager.default.attributesOfItem(atPath: first.path)[.creationDate] as? Date
        _ = try XCTUnwrap(RerankerModelLocation.stableCopy(of: model, under: support))
        let again = try FileManager.default.attributesOfItem(atPath: first.path)[.creationDate] as? Date
        XCTAssertEqual(stamp, again)
    }

    func testANewModelGetsANewPathAndTheOldCopyGoes() throws {
        let support = root.appendingPathComponent("support")
        let old = try XCTUnwrap(
            RerankerModelLocation.stableCopy(of: try makeModel("ReRankerModel", weights: "w1"), under: support))
        let new = try XCTUnwrap(
            RerankerModelLocation.stableCopy(
                of: try makeModel("ReRankerModel", weights: "w1", program: "program v2"), under: support))
        XCTAssertNotEqual(old, new)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
    }

    func testAWeightsSizeChangeIsANewModel() throws {
        let a = try XCTUnwrap(RerankerModelLocation.fingerprint(of: try makeModel("M", weights: "w1")))
        let b = try XCTUnwrap(RerankerModelLocation.fingerprint(of: try makeModel("M", weights: "w12")))
        XCTAssertNotEqual(a, b)
    }

    func testACopyCutShortIsMadeAgain() throws {
        let model = try makeModel("ReRankerModel", weights: "w1")
        let support = root.appendingPathComponent("support")
        let copy = try XCTUnwrap(RerankerModelLocation.stableCopy(of: model, under: support))
        try FileManager.default.removeItem(at: copy.appendingPathComponent("weights/weight.bin"))
        try FileManager.default.removeItem(atPath: copy.path + ".complete")
        let again = try XCTUnwrap(RerankerModelLocation.stableCopy(of: model, under: support))
        XCTAssertEqual(again, copy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: again.appendingPathComponent("weights/weight.bin").path))
    }

    /// Through 5.9 a second load removed the copy the first had just returned, or the files it was still copying.
    func testLoadsAtTheSameTimeEachGetAWholeCopy() throws {
        let model = try makeModel("ReRankerModel", weights: "w1")
        let root = try XCTUnwrap(root)
        let broken = OSAllocatedUnfairLock(initialState: 0)
        for round in 0..<40 {
            let support = root.appendingPathComponent("support-\(round)")
            DispatchQueue.concurrentPerform(iterations: 8) { _ in
                let copy = RerankerModelLocation.stableCopy(of: model, under: support)
                let weights = copy.flatMap { try? Data(contentsOf: $0.appendingPathComponent("weights/weight.bin")) }
                if weights != Data("w1".utf8) { broken.withLock { $0 += 1 } }
            }
            let left = try FileManager.default.contentsOfDirectory(atPath: support.appendingPathComponent("Models").path)
            XCTAssertEqual(left.count, 2, "\(left)")
        }
        XCTAssertEqual(broken.withLock { $0 }, 0)
    }

    /// The embedder and the reranker load at the same time. Through 5.9 the one that finished first removed the other's.
    func testAnotherModelsUnfinishedCopyStays() throws {
        let support = root.appendingPathComponent("support")
        let models = support.appendingPathComponent("Models")
        let another = ".staging-EmbeddingModel-\(UUID().uuidString)"
        let unfinished = [another, ".staging-ReRankerModel-\(UUID().uuidString)", ".staging-\(UUID().uuidString)"]
        for name in unfinished {
            try FileManager.default.createDirectory(
                at: models.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        XCTAssertNotNil(
            RerankerModelLocation.stableCopy(of: try makeModel("ReRankerModel", weights: "w1"), under: support))
        let left = try FileManager.default.contentsOfDirectory(atPath: models.path).filter { $0.hasPrefix(".staging-") }
        XCTAssertEqual(left, [another], "its own, and one of 5.9's with no model in its name, are removed")
    }

    private func shippedPackage() throws -> URL {
        var checkout = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { checkout.deleteLastPathComponent() }
        let package = checkout.appendingPathComponent("OpenIntelligence/Resources/MLModels/EmbeddingModel.mlpackage")
        guard FileManager.default.fileExists(atPath: package.path) else {
            throw XCTSkip("The checkout isn't on this machine.")
        }
        return package
    }

    /// As on a full disk.
    private nonisolated final class RefusesMoves: FileManager, @unchecked Sendable {
        let refused = OSAllocatedUnfairLock<URL?>(initialState: nil)
        override func moveItem(at source: URL, to destination: URL) throws {
            refused.withLock { $0 = source }
            throw CocoaError(.fileWriteOutOfSpace)
        }
    }

    func testACompiledModelThatCannotBeKeptIsNotLeftInTheTemporaryFolder() throws {
        let files = RefusesMoves()
        let support = root.appendingPathComponent("support")
        let package = try shippedPackage()
        XCTAssertNil(RerankerModelLocation.stableCopy(of: package, under: support, fileManager: files))
        let compiled = try XCTUnwrap(files.refused.withLock { $0 }, "nothing was compiled")
        XCTAssertEqual(compiled.pathExtension, "mlmodelc")
        XCTAssertFalse(FileManager.default.fileExists(atPath: compiled.path), compiled.path)
    }

    /// The Swift package ships its models uncompiled, a form Core ML refuses. Through 5.9 they were passed on as they were.
    func testAnUncompiledModelIsCompiledOnceAndLoads() throws {
        let package = try shippedPackage()
        let support = root.appendingPathComponent("support")
        let compiled = try XCTUnwrap(RerankerModelLocation.stableCopy(of: package, under: support))
        XCTAssertEqual(compiled.pathExtension, "mlmodelc")
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        XCTAssertNoThrow(try MLModel(contentsOf: compiled, configuration: configuration))

        let made = try FileManager.default.attributesOfItem(atPath: compiled.path)[.creationDate] as? Date
        XCTAssertEqual(RerankerModelLocation.stableCopy(of: package, under: support), compiled)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: compiled.path)[.creationDate] as? Date, made)
    }

    func testAPackageThatIsNotThereIsPassedOn() {
        let package = root.appendingPathComponent("ReRankerModel.mlpackage")
        let result = RerankerModelLocation.loadURL(for: package)
        XCTAssertEqual(result.url, package)
        XCTAssertFalse(result.fixedPath)
    }
}
