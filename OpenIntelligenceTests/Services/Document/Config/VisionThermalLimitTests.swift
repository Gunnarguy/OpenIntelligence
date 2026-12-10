//
//  VisionThermalLimitTests.swift
//  OpenIntelligenceTests
//
//  Pins `DeviceCapabilityService.thermallyLimitedVisionConcurrency`.
//  It lowers the Vision concurrency ceiling on a Mac that heats up, since the chip alone cannot say whether
//  the Mac has a fan (5.7).
//

import Foundation
import XCTest

@testable import OpenIntelligenceEngine

final class VisionThermalLimitTests: XCTestCase {

    func testNominalThermalStateKeepsTheCeiling() {
        XCTAssertEqual(DeviceCapabilityService.thermallyLimitedVisionConcurrency(ceiling: 8, thermalState: .nominal), 8)
    }

    func testFairHalvesAndSeriousAndCriticalLower() {
        XCTAssertEqual(DeviceCapabilityService.thermallyLimitedVisionConcurrency(ceiling: 8, thermalState: .fair), 4)
        XCTAssertEqual(DeviceCapabilityService.thermallyLimitedVisionConcurrency(ceiling: 8, thermalState: .serious), 2)
        XCTAssertEqual(
            DeviceCapabilityService.thermallyLimitedVisionConcurrency(ceiling: 8, thermalState: .critical), 1)
    }

    func testNeverRaisesALowCeiling() {
        XCTAssertEqual(DeviceCapabilityService.thermallyLimitedVisionConcurrency(ceiling: 1, thermalState: .fair), 1)
        XCTAssertEqual(DeviceCapabilityService.thermallyLimitedVisionConcurrency(ceiling: 2, thermalState: .serious), 2)
        XCTAssertEqual(DeviceCapabilityService.thermallyLimitedVisionConcurrency(ceiling: 4, thermalState: .fair), 2)
    }
}

/// Pins `VisionMemoryGate.mayStart` (5.9): a recognition beside others waits while the app is short of memory, one with
/// none beside it always starts, and where no limit can be read (the Simulator, the Mac) nothing waits.
final class VisionMemoryGateTests: XCTestCase {
    private let mb: UInt64 = 1024 * 1024

    func testAJobAloneAlwaysStarts() {
        XCTAssertTrue(VisionMemoryGate.mayStart(active: 0, available: 10 * mb))
    }

    func testAJobBesideOthersWaitsWhileMemoryIsShort() {
        XCTAssertFalse(VisionMemoryGate.mayStart(active: 1, available: 500 * mb))
        XCTAssertFalse(VisionMemoryGate.mayStart(active: 3, available: VisionMemoryGate.headroomBytes - 1))
    }

    func testAJobBesideOthersStartsWithHeadroom() {
        XCTAssertTrue(VisionMemoryGate.mayStart(active: 3, available: VisionMemoryGate.headroomBytes))
        XCTAssertTrue(VisionMemoryGate.mayStart(active: 3, available: 4096 * mb))
    }

    func testNoReadableLimitNeverWaits() {
        XCTAssertTrue(VisionMemoryGate.mayStart(active: 7, available: nil))
    }
}
