import Foundation
import UniformTypeIdentifiers

// MARK: - Unified Mutation Outcome

public enum AssociationMutationStatus: Equatable, Sendable {
    case changed
    case alreadyMatched
    case cancelled
    case notApplied
    case failed(String)

    public var isConfirmedEffective: Bool {
        switch self {
        case .changed, .alreadyMatched: return true
        case .cancelled, .notApplied, .failed: return false
        }
    }

    public var shortLabel: String {
        switch self {
        case .changed: return "已更改"
        case .alreadyMatched: return "原已一致"
        case .cancelled: return "已取消"
        case .notApplied: return "未生效"
        case .failed(let msg): return "失败：\(msg)"
        }
    }
}

public struct AssociationMutationResult: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayLabel: String
    public let utiOrScheme: String
    public let affectedExtensions: [String]
    public let previousApp: AppInfo?
    public let targetApp: AppInfo
    public let readbackApp: AppInfo?
    public let status: AssociationMutationStatus

    public init(
        id: String,
        displayLabel: String,
        utiOrScheme: String,
        affectedExtensions: [String],
        previousApp: AppInfo?,
        targetApp: AppInfo,
        readbackApp: AppInfo?,
        status: AssociationMutationStatus
    ) {
        self.id = id
        self.displayLabel = displayLabel
        self.utiOrScheme = utiOrScheme
        self.affectedExtensions = affectedExtensions
        self.previousApp = previousApp
        self.targetApp = targetApp
        self.readbackApp = readbackApp
        self.status = status
    }
}

// MARK: - Batch Impact Preview & Execution Report

public struct BatchImpactGroup: Identifiable, Equatable, Sendable {
    public let id: String                 // Unique UTI identifier (or "unregistered:<ext>")
    public let utType: UTType?
    public let utiIdentifier: String
    public let requestedExtensions: [String]
    public let collateralExtensions: [String] // Extensions NOT explicitly selected, but sharing this UTI
    public let currentApp: AppInfo?
    public let targetApp: AppInfo
    public let isSupportedByTarget: Bool
    public let isAlreadyMatched: Bool
    public var isSelected: Bool

    public init(
        id: String,
        utType: UTType?,
        utiIdentifier: String,
        requestedExtensions: [String],
        collateralExtensions: [String],
        currentApp: AppInfo?,
        targetApp: AppInfo,
        isSupportedByTarget: Bool,
        isAlreadyMatched: Bool,
        isSelected: Bool
    ) {
        self.id = id
        self.utType = utType
        self.utiIdentifier = utiIdentifier
        self.requestedExtensions = requestedExtensions
        self.collateralExtensions = collateralExtensions
        self.currentApp = currentApp
        self.targetApp = targetApp
        self.isSupportedByTarget = isSupportedByTarget
        self.isAlreadyMatched = isAlreadyMatched
        self.isSelected = isSelected
    }

    public var allAffectedExtensions: [String] {
        requestedExtensions + collateralExtensions
    }

    public var isActionable: Bool {
        utType != nil && !isAlreadyMatched
    }
}

public struct BatchImpactPlan: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let targetApp: AppInfo
    public let requestedExtensionCount: Int
    public let supportedRequestedCount: Int
    public var groups: [BatchImpactGroup]

    public init(
        id: UUID = UUID(),
        title: String,
        targetApp: AppInfo,
        requestedExtensionCount: Int,
        supportedRequestedCount: Int,
        groups: [BatchImpactGroup]
    ) {
        self.id = id
        self.title = title
        self.targetApp = targetApp
        self.requestedExtensionCount = requestedExtensionCount
        self.supportedRequestedCount = supportedRequestedCount
        self.groups = groups
    }

    public var selectedGroups: [BatchImpactGroup] {
        groups.filter { $0.isSelected && $0.isActionable }
    }

    public var selectedUTIGroupCount: Int {
        selectedGroups.count
    }

    public var selectedTotalSuffixCount: Int {
        selectedGroups.reduce(0) { $0 + $1.allAffectedExtensions.count }
    }

    public var collateralSuffixCount: Int {
        selectedGroups.reduce(0) { $0 + $1.collateralExtensions.count }
    }

    public var alreadyMatchedGroupCount: Int {
        groups.filter(\.isAlreadyMatched).count
    }
}

