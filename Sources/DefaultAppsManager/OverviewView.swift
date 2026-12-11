import AppKit
import DefaultAppsCore
import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var store: LaunchServicesStore
    let searchText: String
    let onNavigate: (SidebarDestination) -> Void
    let onSelectExtensionFromSearch: (String) -> Void
    let onSelectAppFromSearch: (String) -> Void
    let onSelectURLSchemeFromSearch: (String) -> Void
    let onPickFileToInspect: () -> Void
    let onRequestBatchPlan: (BatchImpactPlan) -> Void

    @State private var isWebBrowserExpanded = false

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchingExtensions: [ExtensionBinding] {
        guard !trimmedQuery.isEmpty else { return [] }
        let cleanExt = trimmedQuery.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return store.bindings.filter { b in
            b.spec.ext.localizedCaseInsensitiveContains(cleanExt)
                || b.spec.description.localizedCaseInsensitiveContains(trimmedQuery)
                || b.utiIdentifier.localizedCaseInsensitiveContains(trimmedQuery)
                || (b.currentApp?.name.localizedCaseInsensitiveContains(trimmedQuery) ?? false)
        }
    }

    private var matchingApps: [LaunchServicesStore.AppSummary] {
        guard !trimmedQuery.isEmpty else { return [] }
        return store.cachedAppSummaries.filter { item in
            item.app.name.localizedCaseInsensitiveContains(trimmedQuery)
                || item.app.bundleID.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var matchingSchemes: [URLSchemeBinding] {
        guard !trimmedQuery.isEmpty else { return [] }
        let clean = trimmedQuery.lowercased().replacingOccurrences(of: "://", with: "")
        return store.urlSchemeBindings.filter { item in
            item.spec.scheme.localizedCaseInsensitiveContains(clean)
                || item.spec.description.localizedCaseInsensitiveContains(trimmedQuery)
                || (item.currentApp?.name.localizedCaseInsensitiveContains(trimmedQuery) ?? false)
        }
    }

    private var topDefaultApps: [LaunchServicesStore.AppSummary] {
        Array(store.cachedAppSummaries.filter { $0.ownedCount > 0 }.prefix(6))
    }

    private var totalDefaultAppsCount: Int {
        store.cachedAppSummaries.filter { $0.ownedCount > 0 }.count
    }

    var body: some View {
        if !trimmedQuery.isEmpty {
            overviewSearchResultsView
        } else {
            overviewHomeView
        }
    }

    // MARK: - Overview Search Results (3 Grouped Categories)

    @ViewBuilder
    private var overviewSearchResultsView: some View {
        if matchingExtensions.isEmpty && matchingApps.isEmpty && matchingSchemes.isEmpty {
            ContentUnavailableView {
                Label("未找到与「\(trimmedQuery)」相关的项目", systemImage: "magnifyingglass")
            } description: {
                Text("可以尝试搜索文件后缀（如 .md）、应用名称或链接协议（如 ssh）。")
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !matchingExtensions.isEmpty {
                        searchSection(title: "文件类型", count: matchingExtensions.count) {
                            ForEach(Array(matchingExtensions.prefix(8).enumerated()), id: \.element.id) { idx, binding in
                                Button {
                                    onSelectExtensionFromSearch(binding.spec.ext)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(nsImage: store.fileTypeIcon(for: binding.utType))
                                            .resizable()
                                            .interpolation(.high)
                                            .frame(width: 22, height: 22)

                                        ExtensionPillBadge(ext: binding.spec.ext, tint: binding.spec.category.accentColor, minWidth: 68)

                                        Text(binding.spec.description)
                                            .font(.callout)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        Spacer(minLength: 8)

                                        if let app = binding.currentApp {
                                            HStack(spacing: 6) {
                                                Image(nsImage: store.menuIcon(for: app))
                                                Text(app.name)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        } else {
                                            Text("未设置")
                                                .font(.caption)
                                                .foregroundStyle(.tertiary)
                                        }

                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < min(matchingExtensions.count, 8) - 1 {
                                    Divider().padding(.leading, 48)
                                }
                            }
                        }
                    }

                    if !matchingApps.isEmpty {
                        searchSection(title: "应用", count: matchingApps.count) {
                            ForEach(Array(matchingApps.prefix(8).enumerated()), id: \.element.id) { idx, summary in
                                Button {
                                    onSelectAppFromSearch(summary.app.bundleID)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(nsImage: store.appIcon(for: summary.app))
                                            .resizable()
                                            .interpolation(.high)
                                            .frame(width: 26, height: 26)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(summary.app.name)
                                                .font(.callout.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(summary.app.bundleID)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 8)

                                        Text("默认 \(summary.ownedCount) 项 · 支持 \(summary.supportedCount) 项")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)

                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < min(matchingApps.count, 8) - 1 {
                                    Divider().padding(.leading, 52)
                                }
                            }
                        }
                    }

                    if !matchingSchemes.isEmpty {
                        searchSection(title: "链接协议", count: matchingSchemes.count) {
                            ForEach(Array(matchingSchemes.prefix(8).enumerated()), id: \.element.id) { idx, item in
                                Button {
                                    onSelectURLSchemeFromSearch(item.spec.scheme)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text("\(item.spec.scheme)://")
                                            .font(.system(.callout, design: .monospaced).weight(.medium))
                                            .foregroundStyle(.primary)
                                            .frame(minWidth: 88, alignment: .leading)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(Color.secondary.opacity(0.09))
                                            )

                                        Text(item.spec.description)
                                            .font(.callout)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        Spacer(minLength: 8)

                                        if let app = item.currentApp {
                                            HStack(spacing: 6) {
                                                Image(nsImage: store.menuIcon(for: app))
                                                Text(app.name)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        } else {
                                            Text("未设置")
                                                .font(.caption)
                                                .foregroundStyle(.tertiary)
                                        }

                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < min(matchingSchemes.count, 8) - 1 {
                                    Divider().padding(.leading, 14)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func searchSection<Content: View>(
        title: String,
        count: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            SurfaceCard(padding: 0) {
                VStack(spacing: 0) {
                    content()
                }
            }
        }
    }

    // MARK: - Home Layout

    private var overviewHomeView: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let appColumns = width >= 880 ? 3 : 2

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // 1. Primary Section: 常用默认应用 (Single Unified Grouped List)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("常用默认应用")
                                .font(.headline)
                            Spacer()
                            Button("全部文件类型 (\(store.bindings.count))") {
                                onNavigate(.allTypes)
                            }
                            .buttonStyle(.link)
                            .font(.callout)
                        }

                        SurfaceCard(padding: 0) {
                            VStack(spacing: 0) {
                                webBrowserGroupedRow
                                Divider().padding(.leading, 56)
                                mailGroupedRow
                                Divider().padding(.leading, 56)
                                categoryGroupedRow(title: "视频播放", category: .video)
                                Divider().padding(.leading, 56)
                                categoryGroupedRow(title: "代码编辑", category: .code)
                                Divider().padding(.leading, 56)
                                categoryGroupedRow(title: "压缩与归档", category: .archive)
                                Divider().padding(.leading, 56)
                                categoryGroupedRow(title: "Markdown 与文本", category: .markdownAndText)
                            }
                        }
                    }

                    // 2. Unified File Inspection & Drop Entry
                    dropAndInspectCard

                    // 3. Compact Default Apps Section (Limited to 6 + View All)
                    if !topDefaultApps.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("常用应用")
                                    .font(.headline)
                                Spacer()
                                Button("查看全部 (\(totalDefaultAppsCount))") {
                                    onNavigate(.byApp)
                                }
                                .buttonStyle(.link)
                                .font(.callout)
                            }

                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: appColumns),
                                spacing: 10
                            ) {
                                ForEach(topDefaultApps) { summary in
                                    Button {
                                        onSelectAppFromSearch(summary.app.bundleID)
                                    } label: {
                                        SurfaceCard(padding: 11) {
                                            HStack(spacing: 10) {
                                                Image(nsImage: store.appIcon(for: summary.app))
                                                    .resizable()
                                                    .interpolation(.high)
                                                    .frame(width: 28, height: 28)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(summary.app.name)
                                                        .font(.callout.weight(.medium))
                                                        .foregroundStyle(.primary)
                                                        .lineLimit(1)
                                                    Text("默认 \(summary.ownedCount) 项")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }

                                                Spacer(minLength: 4)

                                                Image(systemName: "chevron.right")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(.tertiary)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Unified Drop & Inspect Entry

    private var dropAndInspectCard: some View {
        SurfaceCard(padding: 14) {
            HStack(spacing: 14) {
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(0.10))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("检查文件默认打开方式")
                        .font(.callout.weight(.medium))
                    Text("将任意文件或 .app 拖到窗口任意位置，或点击右侧选择文件（⌘O）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                Button {
                    onPickFileToInspect()
                } label: {
                    Text("检查文件…")
                }
                .buttonStyle(.bordered)
                .fixedSize()
            }
        }
    }

    // MARK: - Grouped Rows inside "常用默认应用"

    @ViewBuilder
    private var webBrowserGroupedRow: some View {
        let httpsBinding = store.urlSchemeBindings.first(where: { $0.spec.scheme == "https" })
        let httpBinding = store.urlSchemeBindings.first(where: { $0.spec.scheme == "http" })
        let summary = WebBrowserAssociationSummary.evaluate(https: httpsBinding, http: httpBinding)
        let candidates = mergedCandidates(httpsBinding?.candidateApps ?? [], httpBinding?.candidateApps ?? [])

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.blue)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.blue.opacity(0.11))
                    )

                Text("网页浏览")
                    .font(.callout.weight(.medium))
                    .frame(width: 116, alignment: .leading)

                if summary.isSplit {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isWebBrowserExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("分别设置")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.orange)
                            Image(systemName: isWebBrowserExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else if let uniformApp = summary.uniformApp {
                    HStack(spacing: 6) {
                        Image(nsImage: store.menuIcon(for: uniformApp))
                        Text(summary.displayText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text(summary.displayText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                Menu {
                    Section("同时将 HTTP 与 HTTPS 设为") {
                        ForEach(candidates) { app in
                            Button {
                                Task {
                                    if let httpsBinding {
                                        await store.setDefaultApp(app, for: httpsBinding)
                                    }
                                    if let httpBinding, httpBinding.currentApp?.bundleID != app.bundleID {
                                        await store.setDefaultApp(app, for: httpBinding)
                                    }
                                }
                            } label: {
                                HStack {
                                    Image(nsImage: store.menuIcon(for: app))
                                    Text(app.name)
                                }
                            }
                        }
                    }
                    Divider()
                    Button {
                        onNavigate(.urlSchemes)
                    } label: {
                        Label("在链接协议中分别管理", systemImage: "link")
                    }
                } label: {
                    Text(summary.isSplit ? "统一更改" : "更改")
                        .frame(width: 68)
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
                .disabled(candidates.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            // Expandable detail when HTTP and HTTPS differ
            if summary.isSplit && isWebBrowserExpanded {
                VStack(spacing: 0) {
                    if let httpsBinding {
                        Divider().padding(.leading, 56)
                        splitBrowserSubRow(label: "HTTPS (https://)", binding: httpsBinding)
                    }
                    if let httpBinding {
                        Divider().padding(.leading, 56)
                        splitBrowserSubRow(label: "HTTP (http://)", binding: httpBinding)
                    }
                }
                .background(Color.secondary.opacity(0.04))
            }
        }
    }

    private func splitBrowserSubRow(label: String, binding: URLSchemeBinding) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .frame(width: 116, alignment: .leading)

            if let app = binding.currentApp {
                Image(nsImage: store.menuIcon(for: app))
                Text(app.name)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            } else {
                Text("未设置")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            URLSchemeAppPickerMenu(binding: binding, width: 164)
                .controlSize(.small)
        }
        .padding(.leading, 56)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
    }

    private var mailGroupedRow: some View {
        let mailBinding = store.urlSchemeBindings.first(where: { $0.spec.scheme == "mailto" })
        let candidates = mailBinding?.candidateApps ?? []

        return HStack(spacing: 12) {
            Image(systemName: "envelope")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.cyan)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.cyan.opacity(0.11))
                )

            Text("邮件客户端")
                .font(.callout.weight(.medium))
                .frame(width: 116, alignment: .leading)

            if let app = mailBinding?.currentApp {
                HStack(spacing: 6) {
                    Image(nsImage: store.menuIcon(for: app))
                    Text("\(app.name) · mailto://")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text("未设置")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            Menu {
                ForEach(candidates) { app in
                    Button {
                        Task {
                            if let mailBinding {
                                await store.setDefaultApp(app, for: mailBinding)
                            }
                        }
                    } label: {
                        HStack {
                            Image(nsImage: store.menuIcon(for: app))
                            Text(app.name)
                        }
                    }
                }
            } label: {
                Text("更改")
                    .frame(width: 68)
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize()
            .disabled(candidates.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func categoryGroupedRow(title: String, category: FileCategory) -> some View {
        let items = store.bindings.filter { $0.spec.category == category }
        let summary = CategoryAssociationSummary.evaluate(bindings: items)
        let recommended = store.recommendedApps(for: items, limit: 8)

        return HStack(spacing: 12) {
            Image(systemName: category.systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(category.accentColor)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(category.accentColor.opacity(0.11))
                )

            Text(title)
                .font(.callout.weight(.medium))
                .frame(width: 116, alignment: .leading)

            if let uniformApp = summary.uniformApp {
                HStack(spacing: 6) {
                    Image(nsImage: store.menuIcon(for: uniformApp))
                    Text(summary.primaryDisplayText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            } else {
                Text(summary.primaryDisplayText)
                    .font(.callout)
                    .foregroundStyle(summary.isMixed ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 10)

            Menu {
                Section("将「\(category.title)」统一设为") {
                    ForEach(recommended) { app in
                        let supportCount = items.filter { $0.candidateApps.contains(where: { $0.bundleID == app.bundleID }) }.count
                        Button {
                            let plan = store.buildBatchImpactPlan(
                                targetApp: app,
                                for: items,
                                title: "批量设置\(category.title)"
                            )
                            onRequestBatchPlan(plan)
                        } label: {
                            HStack {
                                Image(nsImage: store.menuIcon(for: app))
                                Text("\(app.name)（支持 \(supportCount)/\(items.count) 项）")
                            }
                        }
                    }
                }
                Divider()
                Button {
                    if let picked = store.chooseOtherApplication() {
                        let plan = store.buildBatchImpactPlan(
                            targetApp: picked,
                            for: items,
                            title: "批量设置\(category.title)"
                        )
                        onRequestBatchPlan(plan)
                    }
                } label: {
                    Label("选择其他应用...", systemImage: "folder")
                }
                Divider()
                Button {
                    onNavigate(.category(category))
                } label: {
                    Label("逐项查看「\(category.title)」", systemImage: "list.bullet")
                }
            } label: {
                Text("更改")
                    .frame(width: 68)
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize()
            .disabled(items.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func mergedCandidates(_ lhs: [AppInfo], _ rhs: [AppInfo]) -> [AppInfo] {
        var seen: Set<String> = []
        var result: [AppInfo] = []
        for app in lhs + rhs where seen.insert(app.bundleID).inserted {
            result.append(app)
        }
        return result
    }
}
