import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
public final class LaunchServicesStore: ObservableObject {
    @Published public var bindings: [ExtensionBinding] = []
    @Published public var urlSchemeBindings: [URLSchemeBinding] = []
    @Published public var installedApps: [AppInfo] = []
    @Published public var customExtensions: [String] = []
    @Published public var customURLSchemes: [String] = []
    @Published public var cachedAppSummaries: [AppSummary] = []
    @Published public var sharedExtensionsByUTI: [String: [String]] = [:]

    @Published public var isLoading = false
    @Published public var busyKey: String? = nil
    @Published public var batchProgress: BatchProgress? = nil
    @Published public var toast: ToastMessage? = nil
    @Published public var droppedInspection: DroppedFileInspection? = nil
    @Published public var changeHistory: [ChangeHistoryItem] = []

    public let backend: any LaunchServicesBackend
    private let defaults: UserDefaults
    private let extensionCatalog: [ExtensionSpec]
    private let urlSchemeCatalog: [URLSchemeSpec]

    private let customExtsKey = "DefaultAppsManager.customExtensions"
    private let customSchemesKey = "DefaultAppsManager.customURLSchemes"
    private var iconCache: [String: NSImage] = [:]
    private var fileIconCache: [String: NSImage] = [:]
    private var menuIconCache: [String: NSImage] = [:]
    private var toastDismissTask: Task<Void, Never>?
    private var reloadGeneration = 0

    public struct AppSummary: Identifiable, Hashable, Sendable {
        public let app: AppInfo
        public let ownedCount: Int
        public let supportedCount: Int

        public var id: String { app.bundleID }

        public init(app: AppInfo, ownedCount: Int, supportedCount: Int) {
            self.app = app
            self.ownedCount = ownedCount
            self.supportedCount = supportedCount
        }
    }

    public init(
        backend: any LaunchServicesBackend = SystemLaunchServicesBackend(),
        defaults: UserDefaults = .standard,
        extensionCatalog: [ExtensionSpec] = BuiltinCatalog.extensions,
        urlSchemeCatalog: [URLSchemeSpec] = BuiltinCatalog.urlSchemes,
        loadImmediately: Bool = true
    ) {
        self.backend = backend
        self.defaults = defaults
        self.extensionCatalog = extensionCatalog
        self.urlSchemeCatalog = urlSchemeCatalog

        if let savedExts = defaults.stringArray(forKey: customExtsKey) {
            customExtensions = savedExts
        }
        if let savedSchemes = defaults.stringArray(forKey: customSchemesKey) {
            customURLSchemes = savedSchemes
        }

        if loadImmediately {
            reloadAllAsync(showDoneToast: false)
        }
    }

    /// Synchronous reload helper primarily for deterministic unit tests.
    public func reloadSync() {
        let extSpecs = currentExtensionSpecs()
        let schemeSpecs = currentURLSchemeSpecs()
        let apps = backend.scanInstalledApps()
        let newBindings = extSpecs.map { Self.buildBinding(for: $0, backend: backend) }
        let newSchemes = schemeSpecs.map { Self.buildURLSchemeBinding(for: $0, backend: backend) }
        installedApps = apps
        bindings = newBindings
        urlSchemeBindings = newSchemes
        rebuildDerivedCaches()
        applyDemoMixedStateOverlayIfNeeded()
    }

    // MARK: - Reload (Async, non-blocking)

    public func reloadAllAsync(showDoneToast: Bool = false) {
        reloadGeneration += 1
        let gen = reloadGeneration
        let extSpecs = currentExtensionSpecs()
        let schemeSpecs = currentURLSchemeSpecs()
        let backendRef = self.backend
        isLoading = true

        Task.detached(priority: .userInitiated) {
            let apps = backendRef.scanInstalledApps()
            let newBindings = extSpecs.map { Self.buildBinding(for: $0, backend: backendRef) }
            let newSchemes = schemeSpecs.map { Self.buildURLSchemeBinding(for: $0, backend: backendRef) }
            let summaries = Self.computeAppSummaries(installedApps: apps, bindings: newBindings)
            let sharedMap = Self.computeSharedUTIs(bindings: newBindings)

            await MainActor.run { [weak self] in
                guard let self, self.reloadGeneration == gen else { return }
                self.installedApps = apps
                self.bindings = newBindings
                self.urlSchemeBindings = newSchemes
                self.cachedAppSummaries = summaries
                self.sharedExtensionsByUTI = sharedMap
                self.applyDemoMixedStateOverlayIfNeeded()
                self.isLoading = false

                if let currentDrop = self.droppedInspection {
                    self.inspectDroppedFile(url: currentDrop.fileURL, autoAddExtension: false)
                }
                if showDoneToast {
                    self.showToast(.info, "已从系统刷新 \(newBindings.count) 项文件类型与 \(newSchemes.count) 项链接协议")
                }
            }
        }
    }

