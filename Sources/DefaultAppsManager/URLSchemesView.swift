import AppKit
import DefaultAppsCore
import SwiftUI

struct URLSchemesView: View {
    @EnvironmentObject private var store: LaunchServicesStore
    let searchText: String
    @Binding var selectedScheme: String?
    let onAddScheme: () -> Void

    private var filteredSchemes: [URLSchemeBinding] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.urlSchemeBindings }
        let clean = q.lowercased().replacingOccurrences(of: "://", with: "")
        return store.urlSchemeBindings.filter { item in
            item.spec.scheme.localizedCaseInsensitiveContains(clean)
                || item.spec.description.localizedCaseInsensitiveContains(q)
                || (item.currentApp?.name.localizedCaseInsensitiveContains(q) ?? false)
                || (item.currentApp?.bundleID.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    private func schemes(in category: URLSchemeCategory) -> [URLSchemeBinding] {
        filteredSchemes.filter { $0.spec.category == category }
    }

    var body: some View {
        VStack(spacing: 0) {
            if filteredSchemes.isEmpty {
                ContentUnavailableView {
                    Label("没有匹配的链接协议", systemImage: "link.badge.plus")
                } description: {
                    Text("可以点击右上角「添加协议」收录自定义 URL Scheme（如 vscode、cursor、obsidian）。")
                } actions: {
                    Button("添加协议") {
                        onAddScheme()
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                ScrollViewReader { proxy in
                    List(selection: $selectedScheme) {
                        ForEach(URLSchemeCategory.allCases) { category in
                            let items = schemes(in: category)
                            if !items.isEmpty {
                                Section {
                                    ForEach(items) { item in
                                        urlSchemeRow(item)
                                            .id(item.spec.scheme)
                                            .tag(item.spec.scheme)
                                    }
                                } header: {
                                    Label(category.title, systemImage: category.systemImage)
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                    .onAppear {
                        if let target = selectedScheme {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
                    .onChange(of: selectedScheme) { _, newValue in
                        if let target = newValue {
                            withAnimation {
                                proxy.scrollTo(target, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func urlSchemeRow(_ item: URLSchemeBinding) -> some View {
        let isBusy = store.busyKey == "url:\(item.spec.scheme)"

        HStack(spacing: 12) {
            Text("\(item.spec.scheme)://")
                .font(.system(.callout, design: .monospaced).weight(.medium))
                .foregroundStyle(.primary)
                .frame(minWidth: 92, alignment: .leading)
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

            VStack(alignment: .leading, spacing: 2) {
                Text(item.spec.description)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(item.spec.sampleURL)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 10)

            if isBusy {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("等待确认...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 182, alignment: .trailing)
            } else {
                URLSchemeAppPickerMenu(binding: item, width: 182)
            }

            if item.spec.category == .custom {
                Button {
                    store.removeCustomURLScheme(item.spec.scheme)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("从自定义协议列表移除（不影响系统关联）")
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            if let app = item.currentApp {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([app.url])
                } label: {
                    Label("在访达中显示「\(app.name)」", systemImage: "folder")
                }
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("\(item.spec.scheme)://", forType: .string)
                store.showToast(.info, "已复制 \(item.spec.scheme)://")
            } label: {
                Label("复制协议名", systemImage: "doc.on.doc")
            }

            if item.spec.category == .custom {
                Divider()
                Button(role: .destructive) {
                    store.removeCustomURLScheme(item.spec.scheme)
                } label: {
                    Label("从列表移除", systemImage: "trash")
                }
            }
        }
    }
}
