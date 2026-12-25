//
//  AtlasSceneControlsTests.swift
//  OpenIntelligenceTests
//
//  The Atlas's controls change what they say and nothing else (2026-12-24): the point size slider's lower steps make
//  the points smaller, and a control that redraws the same map keeps the angle it was turned to.
//

import SceneKit
import XCTest
import simd

@testable import OpenIntelligence

@MainActor
final class AtlasSceneControlsTests: XCTestCase {
    private func options(slider: Double, count: Int) -> Embedding3DSceneView.SceneOptions {
        Embedding3DSceneView.SceneOptions(
            pointScale: CGFloat(slider * AtlasSceneLabels.pointScale(for: count)), autoRotate: false, showAxes: false,
            showLines: false, depthCue: false, backgroundStyle: .midnight, projectionMethod: .pca,
            axisLabels: .placeholder, smallestPointRadius: AtlasSceneLabels.smallestPointRadius(for: slider))
    }

    private func scene(slider: Double, count: Int, view: SceneViewAngle? = nil) -> SCNScene {
        let points: [SCNVector3] = (0..<count).map { index in
            SCNVector3(Double(index % 7), Double(index % 5), Double(index % 3))
        }
        let colors: [PlatformColor] = Array(repeating: PlatformColor.blue, count: count)
        return buildScene(
            points: points, colors: colors, options: options(slider: slider, count: count), annotations: [], view: view)
    }

    private func pointRadius(slider: Double, count: Int) throws -> CGFloat {
        let node = scene(slider: slider, count: count).rootNode.childNode(withName: "point_0", recursively: true)
        return try XCTUnwrap(node?.geometry as? SCNSphere).radius
    }

    func testEveryStepBelowOneTimesMakesThePointsSmaller() throws {
        // From the slider's lowest step to 1.0x, where the points are the size they are drawn at first.
        for count in [50, 400, 2_500] {
            let steps = try [0.5, 0.6, 0.8, 1.0].map { try pointRadius(slider: $0, count: count) }
            for (smaller, larger) in zip(steps, steps.dropFirst()) {
                XCTAssertLessThan(smaller, larger, "\(count) points: \(steps)")
            }
        }
    }

    func testAtOneTimesAndAboveThePointsAreDrawnAsBefore() {
        XCTAssertEqual(AtlasSceneLabels.smallestPointRadius(for: 1), 0.02, accuracy: 0.000_001)
        XCTAssertEqual(AtlasSceneLabels.smallestPointRadius(for: 3), 0.02, accuracy: 0.000_001)
    }

    func testARedrawnMapKeepsItsAngle() throws {
        var camera = matrix_identity_float4x4
        camera.columns.3 = SIMD4(1, 2, 9, 1)
        let kept = scene(slider: 1, count: 20, view: SceneViewAngle(camera: camera, turn: 0.7))
        let cameraNode = try XCTUnwrap(kept.rootNode.childNodes.first { $0.camera != nil })
        XCTAssertEqual(cameraNode.simdPosition.x, 1, accuracy: 0.001)
        XCTAssertEqual(cameraNode.simdPosition.z, 9, accuracy: 0.001)
        let content = try XCTUnwrap(kept.rootNode.childNode(withName: "contentRoot", recursively: false))
        XCTAssertEqual(content.simdOrientation.angle, 0.7, accuracy: 0.001)

        // A new map starts from its own camera, unturned.
        let fresh = scene(slider: 1, count: 20)
        let freshCamera = try XCTUnwrap(fresh.rootNode.childNodes.first { $0.camera != nil })
        XCTAssertNotEqual(freshCamera.simdPosition.x, 1, accuracy: 0.001)
        let freshContent = try XCTUnwrap(fresh.rootNode.childNode(withName: "contentRoot", recursively: false))
        XCTAssertEqual(freshContent.simdOrientation.angle, 0, accuracy: 0.001)
    }

    func testOnlyANewMapOrAReloadStartsFromTheCameraAgain() {
        let token = UUID()
        let points = [SCNVector3(0, 1, 2), SCNVector3(3, 4, 5)]
        func key(_ reload: UUID, _ points: [SCNVector3], slider: Double) -> SceneBuildKey {
            SceneBuildKey(
                reloadToken: reload, points: points, colorCount: points.count, annotationCount: 0,
                options: options(slider: slider, count: points.count))
        }
        let shown = key(token, points, slider: 1)
        XCTAssertTrue(key(token, points, slider: 0.5).drawsSameMap(as: shown))
        XCTAssertNotEqual(key(token, points, slider: 0.5), shown, "it is still drawn again")
        XCTAssertFalse(key(UUID(), points, slider: 1).drawsSameMap(as: shown))
        XCTAssertFalse(key(token, Array(points.reversed()), slider: 1).drawsSameMap(as: shown))
    }
}
