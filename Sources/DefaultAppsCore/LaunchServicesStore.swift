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
    private var reloadTask: Task<Void, Never>?
    private var reloadGeneration = 0
    // A scan can finish after a newer edit without another reload having started.
    private var editRevision = 0
    public var isMutating: Bool { busyKey != nil || batchProgress != nil }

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
            customExtensions = Self.normalizedKeys(savedExts, normalize: AssociationKey.fileExtension)
        }
        if let savedSchemes = defaults.stringArray(forKey: customSchemesKey) {
            customURLSchemes = Self.normalizedKeys(savedSchemes, normalize: AssociationKey.scheme)
        }

        if loadImmediately {
            reloadAllAsync(showDoneToast: false)
        }
    }

    /// Synchronous reload helper primarily for deterministic unit tests.
    public func reloadSync() {
        reloadTask?.cancel()
        reloadTask = nil
        reloadGeneration += 1
        isLoading = false
        let extSpecs = currentExtensionSpecs()
        let schemeSpecs = currentURLSchemeSpecs()
        let apps = backend.scanInstalledApps()
        let scanner = BindingScanner(backend: backend, initialApps: apps)
        let newBindings = extSpecs.map(scanner.binding)
        let newSchemes = schemeSpecs.map(scanner.schemeBinding)
        installedApps = apps
        bindings = newBindings
        urlSchemeBindings = newSchemes
        rebuildDerivedCaches()
        applyDemoMixedStateOverlayIfNeeded()
    }

    // MARK: - Reload (Async, non-blocking)

    public func reloadAllAsync(showDoneToast: Bool = false) {
        reloadTask?.cancel()
        reloadGeneration += 1
        let gen = reloadGeneration
        let revision = editRevision
        let extSpecs = currentExtensionSpecs()
        let schemeSpecs = currentURLSchemeSpecs()
        let backendRef = self.backend
        isLoading = true

        reloadTask = Task.detached(priority: .userInitiated) {
            let apps = backendRef.scanInstalledApps()
            guard !Task.isCancelled else { return }
            let scanner = BindingScanner(backend: backendRef, initialApps: apps)
            var newBindings: [ExtensionBinding] = []
            newBindings.reserveCapacity(extSpecs.count)
            for spec in extSpecs {
                guard !Task.isCancelled else { return }
                newBindings.append(scanner.binding(spec))
            }
            var newSchemes: [URLSchemeBinding] = []
            newSchemes.reserveCapacity(schemeSpecs.count)
            for spec in schemeSpecs {
                guard !Task.isCancelled else { return }
                newSchemes.append(scanner.schemeBinding(spec))
            }
            guard !Task.isCancelled else { return }
            let finalBindings = newBindings
            let finalSchemes = newSchemes
            let summaries = Self.computeAppSummaries(installedApps: apps, bindings: finalBindings)
            let sharedMap = Self.computeSharedUTIs(bindings: finalBindings)

            await MainActor.run { [weak self] in
                guard let self, self.reloadGeneration == gen else { return }
                guard self.editRevision == revision else {
                    self.reloadAllAsync(showDoneToast: showDoneToast)
                    return
                }
                self.installedApps = apps
                self.bindings = finalBindings
                self.urlSchemeBindings = finalSchemes
                self.cachedAppSummaries = summaries
                self.sharedExtensionsByUTI = sharedMap
                self.applyDemoMixedStateOverlayIfNeeded()
                self.isLoading = false
                self.reloadTask = nil

                if let currentDrop = self.droppedInspection {
                    self.inspectDroppedFile(url: currentDrop.fileURL, autoAddExtension: false)
                }
                if showDoneToast {
                    self.showToast(.info, "已从系统刷新 \(finalBindings.count) 项文件类型与 \(finalSchemes.count) 项链接协议")
                }
            }
        }
    }

    var isMixedStateDemoEnabled: Bool {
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

    private static func normalizedKeys(_ saved: [String], normalize: (String) -> String?) -> [String] {
        var seen = Set<String>()
        return saved.compactMap(normalize).filter { seen.insert($0).inserted }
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

    /// Publish a single update per operation, even when many UTIs changed.
    func refresh(utis: Set<String> = [], extensions: Set<String> = [], schemes: Set<String> = [],
                 trackExtensions: [String] = [], trackSchemes: [String] = []) {
        guard !utis.isEmpty || !extensions.isEmpty || !schemes.isEmpty else { return }
        editRevision += 1
        let scanner = BindingScanner(backend: backend, initialApps: installedApps)
        if !utis.isEmpty || !extensions.isEmpty {
            var known = Set(currentExtensionSpecs().map(\.ext))
            let added = trackExtensions.filter { known.insert($0).inserted }
            if !added.isEmpty {
                customExtensions += added
                defaults.set(customExtensions, forKey: customExtsKey)
            }
            let old = Dictionary(bindings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            bindings = currentExtensionSpecs().map { spec in
                if let prior = old[spec.ext],
                   !utis.contains(prior.utiIdentifier),
                   !extensions.contains(spec.ext) {
                    return prior
                }
                return scanner.binding(spec)
            }
            rebuildDerivedCaches()
            if let drop = droppedInspection,
               utis.contains(drop.utiIdentifier) || (!drop.ext.isEmpty && extensions.contains(drop.ext)) {
                inspectDroppedFile(url: drop.fileURL)
            }
        }
        if !schemes.isEmpty {
            var known = Set(currentURLSchemeSpecs().map(\.scheme))
            let added = trackSchemes.filter { known.insert($0).inserted }
            if !added.isEmpty {
                customURLSchemes += added
                defaults.set(customURLSchemes, forKey: customSchemesKey)
            }
            let old = Dictionary(urlSchemeBindings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            urlSchemeBindings = currentURLSchemeSpecs().map { spec in
                if let prior = old[spec.scheme], !schemes.contains(spec.scheme) { return prior }
                return scanner.schemeBinding(spec)
            }
        }
    }

    func sampleURL(for scheme: String) -> String {
        urlSchemeCatalog.first { $0.scheme == scheme }?.sampleURL ?? "\(scheme)://example"
    }

    private func rebuildDerivedCaches() {
        cachedAppSummaries = Self.computeAppSummaries(installedApps: installedApps, bindings: bindings)
        sharedExtensionsByUTI = Self.computeSharedUTIs(bindings: bindings)
    }

    // MARK: - Nonisolated Builders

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
        let source = appIcon(for: app)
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
        guard let cleaned = AssociationKey.fileExtension(ext) else { return false }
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
        guard let cleaned = AssociationKey.fileExtension(rawInput) else {
            showToast(.warning, "请输入有效的文件后缀，例如 heic、ipynb、epub")
            return nil
        }

        if currentExtensionSpecs().contains(where: { $0.ext == cleaned }) {
            showToast(.info, ".\(cleaned) 已在管理列表中")
            return cleaned
        }

        customExtensions.append(cleaned)
        editRevision += 1
        defaults.set(customExtensions, forKey: customExtsKey)

        let spec = ExtensionSpec(ext: cleaned, description: "自定义扩展名", category: .custom)
        bindings.append(BindingScanner(backend: backend).binding(spec))
        rebuildDerivedCaches()
        showToast(.success, "已添加后缀 .\(cleaned)")
        return cleaned
    }

    public func removeCustomExtension(_ ext: String) {
        customExtensions.removeAll { $0 == ext }
        editRevision += 1
        defaults.set(customExtensions, forKey: customExtsKey)
        bindings.removeAll { $0.spec.ext == ext && $0.spec.category == .custom }
        rebuildDerivedCaches()
        showToast(.info, "已从列表移除 .\(ext)（不影响系统关联）")
    }

    @discardableResult
    public func addCustomURLScheme(_ rawInput: String) -> String? {
        guard let cleaned = AssociationKey.scheme(rawInput) else {
            showToast(.warning, "请输入有效的协议名，例如 vscode、obsidian、slack")
            return nil
        }

        if currentURLSchemeSpecs().contains(where: { $0.scheme == cleaned }) {
            showToast(.info, "\(cleaned):// 已在协议列表中")
            return cleaned
        }

        customURLSchemes.append(cleaned)
        editRevision += 1
        defaults.set(customURLSchemes, forKey: customSchemesKey)

        let spec = URLSchemeSpec(
            scheme: cleaned,
            description: "自定义链接协议",
            sampleURL: "\(cleaned)://example",
            category: .custom
        )
        urlSchemeBindings.append(BindingScanner(backend: backend).schemeBinding(spec))
        showToast(.success, "已添加链接协议 \(cleaned)://")
        return cleaned
    }

    public func removeCustomURLScheme(_ scheme: String) {
        customURLSchemes.removeAll { $0 == scheme }
        editRevision += 1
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
            droppedInspection = nil
            guard cachedAppSummaries.contains(where: { $0.id == app.bundleID }) else {
                showToast(.warning, isLoading ? "应用列表正在加载，请稍后重试" : "「\(app.name)」未关联或声明支持列表中的文件类型")
                return nil
            }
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
