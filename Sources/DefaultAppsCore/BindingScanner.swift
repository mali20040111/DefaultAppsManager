import Foundation
import UniformTypeIdentifiers

/// Confined to one synchronous scan. Read-back after a write never uses these caches.
final class BindingScanner {
    private let backend: any LaunchServicesBackend
    private var apps: [String: AppInfo] = [:]
    private var types: [String: ExtensionBinding] = [:]

    init(backend: any LaunchServicesBackend, initialApps: [AppInfo] = []) {
        self.backend = backend
        for app in initialApps {
            self.apps[app.url.standardizedFileURL.path] = app
        }
    }

    private func appInfo(_ url: URL) -> AppInfo {
        let path = url.standardizedFileURL.path
        if let existing = apps[path] { return existing }
        let result = AppInfo.from(url: url)
        apps[path] = result
        return result
    }

    func binding(_ spec: ExtensionSpec) -> ExtensionBinding {
        guard let utType = backend.resolveUTType(forExtension: spec.ext) else {
            return ExtensionBinding(
                spec: spec,
                utType: nil,
                utiIdentifier: "未注册 UTI",
                preferredMIMEType: nil,
                supertypes: [],
                isDynamicUTI: false,
                currentApp: nil,
                candidateApps: []
            )
        }
        if let prior = types[utType.identifier] {
            return ExtensionBinding(spec: spec, utType: utType, utiIdentifier: prior.utiIdentifier,
                                    preferredMIMEType: prior.preferredMIMEType, supertypes: prior.supertypes,
                                    isDynamicUTI: prior.isDynamicUTI, currentApp: prior.currentApp,
                                    candidateApps: prior.candidateApps)
        }
        let (current, candidates) = backend.association(for: utType, info: appInfo)
        let supertypes = utType.supertypes
            .map(\.identifier)
            .filter { $0 != utType.identifier }
            .sorted()

        let result = ExtensionBinding(
            spec: spec,
            utType: utType,
            utiIdentifier: utType.identifier,
            preferredMIMEType: utType.preferredMIMEType,
            supertypes: supertypes,
            isDynamicUTI: utType.isDynamic,
            currentApp: current,
            candidateApps: candidates
        )
        types[utType.identifier] = result
        return result
    }

    func schemeBinding(_ spec: URLSchemeSpec) -> URLSchemeBinding {
        let (current, candidates) = backend.association(for: spec, info: appInfo)
        return URLSchemeBinding(spec: spec, currentApp: current, candidateApps: candidates)
    }
}
