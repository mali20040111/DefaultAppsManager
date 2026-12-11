import DefaultAppsCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var preferences: AppPreferences

    var body: some View {
        Form {
            Section("启动与显示") {
                Picker("启动时打开页面", selection: $preferences.startupPage) {
                    ForEach(StartupPagePreference.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)

                Toggle("在文件列表中显示技术详情", isOn: $preferences.showTechnicalDetailsInList)
                Text("开启后在每行扩展名下方显示系统 UTI 与候选应用数量；关闭时列表更简洁，完整资料仍可在右侧检查器查看。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("文件检查") {
                Toggle("检查陌生后缀时自动加入管理列表", isOn: $preferences.autoAddUnknownInspectedExtension)
                Text("关闭时，拖入或选取未收录后缀的文件仍会完整展示诊断结果，你可以按需点击「加入管理」再保存。已添加的自定义后缀不受此项影响。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