public struct BatchExecutionReport: Equatable, Sendable {
    public let title: String
    public let targetApp: AppInfo
    public let results: [AssociationMutationResult]

    public init(title: String, targetApp: AppInfo, results: [AssociationMutationResult]) {
        self.title = title
        self.targetApp = targetApp
        self.results = results
    }

    public var changedGroupCount: Int {
        results.filter { $0.status == .changed }.count
    }

    public var changedSuffixCount: Int {
        results.filter { $0.status == .changed }.reduce(0) { $0 + max(1, $1.affectedExtensions.count) }
    }

    public var alreadyMatchedGroupCount: Int {
        results.filter { $0.status == .alreadyMatched }.count
    }

    public var cancelledGroupCount: Int {
        results.filter { $0.status == .cancelled }.count
    }

    public var notAppliedGroupCount: Int {
        results.filter { $0.status == .notApplied }.count
    }

    public var failedGroupCount: Int {
        results.filter {
            if case .failed = $0.status { return true }
            return false
        }.count
    }

    public var unsuccessfulGroupCount: Int {
        cancelledGroupCount + notAppliedGroupCount + failedGroupCount
    }

    public var totalAffectedSuffixCount: Int {
        results.reduce(0) { $0 + max(1, $1.affectedExtensions.count) }
    }

    public var toastStyle: ToastMessage.Style {
        if results.isEmpty { return .info }
        if unsuccessfulGroupCount == 0 {
            return changedGroupCount > 0 ? .success : .info
        }
        if changedGroupCount == 0 && alreadyMatchedGroupCount == 0 {
            return .error
        }
        return .warning
    }

    public var summaryText: String {
        let totalGroups = results.count
        if totalGroups == 0 {
            return "没有需要执行的变更"
        }
        if unsuccessfulGroupCount == 0 {
            if changedGroupCount > 0 {
                return "已更改 \(changedSuffixCount) 个后缀（\(changedGroupCount) 组 UTI）为 \(targetApp.name)"
            }
            return "所选 \(totalAffectedSuffixCount) 个后缀（\(totalGroups) 组 UTI）原已全部为 \(targetApp.name)"
        }
        var parts: [String] = []
        if changedGroupCount > 0 { parts.append("已更改 \(changedSuffixCount) 个后缀/\(changedGroupCount) 组 UTI") }
        if alreadyMatchedGroupCount > 0 { parts.append("原已一致 \(alreadyMatchedGroupCount) 组") }
        if cancelledGroupCount > 0 { parts.append("已取消 \(cancelledGroupCount) 组") }
        if notAppliedGroupCount > 0 { parts.append("未生效 \(notAppliedGroupCount) 组") }
        if failedGroupCount > 0 { parts.append("失败 \(failedGroupCount) 组") }
        return "批量设置完成：" + parts.joined(separator: "，")
    }
}

// MARK: - Backup Import Plan (with Shared-UTI Conflict Resolution & Per-Item Verification)

public enum BackupConflictResolution: Equatable, Hashable, Sendable {
    case unresolved
    case chooseBundleID(String)
    case skip
}

public struct BackupConflictOption: Identifiable, Equatable, Hashable, Sendable {
    public let bundleID: String
    public let app: AppInfo?
    public let extensions: [String]

    public var id: String { bundleID }

    public init(bundleID: String, app: AppInfo?, extensions: [String]) {
        self.bundleID = bundleID
        self.app = app
        self.extensions = extensions
    }

    public var isInstalled: Bool { app != nil }
}

public struct BackupUTIConflictGroup: Identifiable, Equatable, Sendable {
    public let id: String // UTI identifier
    public let utType: UTType
    public let utiIdentifier: String
    public let currentApp: AppInfo?
    public let options: [BackupConflictOption]
    public var resolution: BackupConflictResolution

