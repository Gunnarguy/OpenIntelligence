//
//  RoundTwoVisualsMapZoomTests.swift
//  OpenIntelligenceTests
//
//  A map drawn again by one of its own controls keeps the zoom a pinch gave it, as it keeps its angle (2026-12-24).
//

import SceneKit
import XCTest
import simd

@testable import OpenIntelligence

@MainActor
final class RoundTwoVisualsMapZoomTests: XCTestCase {
    private func fieldOfView(view: SceneViewAngle?) throws -> CGFloat {
        let points = [SCNVector3(0, 1, 2), SCNVector3(3, 4, 5)]
        let colors: [PlatformColor] = [.blue, .blue]
        let options = Embedding3DSceneView.SceneOptions(
            pointScale: 1, autoRotate: false, showAxes: false, showLines: false, depthCue: true,
            backgroundStyle: .midnight, projectionMethod: .pca, axisLabels: .placeholder)
        let scene = buildScene(points: points, colors: colors, options: options, annotations: [], view: view)
        let camera = try XCTUnwrap(scene.rootNode.childNodes.first { $0.camera != nil }?.camera)
        return camera.fieldOfView
    }

    func testARedrawnMapKeepsItsZoom() throws {
        var place = matrix_identity_float4x4
        place.columns.3 = SIMD4(1, 2, 9, 1)
        let zoomedIn = SceneViewAngle(camera: place, turn: 0, fieldOfView: 22)
        XCTAssertEqual(try fieldOfView(view: zoomedIn), 22, accuracy: 0.001)
    }

    func testANewMapStartsAtTheUsualZoom() throws {
        XCTAssertEqual(try fieldOfView(view: nil), SceneViewAngle.startingFieldOfView, accuracy: 0.001)
    }
}
