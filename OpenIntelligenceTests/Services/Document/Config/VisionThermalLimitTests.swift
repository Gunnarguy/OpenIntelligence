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

/// Pins `DeviceCapabilityService.smallMemoryVisionCeiling` (5.9): two text recognitions at once on an iPhone or iPad
/// under 10 GB, after two crashes inside Apple's text recognition on an 8 GB iPad Air (M1) reading a scanned PDF.
final class VisionSmallMemoryCeilingTests: XCTestCase {

    func testAnEightGigabyteDeviceReadsTwoAtOnce() {
        XCTAssertEqual(DeviceCapabilityService.smallMemoryVisionCeiling(memoryGB: 7.5), 2)
        XCTAssertEqual(DeviceCapabilityService.smallMemoryVisionCeiling(memoryGB: 8), 2)
    }

    func testTwelveGigabytesAndUpKeepTheChipsCeiling() {
        XCTAssertNil(DeviceCapabilityService.smallMemoryVisionCeiling(memoryGB: 11.2))
        XCTAssertNil(DeviceCapabilityService.smallMemoryVisionCeiling(memoryGB: 16))
    }
}
