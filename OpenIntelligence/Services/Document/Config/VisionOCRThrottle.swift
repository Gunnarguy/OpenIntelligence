//
//  VisionOCRThrottle.swift
//  OpenIntelligence
//
//  Created by Gunnar Hostetler on 1/25/26.
//
//  GPU-Synchronized Vision OCR Throttle
//
//  VNRecognizeTextRequestRevision3 uses Metal/ANE for GPU-accelerated text recognition.
//  When multiple requests run in parallel, they can cause race conditions in Metal's
//  command buffer synchronization, leading to crashes like:
//      MTLDebugBlitCommandEncoder synchronizeResource:
//
//  SOLUTION: Actor-based async semaphore that leverages Swift Concurrency's
//  priority propagation to avoid priority inversion warnings.
//
//  Usage (synchronous - for legacy VN* APIs):
//      VisionOCRThrottle.performSync {
//          try handler.perform([textRequest])
//      }
//
//  Usage (async - for iOS 18+ Vision struct APIs):
//      try await VisionOCRThrottle.performAsync {
//          try await request.perform(on: image)
//      }
//

import Foundation
import Metal
import os

// MARK: - Metal GPU Synchronization

/// Check if we're running on Apple Silicon (unified memory architecture)
/// On Apple Silicon, Metal uses MTLResourceStorageModeShared by default.
/// Calling synchronizeResource on shared storage is INVALID and crashes.
nonisolated private let isAppleSilicon: Bool = {
    #if arch(arm64)
    return true
    #else
    return false
    #endif
}()

/// Check if running on Mac (native or iOS app on Mac). A native macOS build reports `uname().machine` as "arm64", not
/// a name containing "Mac", so until 2026-11-17 this was false on every Mac: the thermal ceiling for a fanless
/// MacBook Air never applied and Vision calls ran the iOS GPU drain.
nonisolated private let isRunningOnMac: Bool = {
    #if os(macOS)
    return true
    #else
    var systemInfo = utsname()
    uname(&systemInfo)
    let machine = withUnsafePointer(to: &systemInfo.machine) {
        $0.withMemoryRebound(to: CChar.self, capacity: 1) {
            String(cString: $0)
        }
    }
    return machine.contains("Mac") || ProcessInfo.processInfo.isiOSAppOnMac
    #endif
}()

/// Shared Metal device for GPU synchronization
/// We use this to force GPU command buffer completion between Vision calls
/// Only used on iOS devices - disabled on Apple Silicon Macs due to shared memory architecture
nonisolated private let metalDevice: MTLDevice? = {
    // On Apple Silicon Macs, we skip GPU sync entirely
    // Shared storage mode doesn't need synchronization
    if isAppleSilicon && isRunningOnMac {
        return nil
    }
    return MTLCreateSystemDefaultDevice()
}()
nonisolated private let metalQueue: MTLCommandQueue? = metalDevice?.makeCommandQueue()

/// Force GPU to complete all pending work
/// This drains the Metal command queue, ensuring Vision's async GPU work is complete
/// Must be nonisolated to be callable from any context
///
/// IMPORTANT: This is a NO-OP on Apple Silicon Macs!
/// Apple Silicon uses unified memory with MTLResourceStorageModeShared.
/// Calling synchronizeResource on shared storage causes assertion failures:
///   "synchronizeResource: only applies when resourceOptions & MTLResourceStorageModeMask == MTLResourceStorageModeManaged"
/// iOS devices use different storage modes and need this synchronization.
nonisolated private func synchronizeGPU() {
    // Skip entirely on Apple Silicon Macs - shared memory doesn't need sync
    if isAppleSilicon && isRunningOnMac {
        return
    }

    guard let queue = metalQueue else { return }

    // Create a dummy command buffer and wait for it to complete
    // This ensures all prior GPU work (including Vision's) has finished
    // Only valid on iOS or Intel Macs with managed storage mode
    if let buffer = queue.makeCommandBuffer() {
        buffer.commit()
        buffer.waitUntilCompleted()
    }
}

// MARK: - Throttle Configuration

