//
//  DocumentLibraryView+SharedWorkspace.swift
//  OpenIntelligence
//
//  Part of DocumentLibraryView, moved from DocumentLibraryView.swift on 2026-11-05 (5.8 split); only access keywords changed.
//

import AppIntents
import StoreKit
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceSyncService {
    /// Reads the libraries and the documents again after a sync. While an import holds that back, only the sync modes
    /// the sync set are taken.
    func reload(_ libraries: ContainerService, _ ragService: RAGService) {
        guard !ragService.importHoldsBackReload else {
            takeModesSetBySync(into: libraries)
            return
        }
        libraries.reloadFromDisk()
        takeModesSetBySync(into: libraries)
        ragService.reloadWorkspaceData()
    }
}

extension DocumentLibraryView {
    @ViewBuilder
    var sharedWorkspaceBanner: some View {
        if let bootstrapConflict = workspaceSyncService.pendingBootstrapConflict,
           hasConfiguredICloudLibraries {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                HStack(spacing: DSSpacing.sm) {
                    Image(systemName: "icloud.trianglebadge.exclamationmark")
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)

                    Text(
                        !bootstrapConflict.localOnlyLibraryNames.isEmpty && bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                            ? "Libraries were removed from iCloud"
                            : (bootstrapConflict.localOnlyLibraryNames.isEmpty && !bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                                ? "New iCloud libraries are available"
                                : "Review iCloud library changes")
                    )
                        .font(.subheadline.weight(.semibold))

                    Spacer()
                }

                Text(
                    !bootstrapConflict.localOnlyLibraryNames.isEmpty && bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                        ? "These libraries still exist on this device, but they no longer exist in iCloud."
                        : (bootstrapConflict.localOnlyLibraryNames.isEmpty && !bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                            ? "iCloud has libraries that aren't on this device yet."
                            : "This device currently has \(bootstrapConflict.localLibraryCount) libraries marked iCloud Sync / \(bootstrapConflict.localDocumentCount) docs, and iCloud already has \(bootstrapConflict.sharedLibraryCount) shared librar\(bootstrapConflict.sharedLibraryCount == 1 ? "y" : "ies") / \(bootstrapConflict.sharedDocumentCount) docs.")
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                if !bootstrapConflict.localOnlyLibraryNames.isEmpty {
                    Text("Only on this device: \(bootstrapConflict.localOnlyLibraryNames.joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if !bootstrapConflict.sharedOnlyLibraryNames.isEmpty {
                    Text("Only in iCloud: \(bootstrapConflict.sharedOnlyLibraryNames.joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if bootstrapConflict.localOnlyLibraryNames.isEmpty && !bootstrapConflict.sharedOnlyLibraryNames.isEmpty {
                    Button {
                        resolvePendingBootstrap(.useICloudWorkspace)
                    } label: {
                        Text("Add iCloud Libraries Here")
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.9)
                            .frame(maxWidth: .infinity, minHeight: DSSpacing.tapTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRefreshingSharedWorkspace)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: DSSpacing.sm) {
                            Button {
                                resolvePendingBootstrap(.mergeLibraries)
                            } label: {
                                Text(
                                    !bootstrapConflict.localOnlyLibraryNames.isEmpty && bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                                        ? "Restore These to iCloud"
                                        : "Sync Both Directions"
                                )
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.9)
                                    .frame(maxWidth: .infinity, minHeight: DSSpacing.tapTarget)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isRefreshingSharedWorkspace)

                            Button {
                                resolvePendingBootstrap(.useICloudWorkspace)
                            } label: {
                                Text(
                                    !bootstrapConflict.localOnlyLibraryNames.isEmpty && bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                                        ? "Keep Them Local Here"
                                        : "Use iCloud State Here"
                                )
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.9)
                                    .frame(maxWidth: .infinity, minHeight: DSSpacing.tapTarget)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isRefreshingSharedWorkspace)
                        }

                        VStack(spacing: DSSpacing.sm) {
                            Button {
                                resolvePendingBootstrap(.mergeLibraries)
                            } label: {
                                Text(
                                    !bootstrapConflict.localOnlyLibraryNames.isEmpty && bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                                        ? "Restore These to iCloud"
                                        : "Sync Both Directions"
                                )
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.9)
                                    .frame(maxWidth: .infinity, minHeight: DSSpacing.tapTarget)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isRefreshingSharedWorkspace)

                            Button {
                                resolvePendingBootstrap(.useICloudWorkspace)
                            } label: {
                                Text(
                                    !bootstrapConflict.localOnlyLibraryNames.isEmpty && bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                                        ? "Keep Them Local Here"
                                        : "Use iCloud State Here"
                                )
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.9)
                                    .frame(maxWidth: .infinity, minHeight: DSSpacing.tapTarget)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isRefreshingSharedWorkspace)
                        }
                    }
                }

                Text(
                    !bootstrapConflict.localOnlyLibraryNames.isEmpty && bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                        ? "Restore These to iCloud puts the deleted libraries back into iCloud. Keep Them Local Here removes their iCloud status on this device and leaves them stored locally."
                        : (bootstrapConflict.localOnlyLibraryNames.isEmpty && !bootstrapConflict.sharedOnlyLibraryNames.isEmpty
                            ? "Add iCloud Libraries Here adds the libraries listed as only in iCloud to this device."
                            : "Sync Both Directions copies the libraries listed as only on this device to iCloud, and adds the ones listed as only in iCloud here. Use iCloud State Here keeps the iCloud libraries here and sets the ones that are only on this device to Local Only.")
                )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(DSSpacing.md)
            .background(
                RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                    .fill(DSColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.16), lineWidth: 1)
            )
        } else if shouldShowCompactSharedWorkspaceBanner {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                HStack(spacing: DSSpacing.sm) {
                    Image(systemName: compactSharedWorkspaceBannerIcon)
                        .font(.subheadline)
                        .foregroundStyle(compactSharedWorkspaceBannerIconColor)

                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        Text(compactSharedWorkspaceBannerTitle)
                            .font(.subheadline.weight(.semibold))
                        Text(compactSharedWorkspaceSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    Spacer()

                    Text(compactSharedWorkspaceModeLabel)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, DSSpacing.sm)
                        .padding(.vertical, DSSpacing.xs)
                        .background(compactSharedWorkspaceModeColor.opacity(0.15))
                        .foregroundStyle(compactSharedWorkspaceModeColor)
                        .clipShape(Capsule())
                }

                // What the person's last action did comes first, and what sync waits for under it.
                let result = sharedWorkspaceResult
                if let result {
                    Text(result)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let problem = compactSharedWorkspaceProblem
                if let problem, problem != result {
                    Text(problem)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if result == nil, let detail = compactSharedWorkspaceDetail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(DSSpacing.md)
            .background(
                RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                    .fill(DSColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                    .stroke(compactSharedWorkspaceBannerIconColor.opacity(0.16), lineWidth: 1)
            )
        }
    }

    /// What sync changed on its own, until it is read, and the libraries iCloud has that this device doesn't (5.9.1).
    @ViewBuilder
    var syncNoticeCards: some View {
        if let notice = workspaceSyncService.syncNotice {
            syncCard(icon: "icloud", title: "iCloud Sync", text: notice) {
                syncCardButton("OK") { workspaceSyncService.dismissSyncNotice() }
                    .buttonStyle(.bordered)
            }
        }

        let found = workspaceSyncService.librariesToOffer
        if hasICloudSyncAccess, !hasConfiguredICloudLibraries, !found.isEmpty {
            let room = entitlementStore.libraryLimit - containerService.countedLibraryCount
            syncCard(
                icon: "icloud", title: WorkspaceSyncService.foundTitle(found.count),
                text: WorkspaceSyncService.foundMessage(found.map(\.name), room: room)
            ) {
                HStack(spacing: DSSpacing.sm) {
                    if room > 0 {
                        syncCardButton("Add") { addLibrariesFromICloud() }
                            .buttonStyle(.borderedProminent)
                    }
                    syncCardButton("Not Now") { workspaceSyncService.declineFoundLibraries() }
                        .buttonStyle(.bordered)
                }
                .disabled(isRefreshingSharedWorkspace || workspaceSyncService.isAddingLibraries)
            }
        }
    }

    private func syncCardButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity, minHeight: DSSpacing.tapTarget)
        }
    }

    /// The look of `sharedWorkspaceBanner`.
    private func syncCard<Actions: View>(
        icon: String, title: String, text: String, @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.sm) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .padding(DSSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .fill(DSColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DSCorners.card, style: .continuous)
                .stroke(Color.accentColor.opacity(0.16), lineWidth: 1)
        )
    }

    private var shouldShowCompactSharedWorkspaceBanner: Bool {
        workspaceSyncService.isUsingSharedWorkspace
            || hasConfiguredICloudLibraries
            || workspaceSyncService.syncCompatibilityMessage != nil
            || workspaceSyncService.lastErrorMessage != nil
            || sharedWorkspaceResult != nil
    }

    /// What the person asked for and is running, or how the last of it went while that is still so.
    private var sharedWorkspaceResult: String? {
        if let moving = workspaceSyncService.libraryMovingOffICloud { return WorkspaceSyncService.movingMessage(moving.name) }
        if workspaceSyncService.isAddingLibraries { return WorkspaceSyncService.addingMessage }
        guard let message = sharedWorkspaceRefreshMessage else { return nil }
        if message.contains("is now Local Only"), let library = libraryMovedOffICloud,
            containerService.containers.first(where: { $0.id == library })?.syncMode != .localOnly
        {
            return nil
        }
        return message
    }

    private var isDisplayingLocalTransitionMessage: Bool {
        sharedWorkspaceResult?.contains("is now Local Only") == true
    }

    private var compactSharedWorkspaceBannerTitle: String {
        isDisplayingLocalTransitionMessage ? "Library Storage" : "iCloud Libraries"
    }

    private var compactSharedWorkspaceBannerIcon: String {
        if isDisplayingLocalTransitionMessage {
            return "folder.fill"
        }
        return workspaceSyncService.isUsingSharedWorkspace ? "icloud.fill" : "icloud"
    }

    private var compactSharedWorkspaceBannerIconColor: Color {
        if isDisplayingLocalTransitionMessage {
            return .accentColor
        }
        return workspaceSyncService.isUsingSharedWorkspace ? .green : .accentColor
    }

    private var compactSharedWorkspaceModeLabel: String {
        if isDisplayingLocalTransitionMessage {
            return "Local Only"
        }
        return sharedWorkspaceModeLabel
    }

    private var compactSharedWorkspaceModeColor: Color {
        if isDisplayingLocalTransitionMessage {
            return .secondary
        }
        return sharedWorkspaceModeColor
    }

    private var compactSharedWorkspaceSummary: String {
        if hasConfiguredICloudLibraries {
            return "\(iCloudLibraryCount) iCloud • \(localOnlyLibraryCount) local"
        }

        return "No iCloud libraries configured"
    }

    private var compactSharedWorkspaceProblem: String? {
        workspaceSyncService.syncCompatibilityMessage ?? workspaceSyncService.lastErrorMessage
    }

    private var compactSharedWorkspaceDetail: String? {
        if let syncActivitySummary {
            return syncActivitySummary
        }

        if hasConfiguredICloudLibraries || workspaceSyncService.isUsingSharedWorkspace {
            return workspaceSyncService.statusMessage
        }

        return nil
    }

    private var sharedWorkspaceModeLabel: String {
        if workspaceSyncService.isUsingSharedWorkspace {
            return "iCloud Sync"
        }

        if !hasConfiguredICloudLibraries {
            return "Local Only"
        }

        if workspaceSyncService.requiresBootstrapDecision {
            return "Choose"
        }

        if workspaceSyncService.syncCompatibilityMessage != nil {
            return "Unsupported"
        }

        if workspaceSyncService.lastErrorMessage != nil {
            return "Unavailable"
        }

        return "Preparing"
    }

    private var sharedWorkspaceModeColor: Color {
        if workspaceSyncService.isUsingSharedWorkspace {
            return .green
        }

        if !hasConfiguredICloudLibraries {
            return .secondary
        }

        if workspaceSyncService.requiresBootstrapDecision {
            return .accentColor
        }

        if workspaceSyncService.syncCompatibilityMessage != nil || workspaceSyncService.lastErrorMessage != nil {
            return .orange
        }

        return .accentColor
    }

    private var syncActivitySummary: String? {
        if let lastSuccessfulSyncAt = workspaceSyncService.lastSuccessfulSyncAt {
            let relativeDescription = Self.sharedWorkspaceRelativeFormatter.localizedString(
                for: lastSuccessfulSyncAt,
                relativeTo: Date()
            )
            return "Last synced \(relativeDescription)."
        }

          guard hasConfiguredICloudLibraries,
              let lastSyncAttemptAt = workspaceSyncService.lastSyncAttemptAt
        else {
            return nil
        }

        let relativeDescription = Self.sharedWorkspaceRelativeFormatter.localizedString(
            for: lastSyncAttemptAt,
            relativeTo: Date()
        )
        return "Last checked \(relativeDescription)."
    }

    @MainActor
    func resolvePendingBootstrap(_ choice: WorkspaceSyncService.BootstrapChoice) {
        guard hasICloudSyncAccess else {
            presentPlanSheet(for: .iCloudSync)
            return
        }

        Task { @MainActor in
            guard !isRefreshingSharedWorkspace else { return }
            isRefreshingSharedWorkspace = true
            sharedWorkspaceRefreshMessage = nil
            defer { isRefreshingSharedWorkspace = false }

            let offered = Set(workspaceSyncService.pendingBootstrapConflict?.localOnlyLibraryIDs ?? [])
            _ = await workspaceSyncService.resolvePendingBootstrap(using: choice)

            guard workspaceSyncService.isUsingSharedWorkspace else {
                sharedWorkspaceRefreshMessage = workspaceSyncService.lastErrorMessage ?? workspaceSyncService.statusMessage
                return
            }

            containerService.reloadFromDisk()
            ragService.reloadWorkspaceData()
            if choice == .mergeLibraries, let kept = keptLocalMessage(for: offered) {
                sharedWorkspaceRefreshMessage = kept
                return
            }
            sharedWorkspaceRefreshMessage = choice == .mergeLibraries
                ? "This device's iCloud Sync libraries were shared to iCloud, and iCloud's libraries were added here."
                : "Libraries already in iCloud were added here. Any iCloud Sync library that's only on this device was set to Local Only."
        }
    }

    @MainActor
    func refreshSharedWorkspaceNow() {
        guard hasICloudSyncAccess else {
            presentPlanSheet(for: .iCloudSync)
            return
        }

        Task { @MainActor in
            await performSharedWorkspaceRefresh(isManual: true)
        }
    }

    @MainActor
    func autoRefreshSharedWorkspaceIfNeeded() async {
        guard hasConfiguredICloudLibraries else { return }
        guard !isRefreshingSharedWorkspace else { return }

        let minimumRefreshInterval: TimeInterval = 15
        if let lastSyncAttemptAt = workspaceSyncService.lastSyncAttemptAt,
           Date().timeIntervalSince(lastSyncAttemptAt) < minimumRefreshInterval {
            return
        }

        await performSharedWorkspaceRefresh(isManual: false)
    }

    @MainActor
    func handleObservedSharedWorkspaceChange() async {
        guard hasConfiguredICloudLibraries else { return }
        await performSharedWorkspaceRefresh(isManual: false)
    }

    @MainActor
    private func performSharedWorkspaceRefresh(isManual: Bool) async {
        guard hasConfiguredICloudLibraries else { return }
        guard !isRefreshingSharedWorkspace else { return }

        isRefreshingSharedWorkspace = true
        if isManual {
            sharedWorkspaceRefreshMessage = nil
        }

        defer { isRefreshingSharedWorkspace = false }

        _ = await workspaceSyncService.reconfigureIfNeeded()

        guard workspaceSyncService.isUsingSharedWorkspace else {
            presentSharedSyncReviewIfNeeded()
            if isManual {
                sharedWorkspaceRefreshMessage = workspaceSyncService.pendingBootstrapConflict != nil
                    ? workspaceSyncService.statusMessage
                    : (workspaceSyncService.lastErrorMessage ?? "Shared workspace is still unavailable on this device.")
            }
            return
        }

        guard !ragService.importHoldsBackReload else {
            if isManual {
                sharedWorkspaceRefreshMessage = "Finish the current import before reloading iCloud Sync."
            }
            return
        }

        containerService.reloadFromDisk()
        ragService.reloadWorkspaceData()

        if isManual {
            sharedWorkspaceRefreshMessage = "Shared workspace reloaded from iCloud Sync."
        }
    }

    @MainActor
    private func presentSharedSyncReviewIfNeeded() {
        showingSharedSyncReviewDialog = pendingSharedSyncConflict != nil
    }

}
