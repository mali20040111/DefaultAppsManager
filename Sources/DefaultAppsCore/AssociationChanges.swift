import AppKit
import Foundation
import UniformTypeIdentifiers

extension LaunchServicesStore {
    // MARK: - Unified Read-Write-Verify Mutation Core

    enum ExpectedDefault {
        case any
        case matching(String?)
    }

    private func mutate(
        targetApp: AppInfo, key: String, label: String, extensions: [String],
        expectedCurrent: ExpectedDefault, read: () -> AppInfo?, write: () async throws -> Void
    ) async -> AssociationMutationResult {
        let before = read()
        func result(_ status: AssociationMutationStatus, _ current: AppInfo?) -> AssociationMutationResult {
            AssociationMutationResult(
                id: extensions.isEmpty ? "url:\(key)" : key, displayLabel: label, utiOrScheme: key,
                affectedExtensions: extensions, previousApp: before, targetApp: targetApp,
                readbackApp: current, status: status
            )
        }

        // Validate every alias, including unselected collateral types, immediately before writing.
        for ext in extensions where !ext.isEmpty {
            guard backend.resolveUTType(forExtension: ext)?.identifier == key else {
                return result(.failed(".\(ext) 的类型已变化或不可用，请刷新后重试"), before)
            }
        }
        if before?.bundleID == targetApp.bundleID { return result(.alreadyMatched, before) }
        if case .matching(let id) = expectedCurrent, before?.bundleID != id {
            return result(.failed("默认应用已被其他操作修改，请先检查当前关联"), before)
        }
        do {
            try await write()
            let current = read()
            return result(current?.bundleID == targetApp.bundleID ? .changed : .notApplied, current)
        } catch {
            let failure = SystemLaunchServicesBackend.classify(error)
            return result(failure == .userCancelled ? .cancelled : .failed(failure.localizedDescription), read())
        }
    }

    // Include aliases that moved into a selected group since the impact preview.
    func currentAliases() -> [String: Set<String>] {
        var aliases = [String: Set<String>]()
        for binding in bindings {
            if let type = backend.resolveUTType(forExtension: binding.id) {
                aliases[type.identifier, default: []].insert(binding.id)
            }
        }
        return aliases
    }

    func executeUTIMutation(
        targetApp: AppInfo, utType: UTType, displayLabel: String,
        affectedExtensions: [String], expectedCurrent: ExpectedDefault = .any,
        aliases: [String: Set<String>]? = nil
    ) async -> AssociationMutationResult {
        let current = (aliases ?? currentAliases())[utType.identifier] ?? []
        guard current.isSubset(of: affectedExtensions) else {
            let app = backend.defaultApp(for: utType)
            return AssociationMutationResult(
                id: utType.identifier, displayLabel: displayLabel, utiOrScheme: utType.identifier,
                affectedExtensions: affectedExtensions, previousApp: app, targetApp: targetApp,
                readbackApp: app, status: .failed("共享同一类型的后缀已变化，请刷新后重试")
            )
        }
        return await mutate(
            targetApp: targetApp, key: utType.identifier, label: displayLabel, extensions: affectedExtensions,
            expectedCurrent: expectedCurrent, read: { backend.defaultApp(for: utType) },
            write: { try await backend.setDefaultApplication(targetApp, for: utType) }
        )
    }

    func executeURLSchemeMutation(
        targetApp: AppInfo, scheme: String, sampleURL: String, expectedCurrent: ExpectedDefault = .any
    ) async -> AssociationMutationResult {
        await mutate(
            targetApp: targetApp, key: scheme, label: "\(scheme)://", extensions: [],
            expectedCurrent: expectedCurrent,
            read: { backend.defaultApp(forURLScheme: scheme, sampleURL: sampleURL) },
            write: { try await backend.setDefaultApplication(targetApp, forURLScheme: scheme) }
        )
    }

    func relatedSchemes(for scheme: String) -> Set<String> {
        scheme == "https" || scheme == "http" ? ["https", "http"] : [scheme]
    }

