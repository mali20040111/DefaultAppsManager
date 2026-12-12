import AppKit
import Foundation
import UniformTypeIdentifiers

extension LaunchServicesStore {
    // MARK: - Export / Import JSON (Conflict-Aware Preview + Verifiable Outcomes)

    public func makeBackup() -> DefaultAppsBackup? {
        guard !isLoading, !isMutating, !isMixedStateDemoEnabled else { return nil }
        var extMap: [String: String] = [:]
        for b in bindings {
            if let bid = b.currentApp?.bundleID {
                extMap[b.spec.ext] = bid
            }
        }
        var urlMap: [String: String] = [:]
        for u in urlSchemeBindings {
            if let bid = u.currentApp?.bundleID {
                urlMap[u.spec.scheme] = bid
            }
        }

        let formatter = ISO8601DateFormatter()
        guard !extMap.isEmpty || !urlMap.isEmpty else { return nil }
        return DefaultAppsBackup(
            exportedAt: formatter.string(from: Date()),
            extensions: extMap,
            urlSchemes: urlMap
        )
    }

    public func exportBackup() {
        guard let backup = makeBackup() else {
            showToast(.warning, "当前没有可导出的完整关联，请等刷新或更改完成后重试")
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出默认软件配置"
        panel.nameFieldStringValue = "mac-default-apps-backup.json"
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(backup)
            try data.write(to: url, options: .atomic)
            showToast(.success, "已导出 \(backup.extensions.count) 条文件关联与 \(backup.urlSchemes.count) 条链接协议")
        } catch {
            showToast(.error, "导出失败：\(error.localizedDescription)")
        }
    }

