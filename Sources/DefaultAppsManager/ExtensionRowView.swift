import AppKit
import DefaultAppsCore
import SwiftUI

struct ExtensionRowView: View {
    @EnvironmentObject private var store: LaunchServicesStore
    @EnvironmentObject private var preferences: AppPreferences
    let binding: ExtensionBinding
    let showRemoveButton: Bool
    var isCompactWidth: Bool = false
    var onInspect: (() -> Void)? = nil

    private var isBusy: Bool {
        store.busyKey == "ext:\(binding.spec.ext)"
    }

    private var sharedSiblings: [String] {
        store.sharedExtensions(for: binding)
    }

    private var pickerWidth: CGFloat {
        isCompactWidth ? 160 : 182
    }

    var body: some View {
        HStack(spacing: 10) {
            // Crisp macOS file type icon
            Image(nsImage: store.fileTypeIcon(for: binding.utType))
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            // Monospace extension badge
            ExtensionPillBadge(
                ext: binding.spec.ext,
                tint: binding.spec.category.accentColor,
                minWidth: isCompactWidth ? 60 : 68
            )

            // Description & optional technical details
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(binding.spec.description)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if !isCompactWidth {
                        if !sharedSiblings.isEmpty {
                            Text("共享 ×\(sharedSiblings.count + 1)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.secondary.opacity(0.11)))
                                .help("与 \(sharedSiblings.map { ".\($0)" }.joined(separator: "、")) 共享同一系统 UTI (\(binding.utiIdentifier))，修改时将同步生效")
                        }

                        if preferences.showTechnicalDetailsInList && binding.isDynamicUTI {
                            Text("动态")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.orange.opacity(0.13)))
                                .help("macOS 动态生成的 UTI，尚未有应用正式声明此类型")
                        }
                    }
                }

                if preferences.showTechnicalDetailsInList {
                    Text(binding.utiIdentifier)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            // Optional candidate count (only when technical details enabled and window not narrow)
            if preferences.showTechnicalDetailsInList && !isCompactWidth {
                if binding.candidateApps.count > 1 {
                    Text("\(binding.candidateApps.count) 个可选")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(width: 58, alignment: .trailing)
                } else {
                    Spacer().frame(width: 58)
                }
            }

            // Current default app & switcher
            if isBusy {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("等待确认...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: pickerWidth, alignment: .trailing)
            } else {
                ExtensionAppPickerMenu(binding: binding, width: pickerWidth)
            }

            if showRemoveButton {
                Button {
                    store.removeCustomExtension(binding.spec.ext)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("从自定义列表中移除（不改变系统默认关联）")
            }
        }
        .padding(.vertical, preferences.showTechnicalDetailsInList ? 5 : 4)
        .contextMenu {
            if let onInspect {
                Button {
                    onInspect()
                } label: {
                    Label("在检查器中查看详情", systemImage: "sidebar.right")
                }
                Divider()
            }

            if !binding.candidateApps.isEmpty {
                Menu("更改默认应用为") {
                    ForEach(binding.candidateApps) { app in
                        Button {
                            Task {
                                await store.setDefaultApp(app, for: binding)
                            }
                        } label: {
                            HStack {
                                Image(nsImage: store.menuIcon(for: app))
                                Text(app.name)
                            }
                        }
                    }
                    Divider()
                    Button("选择其他应用...") {
                        if let picked = store.chooseOtherApplication() {
                            Task {
                                await store.setDefaultApp(picked, for: binding)
                            }
                        }
                    }
                }
            }

            if let app = binding.currentApp {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([app.url])
                } label: {
                    Label("在访达中显示「\(app.name)」", systemImage: "folder")
                }

                Button {
                    NSWorkspace.shared.openApplication(at: app.url, configuration: .init())
                } label: {
                    Label("启动「\(app.name)」", systemImage: "arrow.up.forward.app")
                }
            }

            Divider()

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(binding.utiIdentifier, forType: .string)
                store.showToast(.info, "已复制 UTI：\(binding.utiIdentifier)")
            } label: {
                Label("复制 UTI 标识符", systemImage: "doc.on.doc")
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(".\(binding.spec.ext)", forType: .string)
                store.showToast(.info, "已复制 .\(binding.spec.ext)")
            } label: {
                Label("复制扩展名", systemImage: "textformat")
            }

            if showRemoveButton {
                Divider()
                Button(role: .destructive) {
                    store.removeCustomExtension(binding.spec.ext)
                } label: {
                    Label("从自定义列表移除", systemImage: "trash")
                }
            }
        }
    }
}
