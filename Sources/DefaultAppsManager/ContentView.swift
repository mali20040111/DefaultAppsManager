import AppKit
import DefaultAppsCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: LaunchServicesStore
    @EnvironmentObject private var preferences: AppPreferences
    @Environment(\.openSettings) private var openSettings

    @State private var selection: SidebarDestination? = nil
    @State private var hasInitializedStartup = false
    @State private var suppressNextSelectionCleanup = false

    @State private var searchText = ""
    @State private var filterMode: ExtensionFilterMode = .all
    @State private var sortMode: ExtensionSortMode = .categoryOrder

    @State private var selectedExtensions: Set<String> = []
    @State private var selectedURLScheme: String? = nil
    @State private var preselectedAppBundleID: String? = nil

    @State private var showInspector = false
    @State private var showAddExtensionSheet = false
    @State private var showAddURLSchemeSheet = false
    @State private var showHistorySheet = false
    @State private var pendingBatchPlan: BatchImpactPlan? = nil
    @State private var importPlan: BackupImportPlan? = nil
    @State private var isDropTargeted = false

    private var activeDestination: SidebarDestination {
        selection ?? .overview
    }

    private var isFileTypesDestination: Bool {
        switch activeDestination {
        case .allTypes, .category: return true
        case .overview, .byApp, .urlSchemes: return false
        }
    }

    private var searchPromptText: String {
        switch activeDestination {
        case .overview:
            return "搜索文件类型、应用或链接协议"
        case .allTypes, .category:
            return "搜索后缀、说明或默认应用…"
        case .byApp:
            return "搜索应用…"
        case .urlSchemes:
            return "搜索协议…"
        }
    }

    private var baseBindingsForDestination: [ExtensionBinding] {
        switch activeDestination {
        case .allTypes:
            return store.bindings
        case .category(let cat):
            return store.bindings.filter { $0.spec.category == cat }
        case .overview, .byApp, .urlSchemes:
            return []
        }
    }

    private func filtered(_ source: [ExtensionBinding]) -> [ExtensionBinding] {
        var list = source

        switch filterMode {
        case .all:
            break
        case .assigned:
            list = list.filter { $0.currentApp != nil }
        case .unassigned:
            list = list.filter { $0.currentApp == nil }
        case .multiCandidate:
            list = list.filter { $0.candidateApps.count > 1 }
        case .sharedUTI:
            list = list.filter { store.sharedExtensionsByUTI[$0.utiIdentifier] != nil }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            let cleanExtQuery = q.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            list = list.filter { b in
                b.spec.ext.localizedCaseInsensitiveContains(cleanExtQuery)
                    || b.spec.description.localizedCaseInsensitiveContains(q)
                    || b.utiIdentifier.localizedCaseInsensitiveContains(q)
                    || (b.currentApp?.name.localizedCaseInsensitiveContains(q) ?? false)
                    || (b.currentApp?.bundleID.localizedCaseInsensitiveContains(q) ?? false)
            }
        }

        switch sortMode {
        case .categoryOrder:
            return list
        case .alphabetical:
            return list.sorted { $0.spec.ext.localizedCaseInsensitiveCompare($1.spec.ext) == .orderedAscending }
        case .byAppName:
            return list.sorted { lhs, rhs in
                let ln = lhs.currentApp?.name ?? "zzzz"
                let rn = rhs.currentApp?.name ?? "zzzz"
                if ln != rn {
                    return ln.localizedCaseInsensitiveCompare(rn) == .orderedAscending
                }
                return lhs.spec.ext < rhs.spec.ext
            }
        }
    }

    private var defaultAppsCount: Int {
        store.cachedAppSummaries.filter { $0.ownedCount > 0 }.count
    }

    private func subtitle(visible: Int, total: Int) -> String {
        switch activeDestination {
        case .overview:
            return "\(store.bindings.count) 项文件类型 · \(defaultAppsCount) 个默认应用"
        case .allTypes, .category:
            return "显示 \(visible) / \(total) 项"
        case .byApp:
            return "\(defaultAppsCount) 个默认应用 · 共 \(store.cachedAppSummaries.count) 个支持应用"
        case .urlSchemes:
            return "共 \(store.urlSchemeBindings.count) 项链接协议"
        }
    }

    var body: some View {
        let base = baseBindingsForDestination
        let visible = filtered(base)
        let selectable = isFileTypesDestination ? visible : store.bindings
        let selected = selectable.filter { selectedExtensions.contains($0.spec.ext) }
        return NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 196, ideal: 214, max: 255)
        } detail: {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    if let inspection = store.droppedInspection {
                        droppedFileBanner(inspection)
                        Divider()
                    }

                    detailBody(visible: visible, selected: selected)
                }

                VStack(spacing: 8) {
                    if let progress = store.batchProgress {
                        batchProgressHUD(progress)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if let toast = store.toast {
                        toastView(toast)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.bottom, 16)
            }
            .animation(.spring(duration: 0.25), value: store.toast)
            .animation(.spring(duration: 0.25), value: store.batchProgress)
            .overlay {
                if isDropTargeted {
                    dropOverlayView
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
            .inspector(isPresented: $showInspector) {
                ExtensionInspectorView(
                    selectedBindings: selected,
                    onSelectExtension: { ext in
                        jumpToExtension(ext, openInspector: true)
                    },
                    onClearSelection: {
                        selectedExtensions.removeAll()
                    },
                    onJumpToApp: { bundleID in
                        jumpToApp(bundleID)
                    },
                    onRequestBatchPlan: { plan in
                        pendingBatchPlan = plan
                    }
                )
                .inspectorColumnWidth(min: 250, ideal: 280, max: 350)
            }
        }
        .navigationTitle(activeDestination.title)
        .navigationSubtitle(subtitle(visible: visible.count, total: base.count))
        .searchable(
            text: $searchText,
            placement: .toolbar,
            prompt: searchPromptText
        )
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                // Contextual primary action per destination
                switch activeDestination {
                case .overview:
                    EmptyView()
                case .allTypes, .category:
                    Button {
                        showAddExtensionSheet = true
                    } label: {
                        Label("添加后缀", systemImage: "plus")
                    }
                    .help("查询并添加自定义文件后缀 (⌘N)")

                    Button {
                        withAnimation {
                            showInspector.toggle()
                        }
                    } label: {
                        Label("详情", systemImage: "sidebar.right")
                    }
                    .help("显示或隐藏右侧详情检查器 (⌥⌘I)")
                case .urlSchemes:
                    Button {
                        showAddURLSchemeSheet = true
                    } label: {
                        Label("添加协议", systemImage: "plus")
                    }
                    .help("添加自定义链接协议")
                case .byApp:
                    EmptyView()
                }

                // Unified "更多" menu with clear text items
                Menu {
                    Button {
                        showHistorySheet = true
                    } label: {
                        let suffix = store.changeHistory.isEmpty ? "" : "（\(store.changeHistory.count)）"
                        Text("更改历史\(suffix)…")
                    }

                    Button("检查文件…") {
                        pickFileToInspect()
                    }

                    Divider()

                    Button("导入配置…") {
                        if let plan = store.prepareImportBackup() {
                            importPlan = plan
                        }
                    }
                    .disabled(store.isLoading || store.isMutating)

                    Button("导出配置…") {
                        store.exportBackup()
                    }
                    .disabled(store.isLoading || store.isMutating)

                    Divider()

                    Button("刷新") {
                        store.reloadAllAsync(showDoneToast: true)
                    }
                    .disabled(store.isMutating)

                    Divider()

                    Button("设置…") {
                        openSettings()
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .help("更改历史、检查文件、导入导出、刷新与设置")
            }
        }
        .onAppear {
            if !hasInitializedStartup {
                hasInitializedStartup = true
                selection = preferences.resolveInitialDestination()
                inspectFileFromLaunchArgIfNeeded()
            }
        }
        .onChange(of: selection) { _, newValue in
            guard let dest = newValue else { return }
            preferences.recordVisited(dest)
            if suppressNextSelectionCleanup {
                suppressNextSelectionCleanup = false
                return
            }
            // Clear stale selections & cross-page search when switching tabs
            selectedExtensions.removeAll()
            selectedURLScheme = nil
            searchText = ""
            if dest == .overview || dest == .urlSchemes {
                showInspector = false
            }
        }
        .onChange(of: filterMode) { _, _ in
            pruneHiddenSelections(visible)
        }
        .onChange(of: searchText) { _, _ in
            if isFileTypesDestination {
                pruneHiddenSelections(visible)
            }
        }
        .sheet(isPresented: $showAddExtensionSheet) {
            AddExtensionSheet { addedExt in
                jumpToExtension(addedExt, openInspector: true)
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $showAddURLSchemeSheet) {
            AddURLSchemeSheet { addedScheme in
                jumpToURLScheme(addedScheme)
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $showHistorySheet) {
            historySheetView
        }
        .sheet(item: $pendingBatchPlan) { plan in
            BatchImpactSheet(plan: plan)
                .environmentObject(store)
        }
        .sheet(item: $importPlan) { plan in
            ImportBackupSheet(plan: plan)
                .environmentObject(store)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openAddExtensionSheet)) { _ in
            if activeDestination == .urlSchemes {
                showAddURLSchemeSheet = true
            } else {
                showAddExtensionSheet = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openInspectFilePanel)) { _ in
            pickFileToInspect()
        }
        .onReceive(NotificationCenter.default.publisher(for: .refreshDefaultApps)) { _ in
            guard !store.isMutating else {
                store.showToast(.warning, "正在更改关联，请完成后再刷新")
                return
            }
            store.reloadAllAsync(showDoneToast: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleInspector)) { _ in
            if isFileTypesDestination || !selectedExtensions.isEmpty || store.droppedInspection != nil {
                withAnimation {
                    showInspector.toggle()
                }
            } else {
                store.showToast(.info, "请在文件类型列表中选择后缀以查看详情")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .exportBackupFile)) { _ in
            store.exportBackup()
        }
    }

    // MARK: - Navigation Helpers

    private func jumpToExtension(_ ext: String, openInspector: Bool) {
        suppressNextSelectionCleanup = selection != .allTypes
        searchText = ""
        filterMode = .all
        selection = .allTypes
        selectedExtensions = [ext]
        if openInspector {
            showInspector = true
        }
    }

    private func jumpToApp(_ bundleID: String) {
        suppressNextSelectionCleanup = selection != .byApp
        searchText = ""
        selectedExtensions.removeAll()
        showInspector = false
        preselectedAppBundleID = bundleID
        selection = .byApp
    }

    private func jumpToURLScheme(_ scheme: String) {
        suppressNextSelectionCleanup = selection != .urlSchemes
        searchText = ""
        selectedExtensions.removeAll()
        showInspector = false
        selectedURLScheme = scheme
        selection = .urlSchemes
    }

    private func pruneHiddenSelections(_ filteredBindings: [ExtensionBinding]) {
        guard !selectedExtensions.isEmpty else { return }
        let visibleIDs = Set(filteredBindings.map(\.spec.ext))
        let pruned = selectedExtensions.intersection(visibleIDs)
        if pruned != selectedExtensions {
            selectedExtensions = pruned
        }
    }

    /// Optional dev-only CLI arg `--inspect-file <path>` for deterministic verification of drop/inspect diagnostics.
    private func inspectFileFromLaunchArgIfNeeded() {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "--inspect-file"), idx + 1 < args.count {
            let url = URL(fileURLWithPath: args[idx + 1])
            if FileManager.default.fileExists(atPath: url.path) {
                handleInspectedURL(url)
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            Section("工作台") {
                sidebarRow(.overview, count: nil)
                sidebarRow(.allTypes, count: store.bindings.count)
                sidebarRow(.byApp, count: defaultAppsCount)
                sidebarRow(.urlSchemes, count: store.urlSchemeBindings.count)
            }

            Section("文件分类") {
                ForEach(FileCategory.allCases) { cat in
                    let count = store.bindings.filter { $0.spec.category == cat }.count
                    if cat != .custom || count > 0 {
                        sidebarRow(.category(cat), count: count)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(_ dest: SidebarDestination, count: Int?) -> some View {
        HStack(spacing: 6) {
            Label(dest.title, systemImage: dest.systemImage)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let count {
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .tag(dest)
    }

    // MARK: - Detail Body

    @ViewBuilder
    private func detailBody(visible: [ExtensionBinding], selected: [ExtensionBinding]) -> some View {
        switch activeDestination {
        case .overview:
            OverviewView(
                searchText: searchText,
                onNavigate: { dest in
                    filterMode = .all
                    selection = dest
                },
                onSelectExtensionFromSearch: { ext in
                    jumpToExtension(ext, openInspector: true)
                },
                onSelectAppFromSearch: { bundleID in
                    jumpToApp(bundleID)
                },
                onSelectURLSchemeFromSearch: { scheme in
                    jumpToURLScheme(scheme)
                },
                onPickFileToInspect: {
                    pickFileToInspect()
                },
                onRequestBatchPlan: { plan in
                    pendingBatchPlan = plan
                }
            )
        case .byApp:
            ByAppManagementView(
                externalSearchText: searchText,
                preselectedAppBundleID: $preselectedAppBundleID,
                onInspectExtension: { ext in
                    selectedExtensions = [ext]
                    showInspector = true
                },
                onRequestBatchPlan: { plan in
                    pendingBatchPlan = plan
                }
            )
        case .urlSchemes:
            URLSchemesView(
                searchText: searchText,
                selectedScheme: $selectedURLScheme,
                onAddScheme: { showAddURLSchemeSheet = true }
            )
        case .allTypes, .category:
            extensionsListView(filteredBindings: visible, selectedBindingObjects: selected)
        }
    }

    // MARK: - Extensions List View

    @ViewBuilder
    private func extensionsListView(filteredBindings: [ExtensionBinding], selectedBindingObjects: [ExtensionBinding]) -> some View {
        GeometryReader { geo in
            let isCompact = geo.size.width < 660

            VStack(spacing: 0) {
                // Compact Filter, Sort & Category Batch Bar
                HStack(spacing: 10) {
                    Picker("筛选", selection: $filterMode) {
                        ForEach(ExtensionFilterMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: isCompact ? 300 : 370)

                    Spacer(minLength: 6)

                    Menu {
                        Picker("排序方式", selection: $sortMode) {
                            ForEach(ExtensionSortMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                    } label: {
                        Label(sortMode.rawValue, systemImage: "arrow.up.arrow.down")
                            .font(.caption)
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                    .fixedSize()

                    if case .category(let cat) = activeDestination, !filteredBindings.isEmpty {
                        let recommended = store.recommendedApps(for: filteredBindings, limit: 8)
                        Menu {
                            if !recommended.isEmpty {
                                Section("将当前 \(filteredBindings.count) 项「\(cat.title)」统一设为") {
                                    ForEach(recommended) { app in
                                        let supportCount = filteredBindings.filter {
                                            $0.candidateApps.contains(where: { $0.bundleID == app.bundleID })
                                        }.count
                                        Button {
                                            pendingBatchPlan = store.buildBatchImpactPlan(
                                                targetApp: app,
                                                for: filteredBindings,
                                                title: "批量设置\(cat.title)"
                                            )
                                        } label: {
                                            HStack {
                                                Image(nsImage: store.menuIcon(for: app))
                                                Text("\(app.name)（支持 \(supportCount)/\(filteredBindings.count) 项）")
                                            }
                                        }
                                    }
                                }
                                Divider()
                            }
                            Button {
                                if let picked = store.chooseOtherApplication() {
                                    pendingBatchPlan = store.buildBatchImpactPlan(
                                        targetApp: picked,
                                        for: filteredBindings,
                                        title: "批量设置\(cat.title)"
                                    )
                                }
                            } label: {
                                Label("选择其他应用...", systemImage: "folder")
                            }
                        } label: {
                            Label("本类统一设为…", systemImage: "sparkles")
                                .font(.caption)
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                // Multi-select Batch Strip
                if selectedBindingObjects.count > 1 {
                    let targets = selectedBindingObjects
                    let recommended = store.recommendedApps(for: targets, limit: 8)

                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text("已选中 \(targets.count) 项后缀")
                            .font(.callout.weight(.medium))

                        Spacer()

                        Menu {
                            if !recommended.isEmpty {
                                Section("推荐应用") {
                                    ForEach(recommended) { app in
                                        let supportCount = targets.filter {
                                            $0.candidateApps.contains(where: { $0.bundleID == app.bundleID })
                                        }.count
                                        Button {
                                            pendingBatchPlan = store.buildBatchImpactPlan(
                                                targetApp: app,
                                                for: targets,
                                                title: "批量设置已选 \(targets.count) 项"
                                            )
                                        } label: {
                                            HStack {
                                                Image(nsImage: store.menuIcon(for: app))
                                                Text("\(app.name)（支持 \(supportCount)/\(targets.count) 项）")
                                            }
                                        }
                                    }
                                }
                                Divider()
                            }
                            Button {
                                if let picked = store.chooseOtherApplication() {
                                    pendingBatchPlan = store.buildBatchImpactPlan(
                                        targetApp: picked,
                                        for: targets,
                                        title: "批量设置已选 \(targets.count) 项"
                                    )
                                }
                            } label: {
                                Label("选择其他应用...", systemImage: "folder")
                            }
                        } label: {
                            Label("批量设为默认…", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .fixedSize()

                        Button("取消选择") {
                            selectedExtensions.removeAll()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.08))

                    Divider()
                }

                // Main List or Empty State
                if filteredBindings.isEmpty {
                    let cleanedCandidate = AssociationKey.fileExtension(searchText)
                    ContentUnavailableView {
                        Label("没有匹配的文件后缀", systemImage: "magnifyingglass")
                    } description: {
                        Text("可以切换筛选条件、更换左侧分类，或直接拖入任意文件检查其默认应用。")
                    } actions: {
                        HStack(spacing: 10) {
                            if filterMode != .all {
                                Button("显示全部") {
                                    filterMode = .all
                                }
                                .buttonStyle(.bordered)
                            }
                            if let cleanedCandidate {
                                Button("查询并添加 .\(cleanedCandidate)") {
                                    if let added = store.addCustomExtension(cleanedCandidate) {
                                        jumpToExtension(added, openInspector: true)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                } else {
                    ScrollViewReader { proxy in
                        List(filteredBindings, selection: $selectedExtensions) { binding in
                            ExtensionRowView(
                                binding: binding,
                                showRemoveButton: binding.spec.category == .custom,
                                isCompactWidth: isCompact,
                                onInspect: {
                                    selectedExtensions = [binding.spec.ext]
                                    showInspector = true
                                }
                            )
                            .id(binding.spec.ext)
                            .tag(binding.spec.ext)
                        }
                        .listStyle(.inset)
                        .onAppear {
                            if let first = selectedExtensions.first {
                                proxy.scrollTo(first, anchor: .center)
                            }
                        }
                        .onChange(of: selectedExtensions) { _, newSelection in
                            if newSelection.count == 1, let target = newSelection.first {
                                proxy.scrollTo(target, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Dropped File Banner

    private func droppedFileBanner(_ info: DroppedFileInspection) -> some View {
        let isManaged = !info.ext.isEmpty && store.isExtensionManaged(info.ext)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: info.fileURL.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(info.fileURL.lastPathComponent)
                            .font(.headline)
                            .lineLimit(1)
                        if !info.ext.isEmpty {
                            Text(".\(info.ext)")
                                .font(.caption.monospaced().weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        }
                        if info.hasPerFileOverride {
                            Label("存在单文件覆盖", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.14)))
                        } else {
                            Label("遵循全局默认", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.green.opacity(0.14)))
                        }
                    }
                    Text("UTI: \(info.utiIdentifier)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if !info.ext.isEmpty && !isManaged {
                    Button("加入管理") {
                        if let added = store.addCustomExtension(info.ext) {
                            jumpToExtension(added, openInspector: true)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if let matchingBinding = store.bindings.first(where: { $0.spec.ext == info.ext }) {
                    ExtensionAppPickerMenu(binding: matchingBinding, width: 176)
                } else if info.utType != nil {
                    Menu {
                        ForEach(info.candidateApps) { app in
                            Button {
                                Task {
                                    await store.setDefaultApp(app, forDropped: info)
                                }
                            } label: {
                                HStack {
                                    Image(nsImage: store.menuIcon(for: app))
                                    Text(app.name)
                                }
                            }
                        }
                        Divider()
                        Button {
                            if let picked = store.chooseOtherApplication() {
                                Task {
                                    await store.setDefaultApp(picked, forDropped: info)
                                }
                            }
                        } label: {
                            Label("选择其他应用...", systemImage: "folder")
                        }
                    } label: {
                        Text("更改全局默认")
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(store.isMutating)
                }

                if info.hasPerFileOverride {
                    Button("清除单文件覆盖") {
                        store.clearPerFileOverride(for: info.fileURL)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                }

                Button {
                    store.droppedInspection = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 18) {
                if let global = info.globalDefaultApp {
                    HStack(spacing: 5) {
                        Text("全局默认：")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Image(nsImage: store.menuIcon(for: global))
                        Text(global.name)
                            .font(.caption.weight(.medium))
                    }
                } else {
                    Text("全局默认：未设置")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if info.hasPerFileOverride, let single = info.fileSpecificApp {
                    HStack(spacing: 5) {
                        Text("此单文件实际打开：")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Image(nsImage: store.menuIcon(for: single))
                        Text(single.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }

                Spacer()

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([info.fileURL])
                } label: {
                    Label("在访达中显示", systemImage: "folder")
                        .font(.caption)
                }
                .buttonStyle(.link)
            }
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.06))
    }

    // MARK: - History Sheet

    private var historySheetView: some View {
        VStack(spacing: 0) {
            HStack {
                Text("更改历史")
                    .font(.title3.weight(.semibold))
                Spacer()
                if !store.changeHistory.isEmpty {
                    Button("清空记录") {
                        store.clearHistory()
                    }
                    .disabled(store.isMutating)
                    .buttonStyle(.link)
                    .font(.callout)
                }
            }
            .padding(18)

            Divider()

            if store.changeHistory.isEmpty {
                ContentUnavailableView(
                    "暂无更改记录",
                    systemImage: "clock",
                    description: Text("本次会话中已生效且原应用已知的更改可在此撤销，包括从备份恢复的关联。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.changeHistory) { item in
                        HStack(spacing: 10) {
                            Text(item.displayLabel)
                                .font(.callout.monospaced().weight(.semibold))
                                .frame(minWidth: 72, alignment: .leading)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.previousApp?.name ?? "无") → \(item.newApp.name)")
                                    .font(.callout)
                                    .lineLimit(1)
                                Text(item.timestamp, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if item.previousApp != nil {
                                Button("撤销") {
                                    Task {
                                        await store.undoChange(item)
                                    }
                                }
                                .disabled(store.isMutating)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                Spacer()
                Button("完成") {
                    showHistorySheet = false
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
        }
        .frame(width: 480, height: 380)
        .interactiveDismissDisabled(store.isMutating)
    }

    // MARK: - Floating HUDs

    private func batchProgressHUD(_ progress: BatchProgress) -> some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 3) {
                Text(progress.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                ProgressView(value: progress.fraction)
                    .frame(width: 190)
            }
            Text("\(progress.completedGroups)/\(progress.totalGroups) 组 · 影响 \(progress.affectedSuffixCount) 项")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .adaptiveFloatingRoundedRect(cornerRadius: 14)
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    private func toastView(_ toast: ToastMessage) -> some View {
        let iconName: String
        let tint: Color
        switch toast.style {
        case .success:
            iconName = "checkmark.circle.fill"
            tint = .green
        case .warning:
            iconName = "exclamationmark.triangle.fill"
            tint = .orange
        case .error:
            iconName = "xmark.octagon.fill"
            tint = .red
        case .info:
            iconName = "info.circle.fill"
            tint = .accentColor
        }

        return HStack(spacing: 10) {
            Image(systemName: iconName)
                .foregroundStyle(tint)
            Text(toast.text)
                .font(.callout)
                .lineLimit(2)

            if let historyID = toast.undoHistoryID {
                Button("撤销") {
                    Task {
                        await store.undoChange(id: historyID)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(store.isMutating)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .adaptiveFloatingCapsule()
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    private var dropOverlayView: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.accentColor.opacity(0.08))
            )
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(Color.accentColor)
                    Text("松开鼠标以诊断文件或定位应用")
                        .font(.headline)
                    Text("支持任意文档（检查全局默认与单文件覆盖）或 .app 应用包")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .adaptiveFloatingRoundedRect(cornerRadius: 16)
            }
            .padding(14)
    }

    // MARK: - Inspect & Drop Handlers

    private func pickFileToInspect() {
        guard let url = store.chooseFileToInspect() else { return }
        handleInspectedURL(url)
    }

    private func handleInspectedURL(_ url: URL) {
        let shouldAutoAdd = preferences.autoAddUnknownInspectedExtension
        if let app = store.inspectDroppedFile(url: url, autoAddExtension: shouldAutoAdd) {
            jumpToApp(app.bundleID)
        } else if let dropped = store.droppedInspection {
            if !dropped.ext.isEmpty && store.isExtensionManaged(dropped.ext) {
                selectedExtensions = [dropped.ext]
            } else {
                selectedExtensions.removeAll()
            }
            showInspector = true
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: URL.self) }) else {
            return false
        }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in
                handleInspectedURL(url)
            }
        }
        return true
    }
}
