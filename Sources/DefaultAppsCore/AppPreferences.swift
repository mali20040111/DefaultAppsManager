import Foundation
import SwiftUI

public enum StartupPagePreference: String, CaseIterable, Identifiable, Sendable {
    case overview
    case allTypes
    case lastVisited

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: return "概览"
        case .allTypes: return "全部文件类型"
        case .lastVisited: return "上次页面"
        }
    }
}

@MainActor
public final class AppPreferences: ObservableObject {
    public enum Keys {
        public static let startupPage = "DefaultAppsManager.pref.startupPage"
        public static let showTechnicalDetailsInList = "DefaultAppsManager.pref.showTechnicalDetailsInList"
        public static let autoAddUnknownInspectedExt = "DefaultAppsManager.pref.autoAddUnknownInspectedExt"
        public static let lastVisitedDestination = "DefaultAppsManager.pref.lastVisitedDestination"
    }

    private let defaults: UserDefaults

    @Published public var startupPage: StartupPagePreference {
        didSet {
            defaults.set(startupPage.rawValue, forKey: Keys.startupPage)
        }
    }

    @Published public var showTechnicalDetailsInList: Bool {
        didSet {
            defaults.set(showTechnicalDetailsInList, forKey: Keys.showTechnicalDetailsInList)
        }
    }

    @Published public var autoAddUnknownInspectedExtension: Bool {
        didSet {
            defaults.set(autoAddUnknownInspectedExtension, forKey: Keys.autoAddUnknownInspectedExt)
        }
    }

    @Published public var lastVisitedDestinationID: String {
        didSet {
            defaults.set(lastVisitedDestinationID, forKey: Keys.lastVisitedDestination)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let raw = defaults.string(forKey: Keys.startupPage),
           let parsed = StartupPagePreference(rawValue: raw) {
            self.startupPage = parsed
        } else {
            self.startupPage = .overview
        }

        if defaults.object(forKey: Keys.showTechnicalDetailsInList) != nil {
            self.showTechnicalDetailsInList = defaults.bool(forKey: Keys.showTechnicalDetailsInList)
        } else {
            self.showTechnicalDetailsInList = false
        }

        if defaults.object(forKey: Keys.autoAddUnknownInspectedExt) != nil {
            self.autoAddUnknownInspectedExtension = defaults.bool(forKey: Keys.autoAddUnknownInspectedExt)
        } else {
            self.autoAddUnknownInspectedExtension = false
        }

        self.lastVisitedDestinationID = defaults.string(forKey: Keys.lastVisitedDestination) ?? SidebarDestination.overview.id
    }

    public func resolveInitialDestination() -> SidebarDestination {
        switch startupPage {
        case .overview:
            return .overview
        case .allTypes:
            return .allTypes
        case .lastVisited:
            return SidebarDestination.from(persistedID: lastVisitedDestinationID) ?? .overview
        }
    }

    public func recordVisited(_ destination: SidebarDestination) {
        lastVisitedDestinationID = destination.id
    }
}

// MARK: - Accurate Group Association Summaries

public enum CategoryAssociationSummary: Equatable, Sendable {
    case uniform(app: AppInfo, total: Int)
    case mixed(topApp: AppInfo, topCount: Int, assignedTotal: Int, total: Int, distinctApps: Int)
    case none(total: Int)

    public static func evaluate(bindings: [ExtensionBinding]) -> CategoryAssociationSummary {
        let total = bindings.count
        guard total > 0 else { return .none(total: 0) }

        var counts: [String: Int] = [:]
        var appByID: [String: AppInfo] = [:]
        var assignedTotal = 0

        for binding in bindings {
            if let app = binding.currentApp {
                assignedTotal += 1
                counts[app.bundleID, default: 0] += 1
                appByID[app.bundleID] = appByID[app.bundleID] ?? app
            }
        }

        guard assignedTotal > 0,
              let top = counts.max(by: { lhs, rhs in
                  if lhs.value != rhs.value { return lhs.value < rhs.value }
                  let ln = appByID[lhs.key]?.name ?? ""
                  let rn = appByID[rhs.key]?.name ?? ""
                  return ln.localizedCaseInsensitiveCompare(rn) == .orderedDescending
              }),
              let topApp = appByID[top.key] else {
            return .none(total: total)
        }

        if counts.count == 1 && top.value == total {
            return .uniform(app: topApp, total: total)
        }

        return .mixed(
            topApp: topApp,
            topCount: top.value,
            assignedTotal: assignedTotal,
            total: total,
            distinctApps: counts.count
        )
    }

    public var primaryDisplayText: String {
        switch self {
        case .uniform(let app, let total):
            return "\(app.name) · 全部 \(total) 项"
        case .mixed(let topApp, let topCount, _, let total, let distinctApps):
            if distinctApps > 1 {
                return "多个应用 · \(topApp.name) 负责 \(topCount)/\(total) 项"
            } else {
                return "部分设置 · \(topApp.name) 负责 \(topCount)/\(total) 项"
            }
        case .none(let total):
            return "未设置 · 共 \(total) 项"
        }
    }

    public var uniformApp: AppInfo? {
        if case .uniform(let app, _) = self { return app }
        return nil
    }

    public var isMixed: Bool {
        if case .mixed = self { return true }
        return false
    }
}

public enum WebBrowserAssociationSummary: Equatable, Sendable {
    case uniform(app: AppInfo)
    case split(httpsApp: AppInfo?, httpApp: AppInfo?)
    case none

    public static func evaluate(https: URLSchemeBinding?, http: URLSchemeBinding?) -> WebBrowserAssociationSummary {
        let httpsApp = https?.currentApp
        let httpApp = http?.currentApp

        switch (httpsApp, httpApp) {
        case (nil, nil):
            return .none
        case (let s?, let h?) where s.bundleID == h.bundleID:
            return .uniform(app: s)
        default:
            return .split(httpsApp: httpsApp, httpApp: httpApp)
        }
    }

    public var displayText: String {
        switch self {
        case .uniform(let app):
            return "\(app.name) · HTTP / HTTPS"
        case .split:
            return "分别设置"
        case .none:
            return "未设置"
        }
    }

    public var uniformApp: AppInfo? {
        if case .uniform(let app) = self { return app }
        return nil
    }

    public var isSplit: Bool {
        if case .split = self { return true }
        return false
    }
}