/// Device-tier-aware maximum concurrent Vision operations
/// Higher-tier devices (A18 Pro, M-series) can sustain more parallel Vision ops
/// Lower-tier devices are limited to 2 to prevent Metal command buffer overflow
/// Read at every use (5.8). As a constant it kept whatever the first Vision call of the launch saw: an import that
/// began in the background held text recognition to one page at a time until the app was restarted, and one that
/// began in front never dropped to one in the background.
nonisolated private var maxConcurrentVisionOps: Int {
    DeviceCapabilityService.shared.visionOperationConcurrency
}

/// Cooldown time between Vision operations (seconds)
/// Brief delay to let GPU command buffers settle
/// High-tier devices use shorter cooldown
nonisolated private var gpuCooldownSeconds: TimeInterval {
    DeviceCapabilityService.shared.visionOperationCooldownSeconds
}

// MARK: - Actor-Based Async Semaphore (Apple-approved approach)

/// Actor-based async semaphore that uses Swift Concurrency's cooperative threading.
/// This avoids priority inversion because Swift's runtime handles priority propagation
/// automatically for actor-isolated async code.
///
/// Unlike DispatchSemaphore, this doesn't block threads - it suspends tasks cooperatively.
private actor AsyncVisionSemaphore {
    private var inFlight = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// The limit is read at every acquire and release, so a Mac that heats up lowers it for the next operation
    /// without restarting the throttle. Operations already running finish.
    init() {}

    /// Acquire a slot, suspending if none available
    /// Swift's runtime propagates the caller's priority to the actor
    func acquire() async {
        if inFlight < currentVisionConcurrencyLimit() {
            inFlight += 1
            return
        }

        // No slot available - suspend until one opens up
        // Swift Concurrency handles priority propagation automatically
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    /// Release a slot, waking the next waiter if any
    func release() {
        inFlight -= 1
        // Hand the slot on only while there is room under the current limit, which may have dropped.
        if !waiters.isEmpty, inFlight < currentVisionConcurrencyLimit() {
            inFlight += 1
            waiters.removeFirst().resume()
        }
    }

    /// Current state for debugging
    var debugState: (inFlight: Int, waiting: Int) {
        (inFlight, waiters.count)
    }
}

/// Global async semaphore for Vision operations
/// Uses actor isolation for proper Swift Concurrency integration
nonisolated private let asyncVisionSemaphore = AsyncVisionSemaphore()

/// The ceiling for the next Vision operation. On a Mac it follows `ProcessInfo.thermalState`, because the chip
/// alone cannot tell a fanless MacBook Air from a MacBook Pro; elsewhere it is the fixed ceiling.
nonisolated private func currentVisionConcurrencyLimit() -> Int {
    guard isRunningOnMac else { return maxConcurrentVisionOps }
    return DeviceCapabilityService.thermallyLimitedVisionConcurrency(
        ceiling: maxConcurrentVisionOps,
        thermalState: ProcessInfo.processInfo.thermalState
    )
}

/// Dedicated high-priority queue for legacy synchronous Vision operations.
///
/// We still have to block the caller for sync APIs, but by running the actual OCR
/// work on a bounded user-interactive queue we avoid user-interactive callers waiting
/// on lower-QoS utility threads that happen to be holding the throttle slot.
nonisolated private let syncVisionOperationQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "OpenIntelligence.VisionOCRThrottle.Sync"
    queue.maxConcurrentOperationCount = maxConcurrentVisionOps
    queue.qualityOfService = .userInteractive
    return queue
}()

// MARK: - VisionOCRThrottle

/// Global throttle for Vision OCR operations with GPU synchronization
/// Allows limited parallelism while preventing Metal crashes
enum VisionOCRThrottle {

    nonisolated private static func executeSyncOperation<T>(_ operation: @escaping () throws -> T) -> Result<T, Error> {
        let cooldown = gpuCooldownSeconds
        var result: Result<T, Error>?

        // Applies to operations queued from here on; ones already running finish.
        syncVisionOperationQueue.maxConcurrentOperationCount = currentVisionConcurrencyLimit()

        syncVisionOperationQueue.addOperations([
            BlockOperation {
                result = autoreleasepool {
                    do {
                        return .success(try operation())
                    } catch {
                        return .failure(error)
                    }
                }

                synchronizeGPU()
                if cooldown > 0 {
                    Thread.sleep(forTimeInterval: cooldown)
                }
            }
        ], waitUntilFinished: true)

        return result ?? .failure(CocoaError(.coderInvalidValue))
    }

