import AppKit
import DefaultAppsCore
import SwiftUI

struct ExtensionInspectorView: View {
    @EnvironmentObject private var store: LaunchServicesStore
    let selectedBindings: [ExtensionBinding]
    let onSelectExtension: (String) -> Void
    let onClearSelection: () -> Void
    let onJumpToApp: (String) -> Void
    let onRequestBatchPlan: (BatchImpactPlan) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if selectedBindings.count > 1 {
                    multiSelectionInspectorContent(selectedBindings)
                } else if let binding = selectedBindings.first {
                    extensionInspectorContent(binding)
                } else if let dropped = store.droppedInspection {
                    droppedFileInspectorContent(dropped)
                } else {
                    emptyInspectorContent
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.4))
    }

    // MARK: - Multi-Selection Batch Inspector

    @ViewBuilder
    private func multiSelectionInspectorContent(_ items: [ExtensionBinding]) -> some View {
        let recommended = store.recommendedApps(for: items, limit: 8)
        let summary = CategoryAssociationSummary.evaluate(bindings: items)

        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.badge.plus")
                .font(.system(size: 28))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("已选中 \(items.count) 项后缀")
                    .font(.headline)
                Text(summary.primaryDisplayText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }

        SurfaceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("选中的文件类型")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("取消选择") {
                        onClearSelection()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(items) { item in
                        Text(".\(item.spec.ext)")
                            .font(.caption.monospaced().weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.secondary.opacity(0.11))
                            )
                    }
                }
            }
        }

        SurfaceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Label("批量设为默认应用", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if recommended.isEmpty {
                    Text("所选后缀没有共同声明的候选应用，可以手动选择任意本地应用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(recommended) { app in
                            let supportCount = items.filter { $0.candidateApps.contains(where: { $0.bundleID == app.bundleID }) }.count
                            HStack(spacing: 8) {
                                Image(nsImage: store.appIcon(for: app))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 22, height: 22)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name)
                                        .font(.callout)
                                        .lineLimit(1)
                                    Text("支持 \(supportCount)/\(items.count) 项")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer(minLength: 4)

                                Button("批量设置") {
                                    let plan = store.buildBatchImpactPlan(
                                        targetApp: app,
                                        for: items,
                                        title: "批量设置 \(items.count) 项后缀"
                                    )
                                    onRequestBatchPlan(plan)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Divider()

                Button {
                    if let picked = store.chooseOtherApplication() {
                        let plan = store.buildBatchImpactPlan(
                            targetApp: picked,
                            for: items,
                            title: "批量设置 \(items.count) 项后缀"
                        )
                        onRequestBatchPlan(plan)
                    }
                } label: {
                    Label("选择其他应用...", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Selected Extension Inspector

    @ViewBuilder
    private func extensionInspectorContent(_ binding: ExtensionBinding) -> some View {
        let siblings = store.sharedExtensions(for: binding)

        HStack(spacing: 12) {
            Image(nsImage: store.fileTypeIcon(for: binding.utType))
                .resizable()
                .interpolation(.high)
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(".\(binding.spec.ext)")
                        .font(.title3.monospaced().weight(.bold))
                    Text(binding.spec.category.title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
                Text(binding.spec.description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }

        // Current Default App Card
        SurfaceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Label("当前默认应用", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if let app = binding.currentApp {
                    HStack(spacing: 10) {
                        Image(nsImage: store.appIcon(for: app))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.name)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                if let ver = app.version {
                                    Text("v\(ver)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(app.bundleID)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([app.url])
                        } label: {
                            Label("访达", systemImage: "folder")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            onJumpToApp(app.bundleID)
                        } label: {
                            Label("管理此应用", systemImage: "app.badge.checkmark")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    Text("系统尚未为此扩展名指定默认应用。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }

        // UTI Metadata Card
        SurfaceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("系统 UTI 剖析", systemImage: "tag")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(binding.utiIdentifier, forType: .string)
                        store.showToast(.info, "已复制 UTI：\(binding.utiIdentifier)")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("复制 UTI 标识符")
                }

                Text(binding.utiIdentifier)
                    .font(.caption.monospaced().weight(.medium))
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.secondary.opacity(0.09))
                    )

                if let mime = binding.preferredMIMEType {
                    HStack {
                        Text("MIME")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(mime)
                            .font(.caption.monospaced())
                    }
                }

                if binding.isDynamicUTI {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text("动态 UTI（dyn.*），系统尚未注册明确类型定义。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if !siblings.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Label("共享此 UTI 的扩展名", systemImage: "arrow.triangle.branch")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text("更改 .\(binding.spec.ext) 将同步更新以下扩展名：")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(siblings, id: \.self) { ext in
                                Button {
                                    onSelectExtension(ext)
                                } label: {
                                    Text(".\(ext)")
                                        .font(.caption.monospaced().weight(.semibold))
                                        .lineLimit(1)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                                        .foregroundStyle(.orange)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if !binding.supertypes.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("继承自 (Conforms To)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(binding.supertypes.prefix(6), id: \.self) { parent in
                            Text("↳ \(parent)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
        }

        // Candidate Apps Quick Switcher
        SurfaceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Label("支持此类型的应用 (\(binding.candidateApps.count))", systemImage: "square.stack.3d.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if binding.candidateApps.isEmpty {
                    Text("系统未列出声明支持此 UTI 的候选应用，可手动指定任意应用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(binding.candidateApps) { app in
                            let isCurrent = app.bundleID == binding.currentApp?.bundleID
                            HStack(spacing: 8) {
                                Image(nsImage: store.appIcon(for: app))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 22, height: 22)

                                Text(app.name)
                                    .font(.callout)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                if isCurrent {
                                    Label("当前", systemImage: "checkmark.circle.fill")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.green)
                                } else {
                                    Button("设为默认") {
                                        Task {
                                            await store.setDefaultApp(app, for: binding)
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .disabled(store.isMutating)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Divider()

                Button {
                    if let picked = store.chooseOtherApplication() {
                        Task {
                            await store.setDefaultApp(picked, for: binding)
                        }
                    }
                } label: {
                    Label("选择其他应用...", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(binding.utType == nil || store.isMutating)
            }
        }
    }

    // MARK: - Dropped File Inspector

    @ViewBuilder
    private func droppedFileInspectorContent(_ info: DroppedFileInspection) -> some View {
        let isManaged = !info.ext.isEmpty && store.isExtensionManaged(info.ext)

        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: info.fileURL.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(info.fileURL.lastPathComponent)
                    .font(.headline)
                    .lineLimit(2)
                if let size = info.fileSize {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        if !info.ext.isEmpty && !isManaged {
            SurfaceCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(".\(info.ext) 尚未加入管理列表")
                        .font(.callout.weight(.medium))
                    Text("你可以直接查看下方诊断结果，或点击按钮将其保存到自定义列表。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("加入管理") {
                        if let added = store.addCustomExtension(info.ext) {
                            onSelectExtension(added)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }

        SurfaceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Label("单文件属性诊断", systemImage: "stethoscope")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text("UTI: \(info.utiIdentifier)")
                    .font(.caption.monospaced())
                    .textSelection(.enabled)

                if info.hasPerFileOverride {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("存在单文件 OpenWith 覆盖：优先使用「\(info.fileSpecificApp?.name ?? "指定应用")」。")
                            .font(.caption)
                    }
                    Button("清除单文件覆盖") {
                        store.clearPerFileOverride(for: info.fileURL)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("无单文件覆盖，正常遵循全局默认设置。")
                            .font(.caption)
                    }
                }

                Divider()

                Text(info.fileURL.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: - Empty Inspector

    private var emptyInspectorContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 10) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 30))
                    .foregroundStyle(.tertiary)
                Text("选择文件类型查看详情")
                    .font(.headline)
                Text("单选可查看 UTI、共享后缀与候选应用；按住 ⌘ 或 ⇧ 多选可批量更改默认应用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)

            SurfaceCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("快捷键")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    shortcutRow("⌘O", "检查文件")
                    shortcutRow("⌘R", "刷新系统状态")
                    shortcutRow("⌥⌘I", "显示 / 隐藏检查器")
                    shortcutRow("⌘,", "打开设置")
                }
            }
        }
    }

    private func shortcutRow(_ key: String, _ title: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(key)
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.secondary.opacity(0.14))
                )
        }
    }
}
