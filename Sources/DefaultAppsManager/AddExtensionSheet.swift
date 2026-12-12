import AppKit
import DefaultAppsCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Add Custom Extension Sheet

struct AddExtensionSheet: View {
    @EnvironmentObject private var store: LaunchServicesStore
    @Environment(\.dismiss) private var dismiss
    @State private var inputExt = ""
    let onAdded: (String) -> Void

    private let quickSuggestions = ["heif", "dmg", "eml", "org", "torrent", "db", "har", "excalidraw"]

    private var cleanedExt: String {
        AssociationKey.fileExtension(inputExt) ?? ""
    }

    private var previewUTType: UTType? {
        guard !cleanedExt.isEmpty else { return nil }
        return store.backend.resolveUTType(forExtension: cleanedExt)
    }

    private var previewApp: AppInfo? {
        guard let ut = previewUTType else { return nil }
        return store.backend.defaultApp(for: ut)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                SidebarIconBadge(systemImage: "doc.badge.plus", color: .blue)
                    .scaleEffect(1.2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("查询或添加任意文件后缀")
                        .font(.title3.weight(.semibold))
                    Text("输入任意扩展名即可实时解析系统 UTI 与当前默认应用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                Text(".")
                    .font(.title3.monospaced().weight(.bold))
                    .foregroundStyle(.secondary)
                TextField("输入扩展名，如 dmg、eml、heif", text: $inputExt)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submit() }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("常用补充建议")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(quickSuggestions.prefix(6), id: \.self) { suggestion in
                        Button(".\(suggestion)") {
                            inputExt = suggestion
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            if !cleanedExt.isEmpty {
                SurfaceCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("系统 UTI")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(previewUTType?.identifier ?? "未注册")
                                .font(.caption.monospaced())
                        }
                        HStack(spacing: 8) {
                            Text("当前默认")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let app = previewApp {
                                Image(nsImage: store.appIcon(for: app))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 18, height: 18)
                                Text(app.name)
                                    .font(.callout.weight(.medium))
                            } else {
                                Text("无默认应用")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("添加到列表") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(cleanedExt.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func submit() {
        if let added = store.addCustomExtension(inputExt) {
            onAdded(added)
            dismiss()
        }
    }
}

// MARK: - Add Custom URL Scheme Sheet

struct AddURLSchemeSheet: View {
    @EnvironmentObject private var store: LaunchServicesStore
    @Environment(\.dismiss) private var dismiss
    @State private var inputScheme = ""
    let onAdded: (String) -> Void

    private let suggestions = ["vscode", "cursor", "obsidian", "slack", "tg", "notion"]

    private var cleanedScheme: String {
        AssociationKey.scheme(inputScheme) ?? ""
    }

    private var previewApp: AppInfo? {
        guard !cleanedScheme.isEmpty else { return nil }
        return store.backend.defaultApp(forURLScheme: cleanedScheme, sampleURL: "\(cleanedScheme)://example")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                SidebarIconBadge(systemImage: "link.badge.plus", color: .cyan)
                    .scaleEffect(1.2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("添加自定义链接协议")
                        .font(.title3.weight(.semibold))
                    Text("检查并接管任意 URL Scheme（如 vscode://、obsidian://）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                TextField("输入协议名，如 vscode", text: $inputScheme)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submit() }
                Text("://")
                    .font(.title3.monospaced().weight(.bold))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                ForEach(suggestions, id: \.self) { s in
                    Button("\(s)://") {
                        inputScheme = s
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if !cleanedScheme.isEmpty {
                SurfaceCard(padding: 12) {
                    HStack(spacing: 8) {
                        Text("当前处理应用")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let app = previewApp {
                            Image(nsImage: store.appIcon(for: app))
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 18, height: 18)
                            Text(app.name)
                                .font(.callout.weight(.medium))
                        } else {
                            Text("未注册默认处理程序")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("添加协议") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(cleanedScheme.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func submit() {
        if let added = store.addCustomURLScheme(inputScheme) {
            onAdded(added)
            dismiss()
        }
    }
}

// MARK: - Batch Impact Preview Sheet

struct BatchImpactSheet: View {
    @EnvironmentObject private var store: LaunchServicesStore
    @Environment(\.dismiss) private var dismiss
    @State var plan: BatchImpactPlan
    @State private var isExecuting = false
    @State private var report: BatchExecutionReport? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image(nsImage: store.appIcon(for: plan.targetApp))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.title)
                        .font(.title3.weight(.semibold))
                    Text("目标应用：\(plan.targetApp.name) · 声明支持 \(plan.supportedRequestedCount)/\(plan.requestedExtensionCount) 项所选后缀")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(18)

            Divider()

            if let report {
                // Execution Report Summary
                HStack(spacing: 10) {
                    Image(systemName: report.unsuccessfulGroupCount == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(report.unsuccessfulGroupCount == 0 ? .green : (report.changedGroupCount == 0 ? .red : .orange))
                    Text(report.summaryText)
                        .font(.callout.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                List(report.results) { item in
                    HStack(spacing: 10) {
                        Text(item.displayLabel)
                            .font(.callout.monospaced().weight(.medium))
                            .frame(minWidth: 110, alignment: .leading)
                        Text(item.utiOrScheme)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Text(item.status.shortLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(colorForStatus(item.status))
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            } else {
                // Impact Summary Bar
                HStack(spacing: 10) {
                    pill("将处理 \(plan.selectedUTIGroupCount) 组唯一 UTI", color: .blue)
                    pill("涉及 \(plan.selectedTotalSuffixCount) 个后缀", color: .indigo)
                    if plan.collateralSuffixCount > 0 {
                        pill("含 \(plan.collateralSuffixCount) 个共享 UTI 连带后缀", color: .orange)
                    }
                    if plan.alreadyMatchedGroupCount > 0 {
                        pill("原已一致 \(plan.alreadyMatchedGroupCount) 组", color: .green)
                    }
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                List {
                    ForEach(plan.groups.indices, id: \.self) { idx in
                        let group = plan.groups[idx]
                        HStack(alignment: .center, spacing: 10) {
                            Toggle("", isOn: $plan.groups[idx].isSelected)
                                .labelsHidden()
                                .disabled(!group.isActionable || isExecuting)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(group.requestedExtensions.map { ".\($0)" }.joined(separator: "、"))
                                        .font(.callout.monospaced().weight(.semibold))

                                    if !group.collateralExtensions.isEmpty {
                                        Text("连带 \(group.collateralExtensions.map { ".\($0)" }.joined(separator: "、"))")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(Color.orange.opacity(0.14)))
                                    }

                                    if !group.isSupportedByTarget && group.utType != nil && !group.isAlreadyMatched {
                                        Text("未声明支持")
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(Color.secondary.opacity(0.13)))
                                    }
                                }

                                Text(group.utiIdentifier)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 8)

                            if group.utType == nil {
                                Text("系统未注册 UTI")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if group.isAlreadyMatched {
                                Label("原已一致", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else {
                                HStack(spacing: 6) {
                                    Text(group.currentApp?.name ?? "未设置")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Image(systemName: "arrow.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    Text(group.targetApp.name)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                if report == nil {
                    Button("仅选声明支持项") {
                        for i in plan.groups.indices {
                            plan.groups[i].isSelected = plan.groups[i].isSupportedByTarget && plan.groups[i].isActionable
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(isExecuting)

                    Button("全选可变更项") {
                        for i in plan.groups.indices where plan.groups[i].isActionable {
                            plan.groups[i].isSelected = true
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(isExecuting)
                }

                Spacer()

                if report != nil {
                    Button("完成") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("取消") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isExecuting)

                    Button {
                        isExecuting = true
                        let snapshot = plan
                        Task {
                            let res = await store.executeBatchPlan(snapshot)
                            isExecuting = false
                            report = res
                        }
                    } label: {
                        if isExecuting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("执行更改（\(plan.selectedUTIGroupCount) 组 UTI）")
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(plan.selectedUTIGroupCount == 0 || isExecuting || store.isMutating)
                }
            }
            .padding(16)
        }
        .frame(width: 640, height: 480)
        .interactiveDismissDisabled(isExecuting)
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.13)))
    }

    private func colorForStatus(_ status: AssociationMutationStatus) -> Color {
        switch status {
        case .changed: return .green
        case .alreadyMatched: return .secondary
        case .cancelled, .notApplied: return .orange
        case .failed: return .red
        }
    }
}

// MARK: - Import Backup Dry-Run Preview Sheet (with Shared-UTI Conflict Resolution & Verifiable Report)

struct ImportBackupSheet: View {
    @EnvironmentObject private var store: LaunchServicesStore
    @Environment(\.dismiss) private var dismiss
    @State var plan: BackupImportPlan
    @State private var showOnlyActionable = false
    @State private var isApplying = false
    @State private var report: BackupApplyReport? = nil

    private var visibleItemIndices: [Int] {
        var seen = Set<String>()
        return plan.items.indices.filter { idx in
            guard report == nil else { return true }
            let item = plan.items[idx]
            if item.status == .willChange, let uti = item.utiIdentifier {
                return seen.insert(uti).inserted
            }
            // Conflicts have their own group picker until the per-item report is available.
            return item.status != .sharedUTIConflict && (!showOnlyActionable || item.status == .willChange)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                SidebarIconBadge(systemImage: "square.and.arrow.down.fill", color: .indigo)
                    .scaleEffect(1.25)
                VStack(alignment: .leading, spacing: 2) {
                    Text(report == nil ? "恢复默认应用配置预览" : "配置恢复核对结果")
                        .font(.title3.weight(.semibold))
                    Text("\(plan.sourceURL.lastPathComponent) · 导出于 \(plan.exportedAt)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(18)

            Divider()

            // Summary Pills or Post-Apply Banner
            if let report {
                HStack(spacing: 10) {
                    Image(systemName: report.toastStyle == .success || report.toastStyle == .info ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(reportColor(report.toastStyle))
                    Text(report.summaryText)
                        .font(.callout.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Color(nsColor: .windowBackgroundColor))
            } else {
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if plan.actionableCount > 0 {
                                summaryPill("待变更 \(plan.actionableCount) 项", color: .blue)
                            }
                            if !plan.conflictGroups.isEmpty {
                                summaryPill("共享 UTI 冲突 \(plan.conflictGroups.count) 组", color: .red)
                            }
                            if plan.matchedCount > 0 {
                                summaryPill("已一致 \(plan.matchedCount)", color: .green)
                            }
                            if plan.appNotInstalledCount > 0 {
                                summaryPill("目标未安装 \(plan.appNotInstalledCount)", color: .orange)
                            }
                            if plan.unregisteredTypeCount > 0 {
                                summaryPill("类型不可用 \(plan.unregisteredTypeCount)", color: .secondary)
                            }
                            if plan.invalidEntryCount > 0 {
                                summaryPill("无效条目 \(plan.invalidEntryCount)", color: .red)
                            }
                        }
                    }
                    Spacer()
                    Toggle("仅看变更/冲突", isOn: $showOnlyActionable)
                        .disabled(isApplying)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Color(nsColor: .windowBackgroundColor))
            }

            Divider()

            // Body
            if plan.items.isEmpty {
                ContentUnavailableView("备份中没有可用条目", systemImage: "doc.badge.questionmark")
                    .frame(maxHeight: .infinity)
            } else if report == nil && plan.isCompletelyMatched {
                ContentUnavailableView(
                    "完全一致",
                    systemImage: "checkmark.seal.fill",
                    description: Text("备份中的全部 \(plan.items.count) 项关联已与当前系统一致，无需更改。")
                )
                .frame(maxHeight: .infinity)
            } else if report == nil && plan.hasOnlyUnavailableItems {
                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("备份中的所有条目在当前系统均不可用（目标应用未安装、类型未注册或备份条目无效），未执行任何更改。")
                            .font(.callout)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    itemsListView
                }
            } else {
                List {
                    // Shared UTI Conflict Resolution Section (before applying)
                    if report == nil && !plan.conflictGroups.isEmpty {
                        Section {
                            ForEach($plan.conflictGroups) { group in
                                conflictGroupRow(group)
                            }
                        } header: {
                            Label("共享 UTI 冲突（请先选择目标应用或跳过，未解决的冲突组不会执行）", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }

                    let indices = visibleItemIndices
                    if !indices.isEmpty {
                        Section {
                            ForEach(indices, id: \.self) { idx in
                                backupItemRow(index: idx)
                            }
                        } header: {
                            Text(report == nil ? "选择恢复范围（共享同一 UTI 的后缀将一起更改）" : "逐项核对结果（\(plan.items.count) 项）")
                                .font(.caption.weight(.semibold))
                        }
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            // Footer
            HStack {
                if report == nil {
                    Button("全选待变更") {
                        for i in plan.items.indices where plan.items[i].status == .willChange {
                            plan.items[i].isSelected = true
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(plan.actionableCount == 0 || isApplying)

                    Button("取消全选") {
                        plan.deselectAll()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(isApplying || (plan.selectedActionableCount == 0 && plan.conflictGroups.allSatisfy { $0.resolution == .skip }))
                }

                Spacer()

                if report != nil {
                    Button("完成") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("取消") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isApplying)

                    Button {
                        isApplying = true
                        let snapshot = plan
                        Task {
                            let result = await store.applyImportPlan(snapshot)
                            plan = result.updatedPlan
                            report = result
                            isApplying = false
                        }
                    } label: {
                        if isApplying {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("恢复所选 \(plan.selectedActionableCount) 组")
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(plan.selectedActionableCount == 0 || isApplying || store.isLoading || store.isMutating)
                }
            }
            .padding(16)
        }
        .frame(width: 680, height: 520)
        .interactiveDismissDisabled(isApplying)
    }

    private var itemsListView: some View {
        List {
            ForEach(plan.items.indices, id: \.self) { idx in
                backupItemRow(index: idx)
            }
        }
        .listStyle(.inset)
    }

    @ViewBuilder
    private func conflictGroupRow(_ binding: Binding<BackupUTIConflictGroup>) -> some View {
        let group = binding.wrappedValue
        let installedOptions = group.options.filter { $0.app != nil }
        let uninstalledOptions = group.options.filter { $0.app == nil }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text((plan.affectedExtensionsByUTI[group.utiIdentifier] ?? group.allExtensions).map { ".\($0)" }.joined(separator: " / "))
                    .font(.callout.monospaced().weight(.semibold))
                Text("(\(group.utiIdentifier))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                if group.resolution != .skip && group.chosenApp == nil {
                    Text("未解决（将跳过）")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }

            HStack(spacing: 8) {
                Picker("目标处理方式", selection: binding.resolution) {
                    Text("请选择…").tag(BackupConflictResolution.unresolved)
                    ForEach(installedOptions) { opt in
                        let extsText = opt.extensions.map { ".\($0)" }.joined(separator: "、")
                        if let app = opt.app {
                            Text("统一设为 \(app.name)（来自 \(extsText)）")
                                .tag(BackupConflictResolution.chooseBundleID(opt.bundleID))
                        }
                    }
                    Text("跳过此组").tag(BackupConflictResolution.skip)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .disabled(isApplying)
            }

            if !uninstalledOptions.isEmpty {
                let details = uninstalledOptions.map { opt in
                    let extsText = opt.extensions.map { ".\($0)" }.joined(separator: "、")
                    return "\(opt.bundleID)（来自 \(extsText)）"
                }.joined(separator: "；")
                Text("未安装（不可选）：\(details)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func backupItemRow(index idx: Int) -> some View {
        let item = plan.items[idx]
        HStack(spacing: 10) {
            if report == nil {
                Toggle("", isOn: Binding(
                    get: { plan.items[idx].isSelected },
                    set: { plan.selectItem(at: idx, selected: $0) }
                ))
                    .labelsHidden()
                    .disabled(item.status != .willChange || isApplying)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayKey)
                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                if let uti = item.utiIdentifier, let affected = plan.affectedExtensionsByUTI[uti],
                   affected.count > 1, item.status == .willChange || item.status == .sharedUTIConflict {
                    Text("联动 " + affected.filter { $0 != item.key }.map { ".\($0)" }.joined(separator: "、"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .frame(minWidth: 84, alignment: .leading)

            if report != nil {
                Text(item.outcome.label)
                    .font(.callout)
                    .foregroundStyle(outcomeColor(item.outcome))
            } else {
                switch item.status {
                case .willChange:
                    HStack(spacing: 6) {
                        Text(item.currentApp?.name ?? "未设置")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        if let target = item.targetApp {
                            Image(nsImage: store.appIcon(for: target))
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 16, height: 16)
                            Text(target.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                        }
                    }
                case .alreadyMatched:
                    Label("已一致（\(item.targetApp?.name ?? item.targetBundleID)）", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                case .appNotInstalled:
                    Label("目标应用未安装 (\(item.targetBundleID))", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                case .invalidEntry:
                    Label(item.outcome.label, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                case .unregisteredType:
                    Label("类型不可用（系统未注册 UTI）", systemImage: "questionmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .sharedUTIConflict:
                    Label("共享 UTI 冲突（请先在上方冲突区处理）", systemImage: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Spacer()
        }
        .padding(.vertical, 3)
    }

    private func summaryPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.13)))
    }

    private func reportColor(_ style: ToastMessage.Style) -> Color {
        switch style {
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        case .info: return .accentColor
        }
    }

    private func outcomeColor(_ outcome: BackupItemOutcome) -> Color {
        switch outcome {
        case .changed: return .green
        case .alreadyMatched: return .secondary
        case .skipped, .cancelled, .notApplied, .unavailable: return .orange
        case .failed: return .red
        case .pending: return .secondary
        }
    }
}