    private func busyResult(_ app: AppInfo, key: String, extensions: [String] = []) -> AssociationMutationResult {
        let reason = "正在更改其他关联，请稍后重试"
        showToast(.warning, reason)
        return AssociationMutationResult(
            id: extensions.isEmpty ? "url:\(key)" : key, displayLabel: key, utiOrScheme: key,
            affectedExtensions: extensions, previousApp: nil, targetApp: app,
            readbackApp: nil, status: .failed(reason)
        )
    }

    @discardableResult
    func recordChange(_ result: AssociationMutationResult, primaryExtension: String? = nil) -> UUID? {
        guard result.status == .changed, let previous = result.previousApp else { return nil }
        let item = ChangeHistoryItem(
            kind: primaryExtension.map { .fileExtension(ext: $0, uti: result.utiOrScheme) }
                ?? .urlScheme(scheme: result.utiOrScheme),
            displayLabel: result.displayLabel, previousApp: previous, newApp: result.targetApp
        )
        changeHistory.insert(item, at: 0)
        return item.id
    }

    // MARK: - Single Item Updates

    @discardableResult
    public func setDefaultApp(
        _ app: AppInfo,
        for binding: ExtensionBinding,
        recordHistory: Bool = true
    ) async -> AssociationMutationResult {
        guard let utType = binding.utType else {
            let res = AssociationMutationResult(
                id: "unregistered:\(binding.spec.ext)",
                displayLabel: ".\(binding.spec.ext)",
                utiOrScheme: binding.utiIdentifier,
                affectedExtensions: [binding.spec.ext],
                previousApp: nil,
                targetApp: app,
                readbackApp: nil,
                status: .failed("系统未注册此扩展名的 UTI")
            )
            showToast(.error, "无法修改 .\(binding.spec.ext)：系统未注册此扩展名的 UTI")
            return res
        }

        guard !isMutating else {
            return busyResult(app, key: utType.identifier, extensions: [binding.spec.ext])
        }
        busyKey = binding.spec.ext.isEmpty ? "uti:\(utType.identifier)" : "ext:\(binding.spec.ext)"
        defer { busyKey = nil }

        let allAffected = allExtensionsSharing(utiIdentifier: utType.identifier)
        let label = binding.spec.ext.isEmpty ? utType.identifier : ".\(binding.spec.ext)"
        let affected = [binding.spec.ext] + allAffected.filter { $0 != binding.spec.ext }
        let aliases = currentAliases()
        let result = await executeUTIMutation(
            targetApp: app,
            utType: utType,
            displayLabel: label,
            affectedExtensions: affected,
            aliases: aliases
        )

        let refreshExts = Set(affected.filter { !$0.isEmpty }).union(aliases[utType.identifier] ?? [])
        refresh(utis: [utType.identifier], extensions: refreshExts)

        switch result.status {
        case .changed:
            let historyID = recordHistory ? recordChange(result, primaryExtension: binding.spec.ext) : nil
            let siblings = affected.filter { $0 != binding.spec.ext }
            let siblingNote = siblings.isEmpty ? "" : "（同步更新 \(siblings.map { ".\($0)" }.joined(separator: "、"))）"
            showToast(.success, "已将 \(label) 默认应用改为 \(app.name)\(siblingNote)", undoHistoryID: historyID)
        case .alreadyMatched:
            showToast(.info, "\(label) 默认已经是 \(app.name)")
        case .cancelled:
            showToast(.warning, "已取消更改 \(label)")
        case .notApplied:
            showToast(.warning, "\(label) 修改未生效（系统回读仍为 \(result.readbackApp?.name ?? "未设置")）")
        case .failed(let message):
            showToast(.error, "修改 \(label) 失败：\(message)")
        }

        return result
    }