    public func prepareImportBackup() -> BackupImportPlan? {
        guard !isLoading, !isMutating else {
            showToast(.warning, "请等刷新或更改完成后再导入")
            return nil
        }
        let panel = NSOpenPanel()
        panel.title = "选择要恢复的默认软件配置 (JSON)"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        do {
            let data = try Data(contentsOf: url)
            return try buildImportPlan(from: data, sourceURL: url)
        } catch {
            showToast(.error, "读取配置文件失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// Pure, testable JSON backup planner that detects shared-UTI conflicts and merges identical UTI targets.
    public func buildImportPlan(from data: Data, sourceURL: URL) throws -> BackupImportPlan {
        let backup = try JSONDecoder().decode(DefaultAppsBackup.self, from: data)
        return buildImportPlan(from: backup, sourceURL: sourceURL)
    }

    public func buildImportPlan(from backup: DefaultAppsBackup, sourceURL: URL) -> BackupImportPlan {
        var items: [BackupImportItem] = []
        var conflicts: [BackupUTIConflictGroup] = []
        var fileTypes: [String: UTType] = [:]
        var targets: [String: [String: [String]]] = [:]
        var affected: [String: [String]] = [:]
        var apps: [String: AppInfo] = [:]

        func app(_ id: String) -> AppInfo? {
            if let cached = apps[id] { return cached }
            let result = backend.appInfo(forBundleID: id)
            apps[id] = result
            return result
        }

        // Handle spelling variants before planning. Never pick a target based on dictionary order.
        func entries(_ source: [String: String], kind: BackupImportItem.Kind) -> [(String, String)] {
            let normalize = kind == .fileExtension ? AssociationKey.fileExtension : AssociationKey.scheme
            let groups = Dictionary(grouping: source.keys) { normalize($0) ?? $0 }
            var valid: [(String, String)] = []
            for key in groups.keys.sorted() {
                let ids = Set((groups[key] ?? []).compactMap { source[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) })
                if let id = ids.first, ids.count == 1, !id.isEmpty, normalize(key) == key {
                    valid.append((key, id))
                } else {
                    let message = ids.count > 1 ? "同一名称指定了多个目标，请修正备份" : "名称或目标无效"
                    items.append(BackupImportItem(
                        id: "invalid:\(kind.rawValue):\(key)", kind: kind, key: key, utiIdentifier: nil,
                        currentApp: nil, targetApp: nil, targetBundleID: ids.sorted().joined(separator: " / "),
                        status: .invalidEntry, isSelected: false, outcome: .unavailable(message)
                    ))
                }
            }
            return valid
        }

        let files = entries(backup.extensions, kind: .fileExtension)
        for (ext, id) in files {
            guard let type = backend.resolveUTType(forExtension: ext) else { continue }
            fileTypes[ext] = type
            targets[type.identifier, default: [:]][id, default: []].append(ext)
        }

        let managed = Dictionary(grouping: bindings, by: \.utiIdentifier)
        var currentApps: [String: AppInfo] = [:]
        for uti in targets.keys.sorted() {
            guard let group = targets[uti], let ext = group.values.first?.first, let type = fileTypes[ext] else { continue }
            let current = backend.defaultApp(for: type)
            currentApps[uti] = current
            let siblings = (managed[uti] ?? []).map(\.id)
            affected[uti] = Set(siblings + group.values.flatMap { $0 }).sorted()
            if group.count > 1 {
                let options = group.keys.sorted().map { id in
                    BackupConflictOption(bundleID: id, app: app(id), extensions: group[id] ?? [])
                }
                conflicts.append(BackupUTIConflictGroup(
                    utType: type, utiIdentifier: uti, currentApp: current, options: options
                ))
            }
        }

        func append(_ key: String, id: String, kind: BackupImportItem.Kind, current: AppInfo?, uti: String?) {
            let target = app(id)
            let status: BackupImportItem.Status
            let outcome: BackupItemOutcome
            if kind == .fileExtension && uti == nil {
                status = .unregisteredType
                outcome = .unavailable("系统未注册该扩展名的 UTI")
            } else if let uti, (targets[uti]?.count ?? 0) > 1 {
                status = .sharedUTIConflict
                outcome = .pending
            } else if let target {
                let matched = current?.bundleID == target.bundleID
                status = matched ? .alreadyMatched : .willChange
                outcome = matched ? .alreadyMatched(target) : .pending
            } else {
                status = .appNotInstalled
                outcome = .unavailable("目标应用未安装 (\(id))")
            }
            items.append(BackupImportItem(
                id: (kind == .fileExtension ? "ext:" : "url:") + key, kind: kind, key: key,
                utiIdentifier: uti, currentApp: current, targetApp: target, targetBundleID: id,
                status: status, isSelected: status == .willChange, outcome: outcome
            ))
        }

        for (ext, id) in files {
            let uti = fileTypes[ext]?.identifier
            append(ext, id: id, kind: .fileExtension, current: uti.flatMap { currentApps[$0] }, uti: uti)
        }
        for (scheme, id) in entries(backup.urlSchemes, kind: .urlScheme) {
            let current = backend.defaultApp(forURLScheme: scheme, sampleURL: sampleURL(for: scheme))
            append(scheme, id: id, kind: .urlScheme, current: current, uti: nil)
        }
        return BackupImportPlan(
            sourceURL: sourceURL, exportedAt: backup.exportedAt, items: items,
            conflictGroups: conflicts, affectedExtensionsByUTI: affected
        )
    }

    @discardableResult
    public func applyImportPlan(_ inputPlan: BackupImportPlan) async -> BackupApplyReport {
        var plan = inputPlan
        let blocked = isMutating || isLoading
        var groups: [String: [Int]] = [:]
        var order: [String] = []
        for (index, item) in plan.items.enumerated() {
            guard item.status == .willChange || item.status == .sharedUTIConflict else { continue }
            let key = item.utiIdentifier.map { "uti:\($0)" } ?? item.id
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(index)
        }

        struct Operation {
            let indices: [Int]
            let target: AppInfo
        }
        var operations: [Operation] = []
        for key in order {
            guard let indices = groups[key], let first = indices.first else { continue }
            let item = plan.items[first]
            let target: AppInfo?
            if item.status == .sharedUTIConflict {
                let conflict = plan.conflictGroups.first { $0.utiIdentifier == item.utiIdentifier }
                target = conflict?.chosenApp
            } else {
                // Programmatic callers can still supply a partially selected group. Fail closed.
                target = indices.allSatisfy { plan.items[$0].isSelected } ? item.targetApp : nil
            }
            if let target, !blocked {
                operations.append(Operation(indices: indices, target: target))
            } else {
                let reason = blocked ? "正在刷新或更改关联，请稍后重试" :
                    (item.status == .sharedUTIConflict ? "未选择可用的统一目标" : "未勾选整组")
                for i in indices { plan.items[i].outcome = .skipped(reason) }
            }
        }

        let affectedCount = operations.reduce(0) { count, operation in
            guard let uti = plan.items[operation.indices[0]].utiIdentifier else { return count + 1 }
            return count + (plan.affectedExtensionsByUTI[uti]?.count ?? operation.indices.count)
        }
        var changed = 0, matched = 0, cancelled = 0, notApplied = 0, failed = 0
        let aliases = currentAliases()
        var utis = Set<String>(), refreshExts = Set<String>(), schemes = Set<String>()
        var trackExtensions: [String] = [], trackSchemes: [String] = []
        defer { if !operations.isEmpty { batchProgress = nil } }

        for (index, operation) in operations.enumerated() {
            let indices = operation.indices
            let item = plan.items[indices[0]]
            let keys = indices.map { plan.items[$0].key }
            batchProgress = BatchProgress(
                title: "正在恢复 \(item.displayKey)", completedGroups: index, totalGroups: operations.count,
                affectedSuffixCount: affectedCount
            )
            let result: AssociationMutationResult
            if let uti = item.utiIdentifier {
                utis.insert(uti)
                let affected = plan.affectedExtensionsByUTI[uti] ?? keys
                refreshExts.formUnion(affected.filter { !$0.isEmpty })
                refreshExts.formUnion(keys.filter { !$0.isEmpty })
                refreshExts.formUnion(aliases[uti] ?? [])
                guard let type = backend.resolveUTType(forExtension: item.key), type.identifier == uti,
                      Set(keys).isSubset(of: affected) else {
                    failed += 1
                    for i in indices { plan.items[i].outcome = .failed("类型已变化或不可用，请重新预览") }
                    continue
                }
                result = await executeUTIMutation(
                    targetApp: operation.target, utType: type,
                    displayLabel: affected.map { ".\($0)" }.joined(separator: " / "),
                    affectedExtensions: affected, expectedCurrent: .matching(item.currentApp?.bundleID), aliases: aliases
                )
                if result.status.isConfirmedEffective { trackExtensions += keys }
                recordChange(result, primaryExtension: item.key)
            } else {
                schemes.formUnion(relatedSchemes(for: item.key))
                result = await executeURLSchemeMutation(
                    targetApp: operation.target, scheme: item.key, sampleURL: sampleURL(for: item.key),
                    expectedCurrent: .matching(item.currentApp?.bundleID)
                )
                if result.status.isConfirmedEffective { trackSchemes.append(item.key) }
                recordChange(result)
            }

            let outcome: BackupItemOutcome
            switch result.status {
            case .changed:
                changed += 1
                outcome = .changed(operation.target)
            case .alreadyMatched:
                matched += 1
                outcome = .alreadyMatched(operation.target)
            case .cancelled:
                cancelled += 1
                outcome = .cancelled
            case .notApplied:
                notApplied += 1
                outcome = .notApplied
            case .failed(let message):
                failed += 1
                outcome = .failed(message)
            }
            for i in indices { plan.items[i].outcome = outcome }
        }

        refresh(utis: utis, extensions: refreshExts, schemes: schemes, trackExtensions: trackExtensions, trackSchemes: trackSchemes)
        let skipped = plan.items.filter {
            if case .skipped = $0.outcome { return true }
            return false
        }.count
        let report = BackupApplyReport(
            updatedPlan: plan, attemptedOperations: operations.count, changedOperations: changed,
            alreadyMatchedOperations: matched, cancelledOperations: cancelled, notAppliedOperations: notApplied,
            failedOperations: failed, skippedCount: skipped
        )
        showToast(report.toastStyle, report.summaryText)
        return report
    }
}
