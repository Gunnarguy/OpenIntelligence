//
//  TemporaryExports.swift
//  OpenIntelligence
//

import Foundation

/// The copies the app writes for the share sheet: an exported conversation (`ConversationExporter`), an answer's image
/// (`AnswerCardRenderer`) and an answer's trace (`PipelineTraceExporter`). Through 5.9 nothing removed them, so an
/// export of a conversation deleted since stayed until the system cleared the temporary folder (2026-12-24).
nonisolated enum TemporaryExports {
    /// Long after the app that was given the copy has read it.
    private static let keptFor: TimeInterval = 24 * 60 * 60

    @MainActor private static var swept = false

    /// Removes the old copies, once a launch.
    @MainActor static func sweepOnce() {
        guard !swept, !OpenIntelligenceRuntimePaths.areOverridesPinned else { return }
        swept = true
        Task.detached(priority: .utility) { removeOld(in: FileManager.default.temporaryDirectory) }
    }

    /// Removes the app's own share copies last changed more than a day before `now`, and nothing else in `folder`.
    static func removeOld(in folder: URL, now: Date = Date()) {
        let files = FileManager.default
        let date = URLResourceKey.contentModificationDateKey
        func contents(_ folder: URL) -> [URL] {
            (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [date])) ?? []
        }
        let copies =
            contents(folder.appendingPathComponent("ConversationExports", isDirectory: true))
            + contents(folder.appendingPathComponent("AnswerCards", isDirectory: true))
            + contents(folder).filter {
                $0.lastPathComponent.hasPrefix("pipeline_trace_") && $0.pathExtension == "txt"
            }
        for copy in copies {
            guard let changed = try? copy.resourceValues(forKeys: [date]).contentModificationDate,
                now.timeIntervalSince(changed) > keptFor
            else { continue }
            try? files.removeItem(at: copy)
        }
    }
}