    @discardableResult
    public func setDefaultApp(
        _ app: AppInfo,
        forDropped inspection: DroppedFileInspection
    ) async -> AssociationMutationResult {
        if let existing = bindings.first(where: { $0.spec.ext == inspection.ext }) {
            return await setDefaultApp(app, for: existing)
        }
        guard let utType = inspection.utType else {
            let res = AssociationMutationResult(
                id: "unregistered:\(inspection.ext)",
                displayLabel: ".\(inspection.ext)",
                utiOrScheme: inspection.utiIdentifier,
                affectedExtensions: [inspection.ext],
                previousApp: nil,
                targetApp: app,
                readbackApp: nil,
                status: .failed("系统未注册此扩展名的 UTI")
            )
            showToast(.error, "无法修改 .\(inspection.ext)：系统未注册此扩展名的 UTI")
            return res
        }
        let tempBinding = ExtensionBinding(
            spec: ExtensionSpec(ext: inspection.ext, description: "临时检查后缀", category: .custom),
            utType: utType,
            utiIdentifier: inspection.utiIdentifier,
            preferredMIMEType: utType.preferredMIMEType,
            supertypes: [],
            isDynamicUTI: utType.isDynamic,
            currentApp: inspection.globalDefaultApp,
            candidateApps: inspection.candidateApps
        )
        return await setDefaultApp(app, for: tempBinding)
    }

    @discardableResult
    public func setDefaultApp(
        _ app: AppInfo,
        for schemeBinding: URLSchemeBinding,
        recordHistory: Bool = true
    ) async -> AssociationMutationResult {
        guard !isMutating else { return busyResult(app, key: schemeBinding.spec.scheme) }
        busyKey = "url:\(schemeBinding.spec.scheme)"
        defer { busyKey = nil }

        let result = await executeURLSchemeMutation(
            targetApp: app,
            scheme: schemeBinding.spec.scheme,
            sampleURL: schemeBinding.spec.sampleURL
        )

        refresh(schemes: relatedSchemes(for: schemeBinding.spec.scheme))

        switch result.status {
        case .changed:
            let historyID = recordHistory ? recordChange(result) : nil
            showToast(.success, "已将 \(schemeBinding.spec.scheme):// 默认应用改为 \(app.name)", undoHistoryID: historyID)
        case .alreadyMatched:
            showToast(.info, "\(schemeBinding.spec.scheme):// 默认已经是 \(app.name)")
        case .cancelled:
            showToast(.warning, "已取消更改 \(schemeBinding.spec.scheme)://")
        case .notApplied:
            showToast(.warning, "\(schemeBinding.spec.scheme):// 修改未生效（系统回读仍为 \(result.readbackApp?.name ?? "未设置")）")
        case .failed(let message):
            showToast(.error, "修改 \(schemeBinding.spec.scheme):// 失败：\(message)")
        }

        return result
    }

    @discardableResult
    public func setWebBrowser(_ app: AppInfo) async -> [AssociationMutationResult] {
        guard !isMutating else { return [busyResult(app, key: "https")] }
        busyKey = "web"
        defer { busyKey = nil }
        var results: [AssociationMutationResult] = []
        for scheme in ["https", "http"] {
            let result = await executeURLSchemeMutation(
                targetApp: app, scheme: scheme, sampleURL: sampleURL(for: scheme)
            )
            results.append(result)
            recordChange(result)
            // Do not prompt again after cancellation or an unsuccessful first write.
            if !result.status.isConfirmedEffective { break }
        }
        refresh(schemes: ["https", "http"])
        let rows = ["https", "http"].map { scheme in
            let status = results.first { $0.utiOrScheme == scheme }?.status.shortLabel ?? "未执行"
            let name = urlSchemeBindings.first { $0.id == scheme }?.currentApp?.name ?? "未设置"
            return "\(scheme.uppercased()) \(status)（\(name)）"
        }
        let confirmed = results.count == 2 && results.allSatisfy { $0.status.isConfirmedEffective }
        showToast(confirmed ? .success : .warning, rows.joined(separator: "，"))
        return results
    }

    // MARK: - Batch Impact Planning & Execution

