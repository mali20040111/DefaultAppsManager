import AppKit
import DefaultAppsCore
import SwiftUI

// MARK: - Adaptive Surface Helpers (macOS 26 Liquid Glass + macOS 14-15 Material fallback)

extension View {
    @ViewBuilder
    func adaptiveFloatingCapsule() -> some View {
        if #available(macOS 26.0, *) {
            self
                .glassEffect(.regular, in: .capsule)
        } else {
            self
                .background(.regularMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
                )
        }
    }

    @ViewBuilder
    func adaptiveFloatingRoundedRect(cornerRadius: CGFloat = 14) -> some View {
        if #available(macOS 26.0, *) {
            self
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
                )
        }
    }
}

// MARK: - Sidebar Icon Badge

struct SidebarIconBadge: View {
    let systemImage: String
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(color.gradient)
            )
    }
}

// MARK: - Extension Badge

struct ExtensionPillBadge: View {
    let ext: String
    let tint: Color
    var minWidth: CGFloat = 72

    var body: some View {
        Text(".\(ext)")
            .font(.system(.callout, design: .monospaced).weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .frame(minWidth: minWidth, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(Color.secondary.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.6)
            )
    }
}

// MARK: - Extension App Picker Menu

struct ExtensionAppPickerMenu: View {
    @EnvironmentObject private var store: LaunchServicesStore
    let binding: ExtensionBinding
    var width: CGFloat = 186

    var body: some View {
        Menu {
            if !binding.candidateApps.isEmpty {
                Section("支持 .\(binding.spec.ext) 的应用") {
                    ForEach(binding.candidateApps) { app in
                        Button {
                            Task {
                                await store.setDefaultApp(app, for: binding)
                            }
                        } label: {
                            HStack {
                                Image(nsImage: store.menuIcon(for: app))
                                Text(app.name)
                                if app.bundleID == binding.currentApp?.bundleID {
                                    Text("✓ 当前")
                                }
                            }
                        }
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
                Label("选择其他应用...", systemImage: "folder")
            }

            if let current = binding.currentApp {
                Divider()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([current.url])
                } label: {
                    Label("在访达中显示「\(current.name)」", systemImage: "magnifyingglass")
                }
            }
        } label: {
            if let app = binding.currentApp {
                Label {
                    Text(app.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } icon: {
                    Image(nsImage: store.menuIcon(for: app))
                }
            } else {
                Label("未设置", systemImage: "questionmark.app.dashed")
            }
        }
        .menuStyle(.borderedButton)
        .frame(width: width, alignment: .trailing)
        .disabled(binding.utType == nil || store.isMutating)
    }
}

// MARK: - URL Scheme App Picker Menu

struct URLSchemeAppPickerMenu: View {
    @EnvironmentObject private var store: LaunchServicesStore
    let binding: URLSchemeBinding
    var width: CGFloat = 186

    var body: some View {
        Menu {
            if !binding.candidateApps.isEmpty {
                Section("支持 \(binding.spec.scheme):// 的应用") {
                    ForEach(binding.candidateApps) { app in
                        Button {
                            Task {
                                await store.setDefaultApp(app, for: binding)
                            }
                        } label: {
                            HStack {
                                Image(nsImage: store.menuIcon(for: app))
                                Text(app.name)
                                if app.bundleID == binding.currentApp?.bundleID {
                                    Text("✓ 当前")
                                }
                            }
                        }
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
                Label("选择其他应用...", systemImage: "folder")
            }

            if let current = binding.currentApp {
                Divider()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([current.url])
                } label: {
                    Label("在访达中显示「\(current.name)」", systemImage: "magnifyingglass")
                }
            }
        } label: {
            if let app = binding.currentApp {
                Label {
                    Text(app.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } icon: {
                    Image(nsImage: store.menuIcon(for: app))
                }
            } else {
                Label("未设置", systemImage: "questionmark.app.dashed")
            }
        }
        .menuStyle(.borderedButton)
        .frame(width: width, alignment: .trailing)
        .disabled(store.isMutating)
    }
}

// MARK: - Surface Card

struct SurfaceCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.75)
            )
    }
}