    private var isMixedStateDemoEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("--demo-mixed-state")
    }

    private func applyDemoMixedStateOverlayIfNeeded() {
        guard isMixedStateDemoEnabled else { return }
        let appA = installedApps.first(where: { $0.name.localizedCaseInsensitiveContains("IINA") })
            ?? installedApps.first
            ?? AppInfo(url: URL(fileURLWithPath: "/Applications/IINA.app"), bundleID: "com.colliderli.iina", name: "IINA", version: "1.3.5")
        let appB = installedApps.first(where: { $0.name.localizedCaseInsensitiveContains("QuickTime") || $0.bundleID.contains("QuickTime") })
            ?? installedApps.dropFirst().first
            ?? AppInfo(url: URL(fileURLWithPath: "/System/Applications/QuickTime Player.app"), bundleID: "com.apple.QuickTimePlayerX", name: "QuickTime Player", version: "10.5")
        let appC = installedApps.first(where: { $0.name.localizedCaseInsensitiveContains("Safari") })
            ?? AppInfo(url: URL(fileURLWithPath: "/Applications/Safari.app"), bundleID: "com.apple.Safari", name: "Safari 浏览器", version: "18.0")
        let appD = installedApps.first(where: { $0.name.localizedCaseInsensitiveContains("Chrome") })
            ?? AppInfo(url: URL(fileURLWithPath: "/Applications/Google Chrome.app"), bundleID: "com.google.Chrome", name: "Google Chrome", version: "130.0")

        var videoIdx = 0
        bindings = bindings.map { b in
            guard b.spec.category == .video else { return b }
            defer { videoIdx += 1 }
            let assigned = videoIdx < 6 ? appA : appB
            var cands = b.candidateApps
            if !cands.contains(where: { $0.bundleID == appA.bundleID }) { cands.append(appA) }
            if !cands.contains(where: { $0.bundleID == appB.bundleID }) { cands.append(appB) }
            return ExtensionBinding(
                spec: b.spec,
                utType: b.utType,
                utiIdentifier: b.utiIdentifier,
                preferredMIMEType: b.preferredMIMEType,
                supertypes: b.supertypes,
                isDynamicUTI: b.isDynamicUTI,
                currentApp: assigned,
                candidateApps: cands
            )
        }

        urlSchemeBindings = urlSchemeBindings.map { item in
            if item.spec.scheme == "https" {
                return URLSchemeBinding(
                    spec: item.spec,
                    currentApp: appD,
                    candidateApps: SystemLaunchServicesBackend.deduplicateApps(item.candidateApps + [appD, appC], prioritizing: appD)
                )
            } else if item.spec.scheme == "http" {
                return URLSchemeBinding(
                    spec: item.spec,
                    currentApp: appC,
                    candidateApps: SystemLaunchServicesBackend.deduplicateApps(item.candidateApps + [appD, appC], prioritizing: appC)
                )
            }
            return item
        }
        rebuildDerivedCaches()
    }

    private func currentExtensionSpecs() -> [ExtensionSpec] {
        let builtinSet = Set(extensionCatalog.map(\.ext))
        var specs = extensionCatalog
        for ext in customExtensions where !builtinSet.contains(ext) {
            specs.append(ExtensionSpec(ext: ext, description: "自定义扩展名", category: .custom))
        }
        return specs
    }

    private func currentURLSchemeSpecs() -> [URLSchemeSpec] {
        let builtinSet = Set(urlSchemeCatalog.map(\.scheme))
        var specs = urlSchemeCatalog
        for scheme in customURLSchemes where !builtinSet.contains(scheme) {
            specs.append(
                URLSchemeSpec(
                    scheme: scheme,
                    description: "自定义链接协议",
                    sampleURL: "\(scheme)://example",
                    category: .custom
                )
            )
        }
        return specs
    }

    private func refreshBindings(matchingUTI utiIdentifier: String) {
        var updated = bindings
        for idx in updated.indices where updated[idx].utiIdentifier == utiIdentifier {
            updated[idx] = Self.buildBinding(for: updated[idx].spec, backend: backend)
        }
        bindings = updated
        rebuildDerivedCaches()
    }

    private func refreshSingleURLScheme(_ scheme: String) {
        var updated = urlSchemeBindings
        if let idx = updated.firstIndex(where: { $0.spec.scheme == scheme }) {
            updated[idx] = Self.buildURLSchemeBinding(for: updated[idx].spec, backend: backend)
            urlSchemeBindings = updated
        }
    }

    private func rebuildDerivedCaches() {
        cachedAppSummaries = Self.computeAppSummaries(installedApps: installedApps, bindings: bindings)
        sharedExtensionsByUTI = Self.computeSharedUTIs(bindings: bindings)
    }

    // MARK: - Nonisolated Builders

    private nonisolated static func buildBinding(for spec: ExtensionSpec, backend: any LaunchServicesBackend) -> ExtensionBinding {
        guard let utType = backend.resolveUTType(forExtension: spec.ext) else {
            return ExtensionBinding(
                spec: spec,
                utType: nil,
                utiIdentifier: "未注册 UTI",
                preferredMIMEType: nil,
                supertypes: [],
                isDynamicUTI: false,
                currentApp: nil,
                candidateApps: []
            )
        }
        let current = backend.defaultApp(for: utType)
        let candidates = backend.candidateApps(for: utType)
        let supertypes = utType.supertypes
            .map(\.identifier)
            .filter { $0 != utType.identifier }
            .sorted()

        return ExtensionBinding(
            spec: spec,
            utType: utType,
            utiIdentifier: utType.identifier,
            preferredMIMEType: utType.preferredMIMEType,
            supertypes: supertypes,
            isDynamicUTI: utType.isDynamic,
            currentApp: current,
            candidateApps: candidates
        )
    }

    private nonisolated static func buildURLSchemeBinding(for spec: URLSchemeSpec, backend: any LaunchServicesBackend) -> URLSchemeBinding {
        let current = backend.defaultApp(forURLScheme: spec.scheme, sampleURL: spec.sampleURL)
        let candidates = backend.candidateApps(forURLScheme: spec.scheme, sampleURL: spec.sampleURL)
        return URLSchemeBinding(spec: spec, currentApp: current, candidateApps: candidates)
    }

    private nonisolated static func computeSharedUTIs(bindings: [ExtensionBinding]) -> [String: [String]] {
        var map: [String: [String]] = [:]
        for b in bindings where b.utType != nil {
            map[b.utiIdentifier, default: []].append(b.spec.ext)
        }
        return map.filter { $0.value.count > 1 }
    }

    private nonisolated static func computeAppSummaries(installedApps: [AppInfo], bindings: [ExtensionBinding]) -> [AppSummary] {
        var ownedMap: [String: Int] = [:]
        var supportedMap: [String: Int] = [:]
        var appByID: [String: AppInfo] = [:]

        for app in installedApps {
            appByID[app.bundleID] = app
        }
        for b in bindings {
            if let cur = b.currentApp {
                ownedMap[cur.bundleID, default: 0] += 1
                appByID[cur.bundleID] = appByID[cur.bundleID] ?? cur
            }
            for cand in b.candidateApps {
                supportedMap[cand.bundleID, default: 0] += 1
                appByID[cand.bundleID] = appByID[cand.bundleID] ?? cand
            }
        }

        return appByID.values
            .map { app in
                AppSummary(
                    app: app,
                    ownedCount: ownedMap[app.bundleID, default: 0],
                    supportedCount: supportedMap[app.bundleID, default: 0]
                )
            }
            .filter { $0.ownedCount > 0 || $0.supportedCount > 0 }
            .sorted { lhs, rhs in
                if lhs.ownedCount != rhs.ownedCount {
                    return lhs.ownedCount > rhs.ownedCount
                }
                if lhs.supportedCount != rhs.supportedCount {
                    return lhs.supportedCount > rhs.supportedCount
                }
                return lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name) == .orderedAscending
            }
    }

    // MARK: - Icons (Retina-sharp)

    public func appIcon(for app: AppInfo) -> NSImage {
        let path = app.url.path
        if let cached = iconCache[path] {
            return cached
        }
        let icon = NSWorkspace.shared.icon(forFile: path)
        iconCache[path] = icon
        return icon
    }

    public func fileTypeIcon(for utType: UTType?) -> NSImage {
        let key = utType?.identifier ?? "__generic_doc__"
        if let cached = fileIconCache[key] {
            return cached
        }
        let icon: NSImage
        if let utType {
            icon = NSWorkspace.shared.icon(for: utType)
        } else {
            icon = NSWorkspace.shared.icon(for: .data)
        }
        fileIconCache[key] = icon
        return icon
    }

    public func menuIcon(for app: AppInfo) -> NSImage {
        let path = app.url.path
        if let cached = menuIconCache[path] {
            return cached
        }
        let source = NSWorkspace.shared.icon(forFile: path)
        let targetSize = NSSize(width: 16, height: 16)
        let resized = NSImage(size: targetSize, flipped: false) { rect in
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        menuIconCache[path] = resized
        return resized
    }

    // MARK: - Queries

    public func isExtensionManaged(_ ext: String) -> Bool {
        let cleaned = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return bindings.contains(where: { $0.spec.ext == cleaned })
    }

    public func sharedExtensions(for binding: ExtensionBinding) -> [String] {
        guard let list = sharedExtensionsByUTI[binding.utiIdentifier] else { return [] }
        return list.filter { $0 != binding.spec.ext }
    }

    public func allExtensionsSharing(utiIdentifier: String) -> [String] {
        bindings.filter { $0.utType != nil && $0.utiIdentifier == utiIdentifier }.map(\.spec.ext)
    }

    public func bindingsOwned(by bundleID: String) -> [ExtensionBinding] {
        bindings.filter { $0.currentApp?.bundleID == bundleID }
    }

    public func bindingsSupportedButNotOwned(by bundleID: String) -> [ExtensionBinding] {
        bindings.filter { binding in
            binding.currentApp?.bundleID != bundleID
                && binding.candidateApps.contains(where: { $0.bundleID == bundleID })
        }
    }

    public func recommendedApps(for list: [ExtensionBinding], limit: Int = 8) -> [AppInfo] {
        var counts: [String: Int] = [:]
        var appByID: [String: AppInfo] = [:]
        for b in list {
            for cand in b.candidateApps {
                counts[cand.bundleID, default: 0] += 1
                appByID[cand.bundleID] = appByID[cand.bundleID] ?? cand
            }
        }
        return counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                let ln = appByID[lhs.key]?.name ?? ""
                let rn = appByID[rhs.key]?.name ?? ""
                return ln.localizedCaseInsensitiveCompare(rn) == .orderedAscending
            }
            .prefix(limit)
            .compactMap { appByID[$0.key] }
    }

    // MARK: - Unified Read-Write-Verify Mutation Core

    private func executeUTIMutation(
        targetApp: AppInfo,
        utType: UTType,
        displayLabel: String,
        affectedExtensions: [String]
    ) async -> AssociationMutationResult {
        let beforeApp = backend.defaultApp(for: utType)
        if beforeApp?.bundleID == targetApp.bundleID {
            return AssociationMutationResult(
                id: utType.identifier,
                displayLabel: displayLabel,
                utiOrScheme: utType.identifier,
                affectedExtensions: affectedExtensions,
                previousApp: beforeApp,
                targetApp: targetApp,
                readbackApp: beforeApp,
                status: .alreadyMatched
            )
        }

        do {
            try await backend.setDefaultApplication(targetApp, for: utType)
            let readback = backend.defaultApp(for: utType)
            let status: AssociationMutationStatus = (readback?.bundleID == targetApp.bundleID) ? .changed : .notApplied
            return AssociationMutationResult(
                id: utType.identifier,
                displayLabel: displayLabel,
                utiOrScheme: utType.identifier,
                affectedExtensions: affectedExtensions,
                previousApp: beforeApp,
                targetApp: targetApp,
                readbackApp: readback,
                status: status
            )
        } catch {
            let classified = SystemLaunchServicesBackend.classify(error)
            let readback = backend.defaultApp(for: utType)
            let status: AssociationMutationStatus
            switch classified {
            case .userCancelled:
                status = .cancelled
            case .unregisteredType(let id):
                status = .failed("未注册类型 \(id)")
            case .systemError(let msg):
                status = .failed(msg)
            }
            return AssociationMutationResult(
                id: utType.identifier,
                displayLabel: displayLabel,
                utiOrScheme: utType.identifier,
                affectedExtensions: affectedExtensions,
                previousApp: beforeApp,
                targetApp: targetApp,
                readbackApp: readback,
                status: status
            )
        }
    }

    private func executeURLSchemeMutation(
        targetApp: AppInfo,
        scheme: String,
        sampleURL: String
    ) async -> AssociationMutationResult {
        let beforeApp = backend.defaultApp(forURLScheme: scheme, sampleURL: sampleURL)
        if beforeApp?.bundleID == targetApp.bundleID {
            return AssociationMutationResult(
                id: "url:\(scheme)",
                displayLabel: "\(scheme)://",
                utiOrScheme: scheme,
                affectedExtensions: [],
                previousApp: beforeApp,
                targetApp: targetApp,
                readbackApp: beforeApp,
                status: .alreadyMatched
            )
        }

        do {
            try await backend.setDefaultApplication(targetApp, forURLScheme: scheme)
            let readback = backend.defaultApp(forURLScheme: scheme, sampleURL: sampleURL)
            let status: AssociationMutationStatus = (readback?.bundleID == targetApp.bundleID) ? .changed : .notApplied
            return AssociationMutationResult(
                id: "url:\(scheme)",
                displayLabel: "\(scheme)://",
                utiOrScheme: scheme,
                affectedExtensions: [],
                previousApp: beforeApp,
                targetApp: targetApp,
                readbackApp: readback,
                status: status
            )
        } catch {
            let classified = SystemLaunchServicesBackend.classify(error)
            let readback = backend.defaultApp(forURLScheme: scheme, sampleURL: sampleURL)
            let status: AssociationMutationStatus
            switch classified {
            case .userCancelled:
                status = .cancelled
            case .unregisteredType(let id):
                status = .failed("未注册协议 \(id)")
            case .systemError(let msg):
                status = .failed(msg)
            }
            return AssociationMutationResult(
                id: "url:\(scheme)",
                displayLabel: "\(scheme)://",
                utiOrScheme: scheme,
                affectedExtensions: [],
                previousApp: beforeApp,
                targetApp: targetApp,
                readbackApp: readback,
                status: status
            )
        }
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

        busyKey = "ext:\(binding.spec.ext)"
        defer { busyKey = nil }

        let allAffected = allExtensionsSharing(utiIdentifier: utType.identifier)
        let affected = allAffected.isEmpty ? [binding.spec.ext] : allAffected
        let result = await executeUTIMutation(
            targetApp: app,
            utType: utType,
            displayLabel: ".\(binding.spec.ext)",
            affectedExtensions: affected
        )

        refreshBindings(matchingUTI: utType.identifier)
        if let drop = droppedInspection, drop.utiIdentifier == utType.identifier {
            inspectDroppedFile(url: drop.fileURL, autoAddExtension: false)
        }

        switch result.status {
        case .changed:
            var historyID: UUID? = nil
            if recordHistory, let prev = result.previousApp {
                let item = ChangeHistoryItem(
                    kind: .fileExtension(ext: binding.spec.ext, uti: utType.identifier),
                    displayLabel: ".\(binding.spec.ext)",
                    previousApp: prev,
                    newApp: app
                )
                appendHistory(item)
                historyID = item.id
            }
            let siblings = affected.filter { $0 != binding.spec.ext }
            let siblingNote = siblings.isEmpty ? "" : "（同步更新 \(siblings.map { ".\($0)" }.joined(separator: "、"))）"
            showToast(.success, "已将 .\(binding.spec.ext) 默认应用改为 \(app.name)\(siblingNote)", undoHistoryID: historyID)
        case .alreadyMatched:
            showToast(.info, ".\(binding.spec.ext) 默认已经是 \(app.name)")
        case .cancelled:
            showToast(.warning, "已取消更改 .\(binding.spec.ext)")
        case .notApplied:
            showToast(.warning, ".\(binding.spec.ext) 修改未生效（系统回读仍为 \(result.readbackApp?.name ?? "未设置")）")
        case .failed(let message):
            showToast(.error, "修改 .\(binding.spec.ext) 失败：\(message)")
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
        busyKey = "url:\(schemeBinding.spec.scheme)"
        defer { busyKey = nil }

        let result = await executeURLSchemeMutation(
            targetApp: app,
            scheme: schemeBinding.spec.scheme,
            sampleURL: schemeBinding.spec.sampleURL
        )

        refreshSingleURLScheme(schemeBinding.spec.scheme)

        switch result.status {
        case .changed:
            var historyID: UUID? = nil
            if recordHistory, let prev = result.previousApp {
                let item = ChangeHistoryItem(
                    kind: .urlScheme(scheme: schemeBinding.spec.scheme),
                    displayLabel: "\(schemeBinding.spec.scheme)://",
                    previousApp: prev,
                    newApp: app
                )
                appendHistory(item)
                historyID = item.id
            }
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

        for (index, group) in selected.enumerated() {
            guard let utType = group.utType else { continue }
            guard seenUTIs.insert(utType.identifier).inserted else { continue }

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
                affectedExtensions: group.allAffectedExtensions
            )
            results.append(result)

            if result.status == .changed, let prev = result.previousApp {
                appendHistory(
                    ChangeHistoryItem(
                        kind: .fileExtension(ext: primaryExt, uti: utType.identifier),
                        displayLabel: ".\(primaryExt)",
                        previousApp: prev,
                        newApp: plan.targetApp
                    )
                )
            }
            refreshBindings(matchingUTI: utType.identifier)
        }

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

    private func appendHistory(_ item: ChangeHistoryItem) {
        changeHistory.insert(item, at: 0)
        if changeHistory.count > 40 {
            changeHistory.removeLast(changeHistory.count - 40)
        }
    }

    @discardableResult
    public func undoChange(id: UUID) async -> AssociationMutationResult? {
        guard let item = changeHistory.first(where: { $0.id == id }) else {
            return nil
        }
        return await undoChange(item)
    }

    @discardableResult
    public func undoChange(_ item: ChangeHistoryItem) async -> AssociationMutationResult? {
        guard let previous = item.previousApp else {
            showToast(.warning, "无法撤销 \(item.displayLabel)：缺少原默认应用记录")
            return nil
        }

        let result: AssociationMutationResult
        switch item.kind {
        case .fileExtension(let ext, let uti):
            let utType = bindings.first(where: { $0.spec.ext == ext })?.utType
                ?? backend.resolveUTType(forExtension: ext)
                ?? UTType(uti)
            guard let utType else {
                showToast(.error, "无法撤销 .\(ext)：无法解析系统 UTI (\(uti))")
                return nil
            }
            busyKey = "ext:\(ext)"
            defer { busyKey = nil }
            let affected = allExtensionsSharing(utiIdentifier: utType.identifier)
            result = await executeUTIMutation(
                targetApp: previous,
                utType: utType,
                displayLabel: ".\(ext)",
                affectedExtensions: affected.isEmpty ? [ext] : affected
            )
            refreshBindings(matchingUTI: utType.identifier)

        case .urlScheme(let scheme):
            let sample = urlSchemeBindings.first(where: { $0.spec.scheme == scheme })?.spec.sampleURL ?? "\(scheme)://example.com"
            busyKey = "url:\(scheme)"
            defer { busyKey = nil }
            result = await executeURLSchemeMutation(
                targetApp: previous,
                scheme: scheme,
                sampleURL: sample
            )
            refreshSingleURLScheme(scheme)
        }

        // CRITICAL: Only remove history item AFTER read-back confirms restoration succeeded!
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
        changeHistory.removeAll()
    }

    // MARK: - Panels

    public func chooseOtherApplication() -> AppInfo? {
        let panel = NSOpenPanel()
        panel.title = "选择要设为默认的应用"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        return AppInfo.from(url: url)
    }

    public func chooseFileToInspect() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "选择任意文件或应用以检查默认打开方式"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    // MARK: - Custom Extensions & URL Schemes

    @discardableResult
    public func addCustomExtension(_ rawInput: String) -> String? {
        let cleaned = rawInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))

        guard !cleaned.isEmpty, !cleaned.contains(" "), !cleaned.contains("/") else {
            showToast(.warning, "请输入有效的文件后缀，例如 heic、ipynb、epub")
            return nil
        }

        if bindings.contains(where: { $0.spec.ext == cleaned }) {
            showToast(.info, ".\(cleaned) 已在管理列表中")
            return cleaned
        }

        customExtensions.append(cleaned)
        defaults.set(customExtensions, forKey: customExtsKey)

        let spec = ExtensionSpec(ext: cleaned, description: "自定义扩展名", category: .custom)
        bindings.append(Self.buildBinding(for: spec, backend: backend))
        rebuildDerivedCaches()
        showToast(.success, "已添加后缀 .\(cleaned)")
        return cleaned
    }

    public func removeCustomExtension(_ ext: String) {
        customExtensions.removeAll { $0 == ext }
        defaults.set(customExtensions, forKey: customExtsKey)
        bindings.removeAll { $0.spec.ext == ext && $0.spec.category == .custom }
        rebuildDerivedCaches()
        showToast(.info, "已从列表移除 .\(ext)（不影响系统关联）")
    }

    @discardableResult
    public func addCustomURLScheme(_ rawInput: String) -> String? {
        let cleaned = rawInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "://", with: "")
            .replacingOccurrences(of: ":", with: "")

        guard !cleaned.isEmpty,
              !cleaned.contains(" "),
              !cleaned.contains("/"),
              cleaned.range(of: "^[a-z][a-z0-9+.-]*$", options: .regularExpression) != nil else {
            showToast(.warning, "请输入有效的协议名，例如 vscode、obsidian、slack")
            return nil
        }

        if urlSchemeBindings.contains(where: { $0.spec.scheme == cleaned }) {
            showToast(.info, "\(cleaned):// 已在协议列表中")
            return cleaned
        }

        customURLSchemes.append(cleaned)
        defaults.set(customURLSchemes, forKey: customSchemesKey)

        let spec = URLSchemeSpec(
            scheme: cleaned,
            description: "自定义链接协议",
            sampleURL: "\(cleaned)://example",
            category: .custom
        )
        urlSchemeBindings.append(Self.buildURLSchemeBinding(for: spec, backend: backend))
        showToast(.success, "已添加链接协议 \(cleaned)://")
        return cleaned
    }

    public func removeCustomURLScheme(_ scheme: String) {
        customURLSchemes.removeAll { $0 == scheme }
        defaults.set(customURLSchemes, forKey: customSchemesKey)
        urlSchemeBindings.removeAll { $0.spec.scheme == scheme && $0.spec.category == .custom }
        showToast(.info, "已从列表移除 \(scheme)://")
    }

    // MARK: - Dropped File Inspection

    @discardableResult
    public func inspectDroppedFile(url: URL, autoAddExtension: Bool = false) -> AppInfo? {
        let std = url.standardizedFileURL
        if std.pathExtension.lowercased() == "app" {
            let app = AppInfo.from(url: std)
            showToast(.info, "已定位到应用「\(app.name)」")
            return app
        }

        let inspection = backend.inspectFile(at: std)
        droppedInspection = inspection

        if autoAddExtension, !inspection.ext.isEmpty, !bindings.contains(where: { $0.spec.ext == inspection.ext }) {
            addCustomExtension(inspection.ext)
        }
        return nil
    }

    public func clearPerFileOverride(for fileURL: URL) {
        if backend.clearPerFileOverride(at: fileURL) {
            inspectDroppedFile(url: fileURL, autoAddExtension: false)
            showToast(.success, "已清除该文件的单文件覆盖设置，现在将使用全局默认应用")
        } else {
            showToast(.warning, "未找到该文件的 OpenWith 覆盖属性（可在访达按 Cmd+I 检查）")
        }
    }

    // MARK: - Export / Import JSON (Conflict-Aware Preview + Verifiable Outcomes)

    public func exportBackup() {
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
        let backup = DefaultAppsBackup(
            exportedAt: formatter.string(from: Date()),
            extensions: extMap,
            urlSchemes: urlMap
        )

        let panel = NSSavePanel()
        panel.title = "导出默认软件配置"
        panel.nameFieldStringValue = "mac-default-apps-backup.json"
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(backup)
            try data.write(to: url)
            showToast(.success, "已导出 \(extMap.count) 条文件关联与 \(urlMap.count) 条链接协议")
        } catch {
            showToast(.error, "导出失败：\(error.localizedDescription)")
        }
    }

    public func prepareImportBackup() -> BackupImportPlan? {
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
        struct RawExtEntry {
            let ext: String
            let targetBundleID: String
            let utType: UTType?
        }

        let sortedExts = backup.extensions.sorted { $0.key < $1.key }
        var entriesByUTI: [String: [RawExtEntry]] = [:]
        var utTypeByID: [String: UTType] = [:]
        var rawEntries: [RawExtEntry] = []

        for (rawExt, targetBundleID) in sortedExts {
            let ext = rawExt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !ext.isEmpty else { continue }
            let ut = backend.resolveUTType(forExtension: ext)
            let entry = RawExtEntry(ext: ext, targetBundleID: targetBundleID, utType: ut)
            rawEntries.append(entry)
            if let ut {
                utTypeByID[ut.identifier] = ut
                entriesByUTI[ut.identifier, default: []].append(entry)
            }
        }

        // Detect shared-UTI conflict groups: multiple extensions map to the same UTI with >1 distinct target bundle ID
        var conflictingUTIs: Set<String> = []
        var conflictGroups: [BackupUTIConflictGroup] = []

        for (utiID, groupEntries) in entriesByUTI.sorted(by: { $0.key < $1.key }) {
            let distinctTargets = Set(groupEntries.map(\.targetBundleID))
            if distinctTargets.count > 1, let ut = utTypeByID[utiID] {
                conflictingUTIs.insert(utiID)
                let current = backend.defaultApp(for: ut)
                var extsByBundle: [String: [String]] = [:]
                for e in groupEntries {
                    extsByBundle[e.targetBundleID, default: []].append(e.ext)
                }
                let options = extsByBundle.keys.sorted().map { bid in
                    BackupConflictOption(
                        bundleID: bid,
                        app: backend.appInfo(forBundleID: bid),
                        extensions: (extsByBundle[bid] ?? []).sorted()
                    )
                }
                conflictGroups.append(
                    BackupUTIConflictGroup(
                        utType: ut,
                        utiIdentifier: utiID,
                        currentApp: current,
                        options: options,
                        resolution: .unresolved
                    )
                )
            }
        }

        var items: [BackupImportItem] = []

        for entry in rawEntries {
            guard let ut = entry.utType else {
                items.append(
                    BackupImportItem(
                        id: "ext:\(entry.ext)",
                        kind: .fileExtension,
                        key: entry.ext,
                        utiIdentifier: nil,
                        currentApp: nil,
                        targetApp: nil,
                        targetBundleID: entry.targetBundleID,
                        status: .unregisteredType,
                        isSelected: false,
                        outcome: .unavailable("系统未注册该扩展名的 UTI")
                    )
                )
                continue
            }

            let current = backend.defaultApp(for: ut)
            let targetApp = backend.appInfo(forBundleID: entry.targetBundleID)

            if conflictingUTIs.contains(ut.identifier) {
                items.append(
                    BackupImportItem(
                        id: "ext:\(entry.ext)",
                        kind: .fileExtension,
                        key: entry.ext,
                        utiIdentifier: ut.identifier,
                        currentApp: current,
                        targetApp: targetApp,
                        targetBundleID: entry.targetBundleID,
                        status: .sharedUTIConflict,
                        isSelected: false,
                        outcome: .pending
                    )
                )
                continue
            }

            let status: BackupImportItem.Status
            let outcome: BackupItemOutcome
            if targetApp == nil {
                status = .appNotInstalled
                outcome = .unavailable("目标应用未安装 (\(entry.targetBundleID))")
            } else if current?.bundleID == entry.targetBundleID {
                status = .alreadyMatched
                outcome = .alreadyMatched(targetApp!)
            } else {
                status = .willChange
                outcome = .pending
            }

            items.append(
                BackupImportItem(
                    id: "ext:\(entry.ext)",
                    kind: .fileExtension,
                    key: entry.ext,
                    utiIdentifier: ut.identifier,
                    currentApp: current,
                    targetApp: targetApp,
                    targetBundleID: entry.targetBundleID,
                    status: status,
                    isSelected: status == .willChange,
                    outcome: outcome
                )
            )
        }

        for (rawScheme, targetBundleID) in backup.urlSchemes.sorted(by: { $0.key < $1.key }) {
            let scheme = rawScheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !scheme.isEmpty else { continue }
            let sample = "\(scheme)://example.com"
            let current = backend.defaultApp(forURLScheme: scheme, sampleURL: sample)
            let targetApp = backend.appInfo(forBundleID: targetBundleID)

            let status: BackupImportItem.Status
            let outcome: BackupItemOutcome
            if targetApp == nil {
                status = .appNotInstalled
                outcome = .unavailable("目标应用未安装 (\(targetBundleID))")
            } else if current?.bundleID == targetBundleID {
                status = .alreadyMatched
                outcome = .alreadyMatched(targetApp!)
            } else {
                status = .willChange
                outcome = .pending
            }

            items.append(
                BackupImportItem(
                    id: "url:\(scheme)",
                    kind: .urlScheme,
                    key: scheme,
                    utiIdentifier: nil,
                    currentApp: current,
                    targetApp: targetApp,
                    targetBundleID: targetBundleID,
                    status: status,
                    isSelected: status == .willChange,
                    outcome: outcome
                )
            )
        }

        return BackupImportPlan(
            sourceURL: sourceURL,
            exportedAt: backup.exportedAt,
            items: items,
            conflictGroups: conflictGroups
        )
    }

    @discardableResult
    public func applyImportPlan(_ inputPlan: BackupImportPlan) async -> BackupApplyReport {
        var plan = inputPlan

        var attemptedOps = 0
        var changedOps = 0
        var matchedOps = 0
        var cancelledOps = 0
        var notAppliedOps = 0
        var failedOps = 0
        var skippedCount = 0

        // 1. Handle shared-UTI conflict groups first
        // Unresolved or .skip groups are NEVER executed; resolved groups write ONCE per unique UTI and annotate ALL member suffixes.
        let totalOpsEstimate = plan.conflictGroups.count + plan.items.filter { $0.status == .willChange && $0.isSelected }.count
        batchProgress = BatchProgress(
            title: "正在恢复配置",
            completedGroups: 0,
            totalGroups: max(1, totalOpsEstimate),
            affectedSuffixCount: plan.items.count
        )
        defer { batchProgress = nil }

        var progressDone = 0

        for conflict in plan.conflictGroups {
            let memberIndices = plan.items.indices.filter {
                plan.items[$0].kind == .fileExtension && plan.items[$0].utiIdentifier == conflict.utiIdentifier
            }

            switch conflict.resolution {
            case .unresolved:
                for idx in memberIndices {
                    plan.items[idx].outcome = .skipped("冲突尚未解决")
                }
                skippedCount += memberIndices.count

            case .skip:
                for idx in memberIndices {
                    plan.items[idx].outcome = .skipped("用户选择跳过冲突组")
                }
                skippedCount += memberIndices.count

            case .chooseBundleID(let chosenBundleID):
                guard let chosenApp = conflict.options.first(where: { $0.bundleID == chosenBundleID })?.app else {
                    for idx in memberIndices {
                        plan.items[idx].outcome = .unavailable("所选目标应用未安装 (\(chosenBundleID))")
                    }
                    skippedCount += memberIndices.count
                    continue
                }

                attemptedOps += 1
                batchProgress = BatchProgress(
                    title: "正在恢复冲突组 \(conflict.utiIdentifier)",
                    completedGroups: progressDone,
                    totalGroups: max(1, totalOpsEstimate),
                    affectedSuffixCount: plan.items.count
                )

                for idx in memberIndices {
                    ensureTrackedCustomExtension(plan.items[idx].key)
                }

                let res = await executeUTIMutation(
                    targetApp: chosenApp,
                    utType: conflict.utType,
                    displayLabel: conflict.allExtensions.map { ".\($0)" }.joined(separator: " / "),
                    affectedExtensions: conflict.allExtensions
                )
                progressDone += 1
                tally(
                    status: res.status,
                    changed: &changedOps,
                    matched: &matchedOps,
                    cancelled: &cancelledOps,
                    notApplied: &notAppliedOps,
                    failed: &failedOps
                )
                let mappedOutcome = mapOutcome(res.status, targetApp: chosenApp)
                for idx in memberIndices {
                    plan.items[idx].outcome = mappedOutcome
                }
                refreshBindings(matchingUTI: conflict.utiIdentifier)
            }
        }

        // 2. Non-conflicting file extensions grouped by unique UTI so shared UTIs with identical target write ONCE
        var nonConflictExtByUTI: [String: [Int]] = [:]
        var orderedNonConflictUTIs: [String] = []

        for idx in plan.items.indices {
            let item = plan.items[idx]
            guard item.kind == .fileExtension else { continue }
            switch item.status {
            case .sharedUTIConflict:
                continue // Already handled above
            case .alreadyMatched:
                if let target = item.targetApp {
                    plan.items[idx].outcome = .alreadyMatched(target)
                }
                continue
            case .appNotInstalled:
                plan.items[idx].outcome = .unavailable("目标应用未安装 (\(item.targetBundleID))")
                continue
            case .unregisteredType:
                plan.items[idx].outcome = .unavailable("系统未注册该类型")
                continue
            case .willChange:
                if !item.isSelected {
                    plan.items[idx].outcome = .skipped("未勾选")
                    skippedCount += 1
                    continue
                }
                guard let utiID = item.utiIdentifier else {
                    plan.items[idx].outcome = .unavailable("无法解析 UTI")
                    continue
                }
                if nonConflictExtByUTI[utiID] == nil {
                    orderedNonConflictUTIs.append(utiID)
                }
                nonConflictExtByUTI[utiID, default: []].append(idx)
            }
        }

        for utiID in orderedNonConflictUTIs {
            guard let indices = nonConflictExtByUTI[utiID],
                  let firstIdx = indices.first,
                  let targetApp = plan.items[firstIdx].targetApp,
                  let utType = backend.resolveUTType(forExtension: plan.items[firstIdx].key) else {
                continue
            }

            attemptedOps += 1
            let exts = indices.map { plan.items[$0].key }
            for ext in exts {
                ensureTrackedCustomExtension(ext)
            }

            batchProgress = BatchProgress(
                title: "正在恢复 .\(exts.first ?? "")",
                completedGroups: progressDone,
                totalGroups: max(1, totalOpsEstimate),
                affectedSuffixCount: plan.items.count
            )

            let res = await executeUTIMutation(
                targetApp: targetApp,
                utType: utType,
                displayLabel: exts.map { ".\($0)" }.joined(separator: " / "),
                affectedExtensions: exts
            )
            progressDone += 1
            tally(
                status: res.status,
                changed: &changedOps,
                matched: &matchedOps,
                cancelled: &cancelledOps,
                notApplied: &notAppliedOps,
                failed: &failedOps
            )
            let mapped = mapOutcome(res.status, targetApp: targetApp)
            for idx in indices {
                plan.items[idx].outcome = mapped
            }
            refreshBindings(matchingUTI: utType.identifier)
        }

        // 3. URL Schemes
        for idx in plan.items.indices {
            let item = plan.items[idx]
            guard item.kind == .urlScheme else { continue }
            switch item.status {
            case .alreadyMatched:
                if let target = item.targetApp {
                    plan.items[idx].outcome = .alreadyMatched(target)
                }
            case .appNotInstalled:
                plan.items[idx].outcome = .unavailable("目标应用未安装 (\(item.targetBundleID))")
            case .unregisteredType, .sharedUTIConflict:
                plan.items[idx].outcome = .unavailable("协议不可用")
            case .willChange:
                guard item.isSelected else {
                    plan.items[idx].outcome = .skipped("未勾选")
                    skippedCount += 1
                    continue
                }
                guard let targetApp = item.targetApp else {
                    plan.items[idx].outcome = .unavailable("目标应用未安装 (\(item.targetBundleID))")
                    continue
                }

                attemptedOps += 1
                ensureTrackedCustomURLScheme(item.key)

                batchProgress = BatchProgress(
                    title: "正在恢复 \(item.key)://",
                    completedGroups: progressDone,
                    totalGroups: max(1, totalOpsEstimate),
                    affectedSuffixCount: plan.items.count
                )

                let res = await executeURLSchemeMutation(
                    targetApp: targetApp,
                    scheme: item.key,
                    sampleURL: "\(item.key)://example.com"
                )
                progressDone += 1
                tally(
                    status: res.status,
                    changed: &changedOps,
                    matched: &matchedOps,
                    cancelled: &cancelledOps,
                    notApplied: &notAppliedOps,
                    failed: &failedOps
                )
                plan.items[idx].outcome = mapOutcome(res.status, targetApp: targetApp)
                refreshSingleURLScheme(item.key)
            }
        }

        let report = BackupApplyReport(
            updatedPlan: plan,
            attemptedOperations: attemptedOps,
            changedOperations: changedOps,
            alreadyMatchedOperations: matchedOps,
            cancelledOperations: cancelledOps,
            notAppliedOperations: notAppliedOps,
            failedOperations: failedOps,
            skippedCount: skippedCount
        )

        showToast(report.toastStyle, report.summaryText)
        return report
    }

    private func ensureTrackedCustomExtension(_ ext: String) {
        guard !bindings.contains(where: { $0.spec.ext == ext }) else { return }
        if !customExtensions.contains(ext) {
            customExtensions.append(ext)
            defaults.set(customExtensions, forKey: customExtsKey)
        }
        let spec = ExtensionSpec(ext: ext, description: "自定义扩展名", category: .custom)
        bindings.append(Self.buildBinding(for: spec, backend: backend))
        rebuildDerivedCaches()
    }

    private func ensureTrackedCustomURLScheme(_ scheme: String) {
        guard !urlSchemeBindings.contains(where: { $0.spec.scheme == scheme }) else { return }
        if !customURLSchemes.contains(scheme) {
            customURLSchemes.append(scheme)
            defaults.set(customURLSchemes, forKey: customSchemesKey)
        }
        let spec = URLSchemeSpec(
            scheme: scheme,
            description: "自定义链接协议",
            sampleURL: "\(scheme)://example",
            category: .custom
        )
        urlSchemeBindings.append(Self.buildURLSchemeBinding(for: spec, backend: backend))
    }

    private func tally(
        status: AssociationMutationStatus,
        changed: inout Int,
        matched: inout Int,
        cancelled: inout Int,
        notApplied: inout Int,
        failed: inout Int
    ) {
        switch status {
        case .changed: changed += 1
        case .alreadyMatched: matched += 1
        case .cancelled: cancelled += 1
        case .notApplied: notApplied += 1
        case .failed: failed += 1
        }
    }

    private func mapOutcome(_ status: AssociationMutationStatus, targetApp: AppInfo) -> BackupItemOutcome {
        switch status {
        case .changed: return .changed(targetApp)
        case .alreadyMatched: return .alreadyMatched(targetApp)
        case .cancelled: return .cancelled
        case .notApplied: return .notApplied
        case .failed(let msg): return .failed(msg)
        }
    }

    // MARK: - Toast

    public func showToast(_ style: ToastMessage.Style, _ text: String, undoHistoryID: UUID? = nil) {
        toastDismissTask?.cancel()
        let message = ToastMessage(style: style, text: text, undoHistoryID: undoHistoryID)
        toast = message
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(undoHistoryID != nil ? 6 : 4))
            if !Task.isCancelled && toast?.id == message.id {
                toast = nil
            }
        }
    }
}