    public func buildBatchImpactPlan(
        targetApp: AppInfo,
        for requestedBindings: [ExtensionBinding],
        title: String
    ) -> BatchImpactPlan {
        let requestedExtSet = Set(requestedBindings.map(\.spec.ext))
        var groupsByUTI: [String: [ExtensionBinding]] = [:]
        var orderedUTIKeys: [String] = []
        var unregistered: [ExtensionBinding] = []

        for binding in requestedBindings {
            if let ut = binding.utType {
                if groupsByUTI[ut.identifier] == nil {
                    orderedUTIKeys.append(ut.identifier)
                }
                groupsByUTI[ut.identifier, default: []].append(binding)
            } else {
                unregistered.append(binding)
            }
        }

        var groups: [BatchImpactGroup] = []
        var supportedRequestedCount = 0

        for uti in orderedUTIKeys {
            guard let members = groupsByUTI[uti], let first = members.first, let ut = first.utType else { continue }
            let requestedExts = members.map(\.spec.ext)
            let allSharing = allExtensionsSharing(utiIdentifier: uti)
            let collateralExts = allSharing.filter { !requestedExtSet.contains($0) }
            let current = backend.defaultApp(for: ut) ?? first.currentApp
            let isAlreadyMatched = (current?.bundleID == targetApp.bundleID)
            let isSupported = members.contains { b in
                b.candidateApps.contains(where: { $0.bundleID == targetApp.bundleID })
            }
            if isSupported {
                supportedRequestedCount += requestedExts.count
            }

            groups.append(
                BatchImpactGroup(
                    id: uti,
                    utType: ut,
                    utiIdentifier: uti,
                    requestedExtensions: requestedExts,
                    collateralExtensions: collateralExts,
                    currentApp: current,
                    targetApp: targetApp,
                    isSupportedByTarget: isSupported,
                    isAlreadyMatched: isAlreadyMatched,
                    isSelected: isSupported && !isAlreadyMatched
                )
            )
        }

        for item in unregistered {
            groups.append(
                BatchImpactGroup(
                    id: "unregistered:\(item.spec.ext)",
                    utType: nil,
                    utiIdentifier: item.utiIdentifier,
                    requestedExtensions: [item.spec.ext],
                    collateralExtensions: [],
                    currentApp: nil,
                    targetApp: targetApp,
                    isSupportedByTarget: false,
                    isAlreadyMatched: false,
                    isSelected: false
                )
            )
        }

        return BatchImpactPlan(
            title: title,
            targetApp: targetApp,
            requestedExtensionCount: requestedBindings.count,
            supportedRequestedCount: supportedRequestedCount,
            groups: groups
        )
    }

    @discardableResult
    public func executeBatchPlan(_ plan: BatchImpactPlan) async -> BatchExecutionReport {
        guard !isMutating else {
            showToast(.warning, "正在更改其他关联，请稍后重试")
            return BatchExecutionReport(title: plan.title, targetApp: plan.targetApp, results: [])
        }
        let selected = plan.selectedGroups
        guard !selected.isEmpty else {
            let empty = BatchExecutionReport(title: plan.title, targetApp: plan.targetApp, results: [])
            showToast(.info, "没有可执行的变更项")
            return empty
        }

        let totalSuffixes = selected.reduce(0) { $0 + $1.allAffectedExtensions.count }
        batchProgress = BatchProgress(
            title: plan.title,
            completedGroups: 0,
            totalGroups: selected.count,
            affectedSuffixCount: totalSuffixes
        )
        defer { batchProgress = nil }

        var results: [AssociationMutationResult] = []
        var seenUTIs: Set<String> = []
        var refreshExts: Set<String> = []
        let aliases = currentAliases()

        for (index, group) in selected.enumerated() {
            guard let utType = group.utType else { continue }
            guard seenUTIs.insert(utType.identifier).inserted else { continue }
            refreshExts.formUnion(group.allAffectedExtensions.filter { !$0.isEmpty })
            refreshExts.formUnion(aliases[utType.identifier] ?? [])

            let primaryExt = group.requestedExtensions.first ?? utType.identifier
            batchProgress = BatchProgress(
                title: "\(plan.title) (.\(primaryExt))",
                completedGroups: index,
                totalGroups: selected.count,
                affectedSuffixCount: totalSuffixes
            )

            let result = await executeUTIMutation(
                targetApp: plan.targetApp,
                utType: utType,
                displayLabel: group.allAffectedExtensions.map { ".\($0)" }.joined(separator: " / "),
                affectedExtensions: group.allAffectedExtensions,
                expectedCurrent: .matching(group.currentApp?.bundleID), aliases: aliases
            )
            results.append(result)

            recordChange(result, primaryExtension: primaryExt)
        }
        refresh(utis: seenUTIs, extensions: refreshExts)

        batchProgress = BatchProgress(
            title: plan.title,
            completedGroups: selected.count,
            totalGroups: selected.count,
            affectedSuffixCount: totalSuffixes
        )

        let report = BatchExecutionReport(title: plan.title, targetApp: plan.targetApp, results: results)
        showToast(report.toastStyle, report.summaryText)
        return report
    }