    public init(
        utType: UTType,
        utiIdentifier: String,
        currentApp: AppInfo?,
        options: [BackupConflictOption],
        resolution: BackupConflictResolution = .unresolved
    ) {
        self.id = utiIdentifier
        self.utType = utType
        self.utiIdentifier = utiIdentifier
        self.currentApp = currentApp
        self.options = options
        self.resolution = resolution
    }

    public var allExtensions: [String] {
        options.flatMap(\.extensions).sorted()
    }

    public var chosenApp: AppInfo? {
        guard case .chooseBundleID(let bid) = resolution else { return nil }
        return options.first(where: { $0.bundleID == bid })?.app
    }
}

public enum BackupItemOutcome: Equatable, Sendable {
    case pending
    case changed(AppInfo)
    case alreadyMatched(AppInfo)
    case skipped(String)
    case cancelled
    case notApplied
    case failed(String)
    case unavailable(String)

    public var label: String {
        switch self {
        case .pending: return "待执行"
        case .changed(let app): return "已改为 \(app.name)"
        case .alreadyMatched(let app): return "原已一致 (\(app.name))"
        case .skipped(let reason): return "已跳过（\(reason)）"
        case .cancelled: return "已取消"
        case .notApplied: return "未生效"
        case .failed(let msg): return "失败：\(msg)"
        case .unavailable(let reason): return "不可用：\(reason)"
        }
    }
}

public struct BackupImportItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case fileExtension
        case urlScheme
    }

    public enum Status: Equatable, Sendable {
        case willChange
        case alreadyMatched
        case appNotInstalled
        case unregisteredType
        case sharedUTIConflict
        case invalidEntry
    }

    public let id: String
    public let kind: Kind
    public let key: String
    public let utiIdentifier: String?
    public let currentApp: AppInfo?
    public let targetApp: AppInfo?
    public let targetBundleID: String
    public let status: Status
    public var isSelected: Bool
    public var outcome: BackupItemOutcome

    public init(
        id: String,
        kind: Kind,
        key: String,
        utiIdentifier: String?,
        currentApp: AppInfo?,
        targetApp: AppInfo?,
        targetBundleID: String,
        status: Status,
        isSelected: Bool,
        outcome: BackupItemOutcome = .pending
    ) {
        self.id = id
        self.kind = kind
        self.key = key
        self.utiIdentifier = utiIdentifier
        self.currentApp = currentApp
        self.targetApp = targetApp
        self.targetBundleID = targetBundleID
        self.status = status
        self.isSelected = isSelected
        self.outcome = outcome
    }

    public var displayKey: String {
        kind == .fileExtension ? ".\(key)" : "\(key)://"
    }
}

