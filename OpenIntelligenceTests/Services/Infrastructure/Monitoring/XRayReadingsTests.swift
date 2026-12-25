//
//  XRayReadingsTests.swift
//  OpenIntelligenceTests
//
//  The X-Ray's figures (2026-12-24). Its CPU use counts threads that are still working: through 5.9 it counted only the
//  threads that had ended. On iPhone it prints no percentage for the Neural Engine or GPU, which no app can read.
//

import Foundation
import XCTest

@testable import OpenIntelligence

@MainActor
final class XRayReadingsTests: XCTestCase {
    func testAThreadThatIsStillWorkingCounts() {
        var baseline: MachCPUMonitor.ProcessCPUBaseline?
        XCTAssertEqual(MachCPUMonitor.getProcessCPUUsage(since: &baseline), 0, "the first reading has nothing to compare with")

        // Work on this thread, which does not end, until it has used 0.1 s of CPU, however busy the machine is.
        let before = MachCPUMonitor.processCPUTimeMicroseconds()
        let deadline = Date().addingTimeInterval(20)
        var sum = 0.0
        while MachCPUMonitor.processCPUTimeMicroseconds() < before + 100_000, Date() < deadline {
            for i in 0..<10_000 { sum += Double(i).squareRoot() }
        }
        XCTAssertGreaterThan(sum, 0)
        XCTAssertGreaterThanOrEqual(MachCPUMonitor.processCPUTimeMicroseconds(), before + 100_000)

        let used = MachCPUMonitor.getProcessCPUUsage(since: &baseline)
        XCTAssertGreaterThan(used, 0)
        XCTAssertLessThanOrEqual(used, 100)
    }

    func testOnlyTheCPUIsPrintedAsAPercentage() {
        func reading(_ name: String, _ percentage: Double) -> String {
            HardwareTelemetryState.ComponentActivity(
                name: name, color: "orange", isActive: percentage > 1, percentage: percentage, opsCount: 0
            ).compactReading
        }
        XCTAssertEqual(reading("CPU", 42.7), "42%")
        XCTAssertEqual(reading("CPU", .infinity), "100%")
        XCTAssertEqual(reading("ANE", 85), "busy")
        XCTAssertEqual(reading("GPU", 40), "busy")
        XCTAssertEqual(reading("GPU", 0), "idle")
        XCTAssertEqual(reading("ANE", .nan), "idle")
    }
}
