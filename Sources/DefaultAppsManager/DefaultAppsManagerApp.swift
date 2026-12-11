import AppKit
import DefaultAppsCore
import SwiftUI

extension Notification.Name {
    static let openAddExtensionSheet = Notification.Name("DefaultAppsManager.openAddExtensionSheet")
    static let openAddURLSchemeSheet = Notification.Name("DefaultAppsManager.openAddURLSchemeSheet")
    static let openInspectFilePanel = Notification.Name("DefaultAppsManager.openInspectFilePanel")
    static let refreshDefaultApps = Notification.Name("DefaultAppsManager.refreshDefaultApps")
    static let toggleInspector = Notification.Name("DefaultAppsManager.toggleInspector")
    static let exportBackupFile = Notification.Name("DefaultAppsManager.exportBackupFile")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
            }
        }
        sender.activate(ignoringOtherApps: true)
        return true
    }
}

@main
struct DefaultAppsManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = LaunchServicesStore()
    @StateObject private var preferences = AppPreferences()

    var body: some Scene {
        Window("默认应用管理", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(preferences)
                .frame(minWidth: 940, minHeight: 600)
        }
        .defaultSize(width: 1140, height: 740)
        .commands {
            CommandGroup(after: .newItem) {
                Button("添加自定义后缀...") {
                    NotificationCenter.default.post(name: .openAddExtensionSheet, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("检查文件...") {
                    NotificationCenter.default.post(name: .openInspectFilePanel, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button("导出配置备份...") {
                    NotificationCenter.default.post(name: .exportBackupFile, object: nil)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Divider()

                Button("刷新系统状态") {
                    NotificationCenter.default.post(name: .refreshDefaultApps, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)
            }

            CommandGroup(after: .sidebar) {
                Button("显示 / 隐藏详情检查器") {
                    NotificationCenter.default.post(name: .toggleInspector, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.option, .command])
            }
        }

        Settings {
            SettingsView()
                .environmentObject(preferences)
        }
    }
}
