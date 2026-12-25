//
//  AtlasProjectionTests.swift
//  OpenIntelligenceTests
//
//  The Atlas's three ways of placing passages keep passages of one meaning together (2026-12-24). Through 5.9 UMAP
//  spread a library's groups through each other: it placed passages worse than PCA, the plain one.
//

import XCTest

@testable import OpenIntelligence

final class AtlasProjectionTests: XCTestCase {
    private let groups = 12
    private let perGroup = 8

    /// Twelve meanings of eight passages each: a direction for each meaning, and a little noise for each passage.
    /// Passage `i` belongs to meaning `i % groups`.
    private func passages(seed: UInt64) -> [[Float]] {
        var random = VizLCG(seed: seed)
        let dimension = 32
        let centers: [[Float]] = (0..<groups).map { _ in
            let raw = (0..<dimension).map { _ in Float.vizNormal(&random) }
            let length = raw.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
            return raw.map { $0 / length }
        }
        var made: [[Float]] = []
        for _ in 0..<perGroup {
            for center in centers {
                made.append(center.map { $0 + 0.12 * Float.vizNormal(&random) })
            }
        }
        return made
    }

    /// Of each passage's five nearest on the map, the share that has its meaning.
    private func shareOfOwnMeaning(_ places: [SIMD3<Float>]) -> Double {
        var own = 0
        for i in places.indices {
            func distance(_ j: Int) -> Float {
                let apart = places[i] - places[j]
                return (apart * apart).sum()
            }
            let others = places.indices.filter { $0 != i }
            let nearest = others.sorted { distance($0) < distance($1) }.prefix(5)
            own += nearest.filter { $0 % groups == i % groups }.count
        }
        return Double(own) / Double(places.count * 5)
    }

    func testTSNEAndUMAPKeepAMeaningTogetherBetterThanPCA() {
        for seed: UInt64 in 1...3 {
            let vectors = passages(seed: seed)
            let service = ProjectionService.shared
            let plain = shareOfOwnMeaning(service.project3D(embeddings: vectors, method: .pca, seed: 7))
            for method in [ProjectionMethodKind.tsne, .umap] {
                let places = service.project3D(embeddings: vectors, method: method, seed: 7)
                XCTAssertEqual(places.count, vectors.count)
                XCTAssertTrue(places.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
                let share = shareOfOwnMeaning(places)
                XCTAssertGreaterThan(share, 0.9, "\(method) seed \(seed)")
                XCTAssertGreaterThan(share, plain + 0.1, "\(method) seed \(seed), PCA \(plain)")
            }
        }
    }

    func testTheSameLibraryIsPlacedTheSameWayEachTime() {
        let vectors = passages(seed: 1)
        for method in [ProjectionMethodKind.pca, .tsne, .umap] {
            let first = ProjectionService.shared.project3D(embeddings: vectors, method: method, seed: 7)
            XCTAssertEqual(first, ProjectionService.shared.project3D(embeddings: vectors, method: method, seed: 7), "\(method)")
        }
    }

    /// Two or three passages are too few for neighbours, and still get a place each.
    func testAFewPassagesAreStillPlaced() {
        let vectors = Array(passages(seed: 1).prefix(3))
        for method in [ProjectionMethodKind.pca, .tsne, .umap] {
            for count in 1...3 {
                let places = ProjectionService.shared.project3D(
                    embeddings: Array(vectors.prefix(count)), method: method, seed: 7)
                XCTAssertEqual(places.count, count, "\(method)")
                XCTAssertTrue(places.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, "\(method)")
            }
        }
    }
}
