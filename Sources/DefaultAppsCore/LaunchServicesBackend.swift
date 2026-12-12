import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

public enum BackendMutationError: Error, LocalizedError, Equatable, Sendable {
    case userCancelled
    case unregisteredType(String)
    case systemError(String)

    public var errorDescription: String? {
        switch self {
        case .userCancelled:
            return "用户取消了系统确认弹窗"
        case .unregisteredType(let id):
            return "系统未注册类型：\(id)"
        case .systemError(let message):
            return message
        }
    }
}

/// Replaceable abstraction over macOS LaunchServices / NSWorkspace so reads, writes,
/// and read-back verification can be unit-tested deterministically without touching system state.
public protocol LaunchServicesBackend: Sendable {
    func association(for type: UTType, info: (URL) -> AppInfo) -> (AppInfo?, [AppInfo])
    func association(for spec: URLSchemeSpec, info: (URL) -> AppInfo) -> (AppInfo?, [AppInfo])
    func scanInstalledApps() -> [AppInfo]
    func resolveUTType(forExtension ext: String) -> UTType?
    func defaultApp(for utType: UTType) -> AppInfo?
    func candidateApps(for utType: UTType) -> [AppInfo]
    func defaultApp(forURLScheme scheme: String, sampleURL: String) -> AppInfo?
    func candidateApps(forURLScheme scheme: String, sampleURL: String) -> [AppInfo]
    func appInfo(forBundleID bundleID: String) -> AppInfo?

    func setDefaultApplication(_ app: AppInfo, for utType: UTType) async throws
    func setDefaultApplication(_ app: AppInfo, forURLScheme scheme: String) async throws

    func inspectFile(at url: URL) -> DroppedFileInspection
    func clearPerFileOverride(at url: URL) -> Bool
}

public extension LaunchServicesBackend {
    func association(for type: UTType, info: (URL) -> AppInfo) -> (AppInfo?, [AppInfo]) {
        (defaultApp(for: type), candidateApps(for: type))
    }

    func association(for spec: URLSchemeSpec, info: (URL) -> AppInfo) -> (AppInfo?, [AppInfo]) {
        (defaultApp(forURLScheme: spec.scheme, sampleURL: spec.sampleURL),
         candidateApps(forURLScheme: spec.scheme, sampleURL: spec.sampleURL))
    }
}

public final class SystemLaunchServicesBackend: LaunchServicesBackend {
    public init() {}