    /// Convenience direct batch runner (used by tests or programmatic callers).
    @discardableResult
    public func setDefaultAppBatch(
        _ app: AppInfo,
        for targets: [ExtensionBinding],
        title: String,
        includeUnsupported: Bool = true
    ) async -> BatchExecutionReport {
        var plan = buildBatchImpactPlan(targetApp: app, for: targets, title: title)
        if includeUnsupported {
            for idx in plan.groups.indices where plan.groups[idx].isActionable {
                plan.groups[idx].isSelected = true
            }
        }
        return await executeBatchPlan(plan)
    }

    // MARK: - Undo / History (Verified Read-Back Before Removing)

    @discardableResult
    public func undoChange(id: UUID) async -> AssociationMutationResult? {
        guard let item = changeHistory.first(where: { $0.id == id }) else {
            return nil
        }
        return await undoChange(item)
    }

    @discardableResult
    public func undoChange(_ item: ChangeHistoryItem) async -> AssociationMutationResult? {
        guard changeHistory.contains(where: { $0.id == item.id }) else { return nil }
        guard !isMutating else {
            showToast(.warning, "正在更改其他关联，请稍后重试")
            return nil
        }
        guard let previous = item.previousApp else {
            showToast(.warning, "无法撤销 \(item.displayLabel)：缺少原默认应用记录")
            return nil
        }

        let result: AssociationMutationResult
        switch item.kind {
        case .fileExtension(let ext, let uti):
            // Extensionless files are identified by their content type alone.
            let currentType = ext.isEmpty ? UTType(uti) : backend.resolveUTType(forExtension: ext)
            guard let utType = currentType, utType.identifier == uti else {
                showToast(.warning, "\(item.displayLabel) 的类型已变化或不可用，撤销记录已保留")
                refresh(utis: [uti], extensions: ext.isEmpty ? [] : [ext])
                return nil
            }
            busyKey = ext.isEmpty ? "uti:\(uti)" : "ext:\(ext)"
            defer { busyKey = nil }
            let affected = allExtensionsSharing(utiIdentifier: utType.identifier)
            let aliases = currentAliases()
            result = await executeUTIMutation(
                targetApp: previous,
                utType: utType,
                displayLabel: item.displayLabel,
                affectedExtensions: [ext] + affected.filter { $0 != ext },
                expectedCurrent: .matching(item.newApp.bundleID),
                aliases: aliases
            )
            let refreshExts = Set(([ext] + affected).filter { !$0.isEmpty }).union(aliases[uti] ?? [])
            refresh(utis: [uti], extensions: refreshExts)

        case .urlScheme(let scheme):
            busyKey = "url:\(scheme)"
            defer { busyKey = nil }
            result = await executeURLSchemeMutation(
                targetApp: previous,
                scheme: scheme,
                sampleURL: sampleURL(for: scheme),
                expectedCurrent: .matching(item.newApp.bundleID)
            )
            refresh(schemes: relatedSchemes(for: scheme))
        }

        if result.status.isConfirmedEffective {
            changeHistory.removeAll { $0.id == item.id }
            showToast(.success, "已撤销 \(item.displayLabel)，恢复为 \(previous.name)")
        } else {
            switch result.status {
            case .cancelled:
                showToast(.warning, "已取消撤销 \(item.displayLabel)，记录已保留可重试")
            case .notApplied:
                showToast(.warning, "撤销 \(item.displayLabel) 未生效（回读仍为 \(result.readbackApp?.name ?? "未设置")），记录已保留")
            case .failed(let msg):
                showToast(.error, "撤销 \(item.displayLabel) 失败：\(msg)，记录已保留")
            case .changed, .alreadyMatched:
                break
            }
        }

        return result
    }

    public func clearHistory() {
        guard !isMutating else { return }
        changeHistory.removeAll()
    }
}
