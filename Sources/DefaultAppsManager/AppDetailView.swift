import AppKit
import DefaultAppsCore
import SwiftUI

struct ByAppManagementView: View {
    @EnvironmentObject private var store: LaunchServicesStore
    let externalSearchText: String
    @Binding var preselectedAppBundleID: String?
    let onInspectExtension: (String) -> Void
    let onRequestBatchPlan: (BatchImpactPlan) -> Void

    @State private var selectedAppID: String?
    @State private var onlyOwnedApps = false

    private var effectiveQuery: String {
        externalSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var summaries: [LaunchServicesStore.AppSummary] {
        var all = store.cachedAppSummaries
        if onlyOwnedApps {
            all = all.filter { $0.ownedCount > 0 }
        }
        let q = effectiveQuery
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.app.name.localizedCaseInsensitiveContains(q)
                || $0.app.bundleID.localizedCaseInsensitiveContains(q)
        }
    }

    /// Strict match against currently visible search/filter results so 0 results clears old details.
    private var selectedSummary: LaunchServicesStore.AppSummary? {
        guard !summaries.isEmpty else { return nil }
        if let id = selectedAppID, let match = summaries.first(where: { $0.id == id }) {
            return match
        }
        return summaries.first
    }

    var body: some View {
        HSplitView {
            // Left: App List (uses single toolbar search box; no duplicate local search input)
            VStack(spacing: 0) {
                Picker("", selection: $onlyOwnedApps) {
                    Text("全部支持 (\(store.cachedAppSummaries.count))").tag(false)
                    Text("默认应用 (\(store.cachedAppSummaries.filter { $0.ownedCount > 0 }.count))").tag(true)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .padding(10)

                Divider()

                if summaries.isEmpty {
                    ContentUnavailableView(
                        "未找到匹配应用",
                        systemImage: "app.dashed",
                        description: Text("请调整搜索关键词或切换筛选范围。")
                    )
                } else {
                    List(summaries, selection: $selectedAppID) { item in
                        HStack(spacing: 10) {
                            Image(nsImage: store.appIcon(for: item.app))
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 28, height: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.app.name)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                Text("默认 \(item.ownedCount) · 支持 \(item.supportedCount)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            if item.ownedCount > 0 {
                                Text("\(item.ownedCount)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.vertical, 4)
                        .tag(item.id)
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 235, idealWidth: 265, maxWidth: 330)

            // Right: Selected App Details (clears cleanly when search/filter yields 0 matches)
            if let current = selectedSummary {
                appDetailPane(for: current)
                    .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    effectiveQuery.isEmpty ? "选择左侧应用" : "没有匹配的应用",
                    systemImage: effectiveQuery.isEmpty ? "app.badge.checkmark" : "magnifyingglass",
                    description: Text(
                        effectiveQuery.isEmpty
                            ? "查看每个应用当前接管的文件后缀，或一键将其支持的全部类型切换到它。"
                            : "当前搜索「\(effectiveQuery)」没有找到对应的本地应用。"
                    )
                )
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            applyPreselectionIfNeeded()
        }
        .onChange(of: preselectedAppBundleID) { _, _ in
            applyPreselectionIfNeeded()
        }
        .onChange(of: effectiveQuery) { _, _ in
            if summaries.isEmpty {
                selectedAppID = nil
            } else if let current = selectedAppID, !summaries.contains(where: { $0.id == current }) {
                selectedAppID = summaries.first?.id
            }
        }
        .onChange(of: onlyOwnedApps) { _, _ in
            if summaries.isEmpty {
                selectedAppID = nil
            } else if let current = selectedAppID, !summaries.contains(where: { $0.id == current }) {
                selectedAppID = summaries.first?.id
            }
        }
    }

    private func applyPreselectionIfNeeded() {
        if let target = preselectedAppBundleID {
            selectedAppID = target
            onlyOwnedApps = false
            preselectedAppBundleID = nil
        } else if selectedAppID == nil {
            selectedAppID = summaries.first?.id
        }
    }

    @ViewBuilder
    private func appDetailPane(for summary: LaunchServicesStore.AppSummary) -> some View {
        let owned = store.bindingsOwned(by: summary.app.bundleID)
        let claimable = store.bindingsSupportedButNotOwned(by: summary.app.bundleID)

        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: store.appIcon(for: summary.app))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(summary.app.name)
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)
                        if let ver = summary.app.version {
                            Text("v\(ver)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.12)))
                        }
                        if summary.app.isSystemApp {
                            Text("系统内置")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.10)))
                        }
                    }
                    Text(summary.app.bundleID)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    if !claimable.isEmpty {
                        Button {
                            let plan = store.buildBatchImpactPlan(
                                targetApp: summary.app,
                                for: claimable,
                                title: "切换到 \(summary.app.name)"
                            )
                            onRequestBatchPlan(plan)
                        } label: {
                            Label("一键接管 (\(claimable.count))", systemImage: "checkmark.circle.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(store.batchProgress != nil)
                    }

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([summary.app.url])
                    } label: {
                        Label("访达", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("在访达中显示 \(summary.app.url.path)")
                }
            }
            .padding(14)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            List {
                Section {
                    if owned.isEmpty {
                        Text("当前没有任何受管列表中的后缀默认由此应用打开。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(owned) { binding in
                            ExtensionRowView(
                                binding: binding,
                                showRemoveButton: binding.spec.category == .custom,
                                onInspect: { onInspectExtension(binding.spec.ext) }
                            )
                        }
                    }
                } header: {
                    HStack {
                        Text("当前默认由此应用打开")
                            .font(.subheadline.weight(.semibold))
                        Text("\(owned.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if claimable.isEmpty {
                        Text("此应用声明支持的所有受管后缀均已设为默认。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(claimable) { binding in
                            HStack(spacing: 10) {
                                Image(nsImage: store.fileTypeIcon(for: binding.utType))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 22, height: 22)

                                ExtensionPillBadge(
                                    ext: binding.spec.ext,
                                    tint: binding.spec.category.accentColor,
                                    minWidth: 66
                                )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(binding.spec.description)
                                        .font(.body)
                                        .lineLimit(1)
                                    if let cur = binding.currentApp {
                                        HStack(spacing: 4) {
                                            Text("当前：")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            Image(nsImage: store.menuIcon(for: cur))
                                            Text(cur.name)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }

                                Spacer()

                                if store.busyKey == "ext:\(binding.spec.ext)" {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Button("设为默认") {
                                        Task {
                                            await store.setDefaultApp(summary.app, for: binding)
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onInspectExtension(binding.spec.ext)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("支持但目前由其他应用打开")
                            .font(.subheadline.weight(.semibold))
                        Text("\(claimable.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.inset)
        }
    }
}