public struct BackupImportPlan: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let exportedAt: String
    public var items: [BackupImportItem]
    public var conflictGroups: [BackupUTIConflictGroup]
    public let affectedExtensionsByUTI: [String: [String]]

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        exportedAt: String,
        items: [BackupImportItem],
        conflictGroups: [BackupUTIConflictGroup] = [],
        affectedExtensionsByUTI: [String: [String]] = [:]
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.exportedAt = exportedAt
        self.items = items
        self.conflictGroups = conflictGroups
        self.affectedExtensionsByUTI = affectedExtensionsByUTI
    }

    public mutating func selectItem(at index: Int, selected: Bool) {
        let item = items[index]
        guard item.status == .willChange else { return }
        guard let uti = item.utiIdentifier else {
            items[index].isSelected = selected
            return
        }
        for i in items.indices where items[i].utiIdentifier == uti && items[i].status == .willChange {
            items[i].isSelected = selected
        }
    }

    public mutating func deselectAll() {
        for i in items.indices { items[i].isSelected = false }
        for i in conflictGroups.indices { conflictGroups[i].resolution = .skip }
    }

    public var actionableCount: Int {
        items.filter { $0.status == .willChange }.count
    }

    public var matchedCount: Int {
        items.filter { $0.status == .alreadyMatched }.count
    }

    public var appNotInstalledCount: Int {
        items.filter { $0.status == .appNotInstalled }.count
    }

    public var unregisteredTypeCount: Int {
        items.filter { $0.status == .unregisteredType }.count
    }

    public var invalidEntryCount: Int {
        items.filter { $0.status == .invalidEntry }.count
    }

    public var unavailableCount: Int {
        appNotInstalledCount + unregisteredTypeCount + invalidEntryCount
    }

    public var unresolvedConflictCount: Int {
        conflictGroups.filter { $0.resolution == .unresolved }.count
    }

    public var resolvedConflictActionableCount: Int {
        conflictGroups.filter {
            if case .chooseBundleID = $0.resolution, $0.chosenApp != nil { return true }
            return false
        }.count
    }

    public var selectedActionableCount: Int {
        let selected = items.filter { $0.isSelected && $0.status == .willChange }
        return Set(selected.map { $0.utiIdentifier ?? $0.id }).count + resolvedConflictActionableCount
    }

    /// Strict rule: "完全一致" is TRUE ONLY when the backup is non-empty and EVERY single entry is already matched.
    public var isCompletelyMatched: Bool {
        !items.isEmpty
            && conflictGroups.isEmpty
            && items.allSatisfy { $0.status == .alreadyMatched }
    }

    public var hasOnlyUnavailableItems: Bool {
        !items.isEmpty
            && actionableCount == 0
            && matchedCount == 0
            && conflictGroups.isEmpty
            && unavailableCount == items.count
    }
}

public struct BackupApplyReport: Equatable, Sendable {
    public let updatedPlan: BackupImportPlan
    public let attemptedOperations: Int
    public let changedOperations: Int
    public let alreadyMatchedOperations: Int
    public let cancelledOperations: Int
    public let notAppliedOperations: Int
    public let failedOperations: Int
    public let skippedCount: Int

    public init(
        updatedPlan: BackupImportPlan,
        attemptedOperations: Int,
        changedOperations: Int,
        alreadyMatchedOperations: Int,
        cancelledOperations: Int,
        notAppliedOperations: Int,
        failedOperations: Int,
        skippedCount: Int
    ) {
        self.updatedPlan = updatedPlan
        self.attemptedOperations = attemptedOperations
        self.changedOperations = changedOperations
        self.alreadyMatchedOperations = alreadyMatchedOperations
        self.cancelledOperations = cancelledOperations
        self.notAppliedOperations = notAppliedOperations
        self.failedOperations = failedOperations
        self.skippedCount = skippedCount
    }

    public var unsuccessfulOperations: Int {
        cancelledOperations + notAppliedOperations + failedOperations
    }

    public var unavailableCount: Int {
        updatedPlan.items.filter {
            if case .unavailable = $0.outcome { return true }
            return false
        }.count
    }

    public var toastStyle: ToastMessage.Style {
        if unsuccessfulOperations > 0 && changedOperations + alreadyMatchedOperations == 0 { return .error }
        if unsuccessfulOperations > 0 || unavailableCount > 0 || skippedCount > 0 { return .warning }
        return changedOperations > 0 ? .success : .info
    }

    public var summaryText: String {
        var parts = [String]()
        if changedOperations > 0 { parts.append("已更改 \(changedOperations) 组") }
        if alreadyMatchedOperations > 0 { parts.append("已一致 \(alreadyMatchedOperations) 组") }
        if failedOperations > 0 { parts.append("失败 \(failedOperations) 组") }
        if cancelledOperations > 0 { parts.append("取消 \(cancelledOperations) 组") }
        if notAppliedOperations > 0 { parts.append("未生效 \(notAppliedOperations) 组") }
        if skippedCount > 0 { parts.append("跳过 \(skippedCount) 项") }
        if unavailableCount > 0 { parts.append("不可用 \(unavailableCount) 项") }
        let title = attemptedOperations == 0 ? "未执行恢复" : "配置恢复结果"
        return parts.isEmpty ? title : title + "：" + parts.joined(separator: "，")
    }
}
