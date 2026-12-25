//
//  PipelineRecoveryTests.swift
//  OpenIntelligenceTests
//
//  The pipeline goes back to its normal settings once memory is free again (2026-12-24). Through 5.9 one memory warning
//  kept every later question on the reduced ones until the heat or the battery level changed.
//

import XCTest

@testable import OpenIntelligence

@MainActor
final class PipelineRecoveryTests: XCTestCase {
    func testTheNextQuestionAfterAMemoryWarningLooksAgain() {
        let optimizer = AdaptivePipelineOptimizer.shared
        optimizer.handleMemoryWarning()
        XCTAssertNotEqual(optimizer.currentOptimizationLevel, .full)
        XCTAssertEqual(optimizer.currentState.memoryPressure, .critical)
        let warnedAt = optimizer.currentState.timestamp

        _ = optimizer.configForQuery()
        // What it finds is the machine's memory now, which the test can't choose, so the check is that it looked.
        XCTAssertGreaterThan(optimizer.currentState.timestamp, warnedAt)
        XCTAssertEqual(optimizer.currentOptimizationLevel, optimizer.currentState.recommendedOptimizationLevel)
    }
}