    /// Execute a Vision OCR operation synchronously with throttling and GPU sync
    /// Use this for callback-based Vision APIs (VNImageRequestHandler.perform)
    /// This stays synchronous for legacy APIs, but executes the work on a bounded
    /// high-priority queue so user-facing callers don't block behind utility QoS work.
    /// For new code, prefer performAsync or perform (async) methods.
    /// - Parameter operation: The closure containing VNImageRequestHandler.perform()
    /// - Returns: Whatever the operation returns
    nonisolated static func performSync<T>(_ operation: @escaping () -> T) -> T {
        switch executeSyncOperation(operation) {
        case let .success(value):
            return value
        case let .failure(error):
            fatalError("Non-throwing VisionOCRThrottle.performSync failed unexpectedly: \(error)")
        }
    }

    /// Execute a throwing Vision OCR operation synchronously with throttling and GPU sync.
    /// Use this for callback-based Vision APIs (VNImageRequestHandler.perform)
    /// This stays synchronous for legacy APIs, but executes the work on a bounded
    /// high-priority queue so user-facing callers don't block behind utility QoS work.
    /// For new code, prefer performAsync or perform (async) methods.
    /// - Parameter operation: The closure containing VNImageRequestHandler.perform()
    /// - Returns: Whatever the operation returns
    /// - Throws: Re-throws any error from the operation
    nonisolated static func performSync<T>(_ operation: @escaping () throws -> T) throws -> T {
        try executeSyncOperation(operation).get()
    }

    /// Execute an async Vision operation with throttling and GPU sync
    /// Use this for iOS 18+ Vision struct APIs (RecognizeTextRequest.perform, etc.)
    /// Uses actor-based AsyncSemaphore - Swift Concurrency handles priority automatically.
    /// - Parameter operation: The async closure containing Vision operations
    /// - Returns: Whatever the operation returns
    /// - Throws: Re-throws any error from the operation
    nonisolated static func performAsync<T: Sendable>(_ operation: @Sendable @escaping () async throws -> T) async throws -> T {
        // Acquire slot via actor - Swift Concurrency propagates priority automatically
        await asyncVisionSemaphore.acquire()
        await VisionMemoryGate.shared.enter()

        // Capture cooldown value locally
        let cooldown = gpuCooldownSeconds

        do {
            let result = try await operation()
            // Force GPU completion before releasing slot
            synchronizeGPU()
            try? await Task.sleep(for: .seconds(cooldown))
            await VisionMemoryGate.shared.leave()
            await asyncVisionSemaphore.release()
            return result
        } catch {
            synchronizeGPU()
            try? await Task.sleep(for: .seconds(cooldown))
            await VisionMemoryGate.shared.leave()
            await asyncVisionSemaphore.release()
            throw error
        }
    }

    /// Execute an async Vision operation with throttling (non-throwing version)
    /// Uses actor-based AsyncSemaphore - Swift Concurrency handles priority automatically.
    /// - Parameter operation: The async closure containing Vision operations
    /// - Returns: Whatever the operation returns
    nonisolated static func performAsync<T: Sendable>(_ operation: @Sendable @escaping () async -> T) async -> T {
        // Acquire slot via actor - Swift Concurrency propagates priority automatically
        await asyncVisionSemaphore.acquire()
        await VisionMemoryGate.shared.enter()

        // Capture cooldown value locally
        let cooldown = gpuCooldownSeconds

        let result = await operation()
        // Force GPU completion before releasing slot
        synchronizeGPU()
        try? await Task.sleep(for: .seconds(cooldown))
        await VisionMemoryGate.shared.leave()
        await asyncVisionSemaphore.release()
        return result
    }