    public func scanInstalledApps() -> [AppInfo] {
        let roots = [
            "/Applications",
            "/Applications/Utilities",
            "/Applications/Setapp",
            "/System/Applications",
            "/System/Applications/Utilities",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        ]
        let fm = FileManager.default
        var found: [AppInfo] = []
        var cache: [String: AppInfo] = [:]

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where item.hasSuffix(".app") {
                let url = URL(fileURLWithPath: (root as NSString).appendingPathComponent(item))
                found.append(cachedAppInfo(for: url, cache: &cache))
            }
        }
        return Self.deduplicateApps(found, prioritizing: nil)
    }

    public func resolveUTType(forExtension ext: String) -> UTType? {
        UTType(filenameExtension: ext)
    }

    public func defaultApp(for utType: UTType) -> AppInfo? {
        NSWorkspace.shared.urlForApplication(toOpen: utType).map(AppInfo.from)
    }

    public func candidateApps(for utType: UTType) -> [AppInfo] {
        association(for: utType, info: AppInfo.from).1
    }

    public func association(for type: UTType, info: (URL) -> AppInfo) -> (AppInfo?, [AppInfo]) {
        let workspace = NSWorkspace.shared
        let current = workspace.urlForApplication(toOpen: type).map(info)
        let apps = workspace.urlsForApplications(toOpen: type).map(info)
        return (current, Self.deduplicateApps(apps, prioritizing: current))
    }

    public func defaultApp(forURLScheme scheme: String, sampleURL: String) -> AppInfo? {
        guard let url = URL(string: sampleURL) else { return nil }
        return NSWorkspace.shared.urlForApplication(toOpen: url).map(AppInfo.from)
    }

    public func candidateApps(forURLScheme scheme: String, sampleURL: String) -> [AppInfo] {
        urlAssociation(sampleURL, info: AppInfo.from).1
    }

    public func association(for spec: URLSchemeSpec, info: (URL) -> AppInfo) -> (AppInfo?, [AppInfo]) {
        urlAssociation(spec.sampleURL, info: info)
    }

    private func urlAssociation(_ sampleURL: String, info: (URL) -> AppInfo) -> (AppInfo?, [AppInfo]) {
        guard let url = URL(string: sampleURL) else { return (nil, []) }
        let workspace = NSWorkspace.shared
        let current = workspace.urlForApplication(toOpen: url).map(info)
        let apps = workspace.urlsForApplications(toOpen: url).map(info)
        return (current, Self.deduplicateApps(apps, prioritizing: current))
    }

    public func appInfo(forBundleID bundleID: String) -> AppInfo? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(AppInfo.from)
    }

    public func setDefaultApplication(_ app: AppInfo, for utType: UTType) async throws {
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: app.url, toOpen: utType)
        } catch {
            throw Self.classify(error)
        }
    }

    public func setDefaultApplication(_ app: AppInfo, forURLScheme scheme: String) async throws {
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: app.url, toOpenURLsWithScheme: scheme)
        } catch {
            throw Self.classify(error)
        }
    }

    public func inspectFile(at url: URL) -> DroppedFileInspection {
        let std = url.standardizedFileURL
        let ext = std.pathExtension.lowercased()
        let ws = NSWorkspace.shared
        let fileSpecific = ws.urlForApplication(toOpen: std).map(AppInfo.from)

        let values = try? std.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        let utType: UTType? = !ext.isEmpty ? UTType(filenameExtension: ext) : values?.contentType
        let fileSize = values?.fileSize.map(Int64.init)

        let globalDefault = utType.flatMap { ws.urlForApplication(toOpen: $0) }.map(AppInfo.from)
        let rawCandidates = utType.map { ws.urlsForApplications(toOpen: $0).map(AppInfo.from) } ?? []
        let candidates = Self.deduplicateApps(rawCandidates, prioritizing: globalDefault)

        let xattrSize = getxattr(std.path, "com.apple.LaunchServices.OpenWith", nil, 0, 0, 0)
        let hasXattr = xattrSize > 0

        return DroppedFileInspection(
            fileURL: std,
            ext: ext,
            fileSize: fileSize,
            utType: utType,
            utiIdentifier: utType?.identifier ?? "未知类型",
            fileSpecificApp: fileSpecific,
            globalDefaultApp: globalDefault,
            candidateApps: candidates,
            hasOpenWithXattr: hasXattr
        )
    }

    public func clearPerFileOverride(at url: URL) -> Bool {
        removexattr(url.standardizedFileURL.path, "com.apple.LaunchServices.OpenWith", 0) == 0
    }

    private func cachedAppInfo(for url: URL, cache: inout [String: AppInfo]) -> AppInfo {
        let key = url.standardizedFileURL.path
        if let existing = cache[key] { return existing }
        let info = AppInfo.from(url: url)
        cache[key] = info
        return info
    }

    public static func classify(_ error: Error) -> BackendMutationError {
        if let backendError = error as? BackendMutationError {
            return backendError
        }
        let nsError = error as NSError
        // macOS Cocoa userCancelled (3072) or Carbon userCanceledErr (-128)
        if (nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError)
            || (nsError.domain == NSOSStatusErrorDomain && nsError.code == -128)
            || nsError.localizedDescription.localizedCaseInsensitiveContains("cancel") {
            return .userCancelled
        }
        return .systemError(nsError.localizedDescription)
    }

    public static func deduplicateApps(_ apps: [AppInfo], prioritizing current: AppInfo?) -> [AppInfo] {
        var byBundleID: [String: AppInfo] = [:]
        for app in apps {
            if let existing = byBundleID[app.bundleID] {
                let newInApps = app.url.path.hasPrefix("/Applications/")
                let oldInApps = existing.url.path.hasPrefix("/Applications/")
                if newInApps && !oldInApps {
                    byBundleID[app.bundleID] = app
                }
            } else {
                byBundleID[app.bundleID] = app
            }
        }
        if let current {
            byBundleID[current.bundleID] = current
        }
        return byBundleID.values.sorted { lhs, rhs in
            if lhs.bundleID == current?.bundleID { return true }
            if rhs.bundleID == current?.bundleID { return false }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