    /// Execute a Vision OCR operation asynchronously with throttling (legacy - wraps sync in async)
    /// Uses actor-based AsyncSemaphore - Swift Concurrency handles priority automatically.
    /// - Parameter operation: The closure containing Vision operations
    /// - Returns: Whatever the operation returns
    /// - Throws: Re-throws any error from the operation
    ///
    /// `@concurrent` (5.8): with approachable concurrency on (`SWIFT_APPROACHABLE_CONCURRENCY`, which turns on
    /// NonisolatedNonsendingByDefault), a plain `nonisolated async` function runs on its caller's actor, so the blocking
    /// Vision call held `LayoutAwareExtractor` for the whole OCR and its pages ran one at a time: on the owner's iPhone
    /// (A18 Pro, 493 pages, 2026-11-03 to 11-08) every page's layout result in a group landed within 6 ms of the others,
    /// while the structured parse, which does not block its actor, ran 2.7 pages at once. Running it on the concurrent
    /// pool lets the throttle's own limit decide; the request and its pixels are unchanged.
    @concurrent nonisolated static func perform<T: Sendable>(_ operation: @Sendable @escaping () throws -> T) async throws -> T {
        // Acquire slot via actor - Swift Concurrency propagates priority automatically
        await asyncVisionSemaphore.acquire()
        await VisionMemoryGate.shared.enter()

        // Capture cooldown value locally
        let cooldown = gpuCooldownSeconds

        do {
            // Execute in autoreleasepool for proper Vision object cleanup
            let result: T = try autoreleasepool {
                try operation()
            }
            // Force GPU completion before releasing slot
            synchronizeGPU()
            try? await Task.sleep(for: .seconds(cooldown))
            await VisionMemoryGate.shared.leave()
            await asyncVisionSemaphore.release()
            return result
        } catch {
            synchronizeGPU()
            try? await Task.sleep(for: .seconds(cooldown))
            await VisionMemoryGate.shared.leave()
            await asyncVisionSemaphore.release()
            throw error
        }
    }
}

// MARK: - Memory gate (5.9)

/// Holds a Vision job back while this app is short of memory, instead of a fixed lower width (5.9).
///
/// On 2026-12-09 an 8 GB iPad Air (M1) on iPadOS 27.3 beta crashed twice inside Apple's text recognition (SIGABRT, then
/// SIGBUS) importing a long scanned PDF, four recognitions at once on 432 DPI pages. A fixed cap of two slowed every
/// small-memory device whether its memory was short or not, so the width stays the chip's
/// (`DeviceCapabilityService.visionOperationConcurrency`) and a job that would start beside another waits while the
/// memory left to the app (`os_proc_available_memory`) is under `headroomBytes`. A job with none beside it always
/// starts, and none waits longer than `longestWait`, so the import cannot stall. The Simulator and the Mac report no
/// limit (0, or the call is unavailable) and never wait. That memory caused those crashes is not proven; it is the
/// part the app controls. The requests and their images are unchanged, so answers are too.
actor VisionMemoryGate {
    static let shared = VisionMemoryGate()

    /// Memory a recognition needs free before it starts beside another: a 432 DPI letter page is about 70 MB, its
    /// half-scale copy 17 MB, and Vision's own buffers come on top [inferred; not measured on a device].
    static let headroomBytes: UInt64 = 768 * 1024 * 1024
    static let longestWait: Duration = .seconds(10)
    private static let pollInterval: Duration = .milliseconds(100)

    private var active = 0
    private(set) var waitsSinceLaunch = 0

    func enter() async {
        let clock = ContinuousClock()
        let start = clock.now
        var waited = false
        while !Self.mayStart(active: active, available: Self.availableBytes()), !Task.isCancelled,
            clock.now - start < Self.longestWait
        {
            waited = true
            try? await Task.sleep(for: Self.pollInterval)
        }
        if waited { waitsSinceLaunch += 1 }
        active += 1
    }

    func leave() {
        active = max(0, active - 1)
    }

    /// The memory left to this app before the system ends it, or nil where there is no such limit to read.
    nonisolated static func availableBytes() -> UInt64? {
        #if os(iOS)
            let bytes = os_proc_available_memory()
            return bytes == 0 ? nil : UInt64(bytes)
        #else
            return nil
        #endif
    }

    /// Whether a job beside `active` others may start with `available` bytes free (nil: no limit known).
    nonisolated static func mayStart(active: Int, available: UInt64?) -> Bool {
        guard active > 0, let available else { return true }
        return available >= headroomBytes
    }
}
