import DefaultAppsCore
import Foundation
import UniformTypeIdentifiers
import XCTest

/// Deterministic in-memory mock backend for testing LaunchServicesStore without touching real macOS defaults.
final class MockLaunchServicesBackend: LaunchServicesBackend, @unchecked Sendable {
    var installedAppsList: [AppInfo] = []
    var utTypeByExtension: [String: UTType] = [:]
    var defaultAppByUTI: [String: AppInfo] = [:]
    var candidatesByUTI: [String: [AppInfo]] = [:]
    var defaultAppByScheme: [String: AppInfo] = [:]
    var candidatesByScheme: [String: [AppInfo]] = [:]
    var appsByBundleID: [String: AppInfo] = [:]

    enum WriteBehavior {
        case succeed
        case cancel
        case fail(String)
        case succeedWithoutPersisting // Simulates silent write where read-back still shows previous app
    }

    var utiWriteBehavior: [String: WriteBehavior] = [:]
    var schemeWriteBehavior: [String: WriteBehavior] = [:]
    var utiWriteCount: [String: Int] = [:]
    var schemeWriteCount: [String: Int] = [:]

    func registerApp(_ app: AppInfo) {
        installedAppsList.append(app)
        appsByBundleID[app.bundleID] = app
    }

    func scanInstalledApps() -> [AppInfo] {
        installedAppsList
    }

    func resolveUTType(forExtension ext: String) -> UTType? {
        utTypeByExtension[ext.lowercased()]
    }

    func defaultApp(for utType: UTType) -> AppInfo? {
        defaultAppByUTI[utType.identifier]
    }

    func candidateApps(for utType: UTType) -> [AppInfo] {
        candidatesByUTI[utType.identifier] ?? []
    }

    func defaultApp(forURLScheme scheme: String, sampleURL: String) -> AppInfo? {
        defaultAppByScheme[scheme.lowercased()]
    }

    func candidateApps(forURLScheme scheme: String, sampleURL: String) -> [AppInfo] {
        candidatesByScheme[scheme.lowercased()] ?? []
    }

    func appInfo(forBundleID bundleID: String) -> AppInfo? {
        appsByBundleID[bundleID]
    }

    func setDefaultApplication(_ app: AppInfo, for utType: UTType) async throws {
        utiWriteCount[utType.identifier, default: 0] += 1
        switch utiWriteBehavior[utType.identifier] ?? .succeed {
        case .succeed:
            defaultAppByUTI[utType.identifier] = app
        case .cancel:
            throw BackendMutationError.userCancelled
        case .fail(let message):
            throw BackendMutationError.systemError(message)
        case .succeedWithoutPersisting:
            // Do not mutate defaultAppByUTI so read-back sees mismatch
            break
        }
    }

    func setDefaultApplication(_ app: AppInfo, forURLScheme scheme: String) async throws {
        let key = scheme.lowercased()
        schemeWriteCount[key, default: 0] += 1
        switch schemeWriteBehavior[key] ?? .succeed {
        case .succeed:
            defaultAppByScheme[key] = app
        case .cancel:
            throw BackendMutationError.userCancelled
        case .fail(let message):
            throw BackendMutationError.systemError(message)
        case .succeedWithoutPersisting:
            break
        }
    }

    func inspectFile(at url: URL) -> DroppedFileInspection {
        let ext = url.pathExtension.lowercased()
        let ut = utTypeByExtension[ext]
        let global = ut.flatMap { defaultAppByUTI[$0.identifier] }
        return DroppedFileInspection(
            fileURL: url,
            ext: ext,
            fileSize: 128,
            utType: ut,
            utiIdentifier: ut?.identifier ?? "未注册 UTI",
            fileSpecificApp: global,
            globalDefaultApp: global,
            candidateApps: ut.flatMap { candidatesByUTI[$0.identifier] } ?? [],
            hasOpenWithXattr: false
        )
    }

    func clearPerFileOverride(at url: URL) -> Bool {
        true
    }
}

@MainActor
final class DefaultAppsCoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    private let appPreview = AppInfo(url: URL(fileURLWithPath: "/System/Applications/Preview.app"), bundleID: "com.apple.Preview", name: "预览", version: "11.0")
    private let appPixelmator = AppInfo(url: URL(fileURLWithPath: "/Applications/Pixelmator.app"), bundleID: "com.pixelmatorteam.pixelmator", name: "Pixelmator", version: "3.5")
    private let appIINA = AppInfo(url: URL(fileURLWithPath: "/Applications/IINA.app"), bundleID: "com.colliderli.iina", name: "IINA", version: "1.3.5")
    private let appVLC = AppInfo(url: URL(fileURLWithPath: "/Applications/VLC.app"), bundleID: "org.videolan.vlc", name: "VLC", version: "3.0")
    private let appChrome = AppInfo(url: URL(fileURLWithPath: "/Applications/Google Chrome.app"), bundleID: "com.google.Chrome", name: "Google Chrome", version: "130.0")
    private let appSafari = AppInfo(url: URL(fileURLWithPath: "/Applications/Safari.app"), bundleID: "com.apple.Safari", name: "Safari", version: "18.0")

    override func setUp() {
        super.setUp()
        suiteName = "DefaultAppsCoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private func makeStore(
        backend: MockLaunchServicesBackend,
        exts: [ExtensionSpec],
        schemes: [URLSchemeSpec] = []
    ) -> LaunchServicesStore {
        let store = LaunchServicesStore(
            backend: backend,
            defaults: defaults,
            extensionCatalog: exts,
            urlSchemeCatalog: schemes,
            loadImmediately: false
        )
        store.reloadSync()
        return store
    }

    // MARK: - 1. Undo Cancel / Failure / Readback Mismatch Retains History Until Confirmed Restored

    func testUndoCancelFailureAndMismatchRetainHistoryUntilReadbackConfirms() async {
        let backend = MockLaunchServicesBackend()
        backend.registerApp(appPreview)
        backend.registerApp(appPixelmator)
        backend.utTypeByExtension["png"] = .png
        backend.defaultAppByUTI[UTType.png.identifier] = appPreview
        backend.candidatesByUTI[UTType.png.identifier] = [appPreview, appPixelmator]

        let store = makeStore(
            backend: backend,
            exts: [.init(ext: "png", description: "PNG 图片", category: .imageAndDesign)]
        )

        // Change .png from Preview -> Pixelmator
        let pngBinding = store.bindings[0]
        let changeResult = await store.setDefaultApp(appPixelmator, for: pngBinding)
        XCTAssertEqual(changeResult.status, .changed)
        XCTAssertEqual(store.changeHistory.count, 1)
        let historyItem = store.changeHistory[0]

        // 1) Undo cancelled by user -> history MUST remain
        backend.utiWriteBehavior[UTType.png.identifier] = .cancel
        let cancelResult = await store.undoChange(historyItem)
        XCTAssertEqual(cancelResult?.status, .cancelled)
        XCTAssertEqual(store.changeHistory.count, 1)

        // 2) Undo fails with system error -> history MUST remain
        backend.utiWriteBehavior[UTType.png.identifier] = .fail("LaunchServices busy")
        let failResult = await store.undoChange(historyItem)
        XCTAssertEqual(failResult?.status, .failed("LaunchServices busy"))
        XCTAssertEqual(store.changeHistory.count, 1)

        // 3) Undo write returns without error, but readback still shows Pixelmator -> .notApplied, history MUST remain
        backend.utiWriteBehavior[UTType.png.identifier] = .succeedWithoutPersisting
        let mismatchResult = await store.undoChange(historyItem)
        XCTAssertEqual(mismatchResult?.status, .notApplied)
        XCTAssertEqual(mismatchResult?.readbackApp?.bundleID, appPixelmator.bundleID)
        XCTAssertEqual(store.changeHistory.count, 1)

        // 4) Undo succeeds and readback confirms Preview -> history removed!
        backend.utiWriteBehavior[UTType.png.identifier] = .succeed
        let okResult = await store.undoChange(historyItem)
        XCTAssertEqual(okResult?.status, .changed)
        XCTAssertEqual(okResult?.readbackApp?.bundleID, appPreview.bundleID)
        XCTAssertEqual(store.changeHistory.count, 0)
        XCTAssertEqual(store.bindings[0].currentApp?.bundleID, appPreview.bundleID)
    }

    // MARK: - 2. Batch Partial Success + Unique UTI Single Write + Collateral Extension Detection

    func testBatchPartialSuccessDeduplicatesSharedUTIAndRespectsDefaultSupportSelection() async {
        let backend = MockLaunchServicesBackend()
        backend.registerApp(appPreview)
        backend.registerApp(appPixelmator)
        backend.registerApp(appIINA)

        backend.utTypeByExtension["jpg"] = .jpeg
        backend.utTypeByExtension["jpeg"] = .jpeg
        backend.utTypeByExtension["png"] = .png
        backend.utTypeByExtension["mp4"] = .mpeg4Movie
        backend.utTypeByExtension["txt"] = .plainText

        backend.defaultAppByUTI[UTType.jpeg.identifier] = appPreview
        backend.defaultAppByUTI[UTType.png.identifier] = appPixelmator // already matched!
        backend.defaultAppByUTI[UTType.mpeg4Movie.identifier] = appIINA
        backend.defaultAppByUTI[UTType.plainText.identifier] = appPreview

        backend.candidatesByUTI[UTType.jpeg.identifier] = [appPreview, appPixelmator]
        backend.candidatesByUTI[UTType.png.identifier] = [appPixelmator, appPreview]
        backend.candidatesByUTI[UTType.mpeg4Movie.identifier] = [appIINA, appPixelmator]
        backend.candidatesByUTI[UTType.plainText.identifier] = [appPreview] // Pixelmator NOT declared as candidate!

        let store = makeStore(
            backend: backend,
            exts: [
                .init(ext: "jpg", description: "JPEG", category: .imageAndDesign),
                .init(ext: "jpeg", description: "JPEG", category: .imageAndDesign),
                .init(ext: "png", description: "PNG", category: .imageAndDesign),
                .init(ext: "mp4", description: "MP4", category: .video),
                .init(ext: "txt", description: "TXT", category: .markdownAndText),
            ]
        )

        // First verify collateral detection when only .jpg is requested
        let onlyJpgAndTxt = store.bindings.filter { ["jpg", "txt"].contains($0.spec.ext) }
        let collateralPlan = store.buildBatchImpactPlan(targetApp: appPixelmator, for: onlyJpgAndTxt, title: "检查连带影响")
        let jpegGroup = collateralPlan.groups.first(where: { $0.utiIdentifier == UTType.jpeg.identifier })
        XCTAssertEqual(jpegGroup?.requestedExtensions, ["jpg"])
        XCTAssertEqual(jpegGroup?.collateralExtensions, ["jpeg"])
        XCTAssertEqual(jpegGroup?.isSelected, true)
        let txtGroup = collateralPlan.groups.first(where: { $0.utiIdentifier == UTType.plainText.identifier })
        XCTAssertEqual(txtGroup?.isSupportedByTarget, false)
        XCTAssertEqual(txtGroup?.isSelected, false, "Unsupported extensions must be unchecked by default")

        // Now build batch plan for .jpg + .jpeg (same UTI -> 1 write), .png (already matched), .mp4 (will fail)
        let batchTargets = store.bindings.filter { ["jpg", "jpeg", "png", "mp4"].contains($0.spec.ext) }
        var plan = store.buildBatchImpactPlan(targetApp: appPixelmator, for: batchTargets, title: "批量测试")

        // Verify .png is marked already matched; force selecting .png too? No, verify plan separates alreadyMatched and test direct execution with 1 success, 1 fail, 1 alreadyMatched
        // Simulate .png becoming alreadyMatched at execution time by having it selected in plan while backend already has it as Pixelmator
        for idx in plan.groups.indices {
            if plan.groups[idx].utiIdentifier == UTType.png.identifier {
                // Force an actionable-like plan group to verify execution still classifies .alreadyMatched cleanly
                plan.groups[idx] = BatchImpactGroup(
                    id: plan.groups[idx].id,
                    utType: plan.groups[idx].utType,
                    utiIdentifier: plan.groups[idx].utiIdentifier,
                    requestedExtensions: ["png"],
                    collateralExtensions: [],
                    currentApp: appPreview, // stale view
                    targetApp: appPixelmator,
                    isSupportedByTarget: true,
                    isAlreadyMatched: false,
                    isSelected: true
                )
            }
        }
        backend.utiWriteBehavior[UTType.mpeg4Movie.identifier] = .fail("permission denied")

        let report = await store.executeBatchPlan(plan)

        // Each unique UTI written at most ONCE (jpg + jpeg share public.jpeg -> strictly 1 write!)
        XCTAssertEqual(backend.utiWriteCount[UTType.jpeg.identifier], 1)
        XCTAssertEqual(backend.utiWriteCount[UTType.mpeg4Movie.identifier], 1)
        XCTAssertEqual(backend.utiWriteCount[UTType.png.identifier] ?? 0, 0) // pre-check caught alreadyMatched

        XCTAssertEqual(report.results.count, 3)
        XCTAssertEqual(report.changedGroupCount, 1)
        XCTAssertEqual(report.changedSuffixCount, 2) // both .jpg and .jpeg!
        XCTAssertEqual(report.alreadyMatchedGroupCount, 1)
        XCTAssertEqual(report.failedGroupCount, 1)
        XCTAssertEqual(report.toastStyle, .warning)
    }

    // MARK: - 3. Backup Shared-UTI Conflict Detection, Skip Before Resolution, Single Write After Resolution

    func testBackupSharedUTIConflictSkipsUntilResolvedThenWritesOnceWithAllSuffixOutcomes() async throws {
        let backend = MockLaunchServicesBackend()
        backend.registerApp(appPreview)
        backend.registerApp(appPixelmator)
        backend.utTypeByExtension["jpg"] = .jpeg
        backend.utTypeByExtension["jpeg"] = .jpeg
        backend.defaultAppByUTI[UTType.jpeg.identifier] = appPreview

        let store = makeStore(
            backend: backend,
            exts: [
                .init(ext: "jpg", description: "JPEG", category: .imageAndDesign),
                .init(ext: "jpeg", description: "JPEG", category: .imageAndDesign),
            ]
        )

        let backup = DefaultAppsBackup(
            exportedAt: "2026-12-11T00:00:00Z",
            extensions: [
                "jpg": appPreview.bundleID,
                "jpeg": appPixelmator.bundleID,
            ],
            urlSchemes: [:]
        )
        let data = try JSONEncoder().encode(backup)
        var plan = try store.buildImportPlan(from: data, sourceURL: URL(fileURLWithPath: "/tmp/conflict.json"))

        XCTAssertFalse(plan.isCompletelyMatched)
        XCTAssertEqual(plan.conflictGroups.count, 1)
        XCTAssertEqual(plan.conflictGroups[0].utiIdentifier, UTType.jpeg.identifier)
        XCTAssertEqual(plan.conflictGroups[0].resolution, .unresolved)
        XCTAssertEqual(plan.items.filter { $0.status == .sharedUTIConflict }.count, 2)

        // Applying while unresolved MUST NOT write public.jpeg
        let unresolvedReport = await store.applyImportPlan(plan)
        XCTAssertEqual(backend.utiWriteCount[UTType.jpeg.identifier] ?? 0, 0)
        XCTAssertEqual(unresolvedReport.attemptedOperations, 0)
        XCTAssertTrue(unresolvedReport.updatedPlan.items.allSatisfy {
            if case .skipped = $0.outcome { return true }
            return false
        })

        // Now user resolves conflict by choosing Pixelmator
        plan.conflictGroups[0].resolution = .chooseBundleID(appPixelmator.bundleID)
        let resolvedReport = await store.applyImportPlan(plan)

        XCTAssertEqual(backend.utiWriteCount[UTType.jpeg.identifier], 1, "Resolved conflict UTI must be written exactly once")
        XCTAssertEqual(resolvedReport.attemptedOperations, 1)
        XCTAssertEqual(resolvedReport.changedOperations, 1)
        XCTAssertEqual(resolvedReport.toastStyle, .success)

        // Both .jpg and .jpeg must carry verifiable .changed(appPixelmator) outcomes
        for item in resolvedReport.updatedPlan.items {
            XCTAssertEqual(item.outcome, .changed(appPixelmator))
        }
    }

    // MARK: - 4. Backup With Only Unavailable Items + Legacy Format Compatibility + Failure/Partial Status

    func testBackupOnlyUnavailableItemsDoesNotSayCompletelyMatchedAndLegacyFormatDecodes() async throws {
        let backend = MockLaunchServicesBackend()
        backend.registerApp(appPreview)
        backend.utTypeByExtension["png"] = .png
        backend.defaultAppByUTI[UTType.png.identifier] = appPreview

        let store = makeStore(
            backend: backend,
            exts: [.init(ext: "png", description: "PNG", category: .imageAndDesign)]
        )

        // Legacy JSON format omitting urlSchemes and exportedAt
        let legacyJSON = """
        {
          "extensions": {
            "png": "com.nonexistent.editor",
            "totallyunknownext": "com.apple.Preview"
          }
        }
        """.data(using: .utf8)!

        let plan = try store.buildImportPlan(from: legacyJSON, sourceURL: URL(fileURLWithPath: "/tmp/legacy.json"))
        XCTAssertFalse(plan.isCompletelyMatched, "Unavailable-only backup must NEVER report completely matched")
        XCTAssertTrue(plan.hasOnlyUnavailableItems)
        XCTAssertEqual(plan.appNotInstalledCount, 1)
        XCTAssertEqual(plan.unregisteredTypeCount, 1)
        XCTAssertEqual(plan.selectedActionableCount, 0)

        // Also verify all-failed restore yields .error and partial yields .warning
        backend.registerApp(appPixelmator)
        backend.registerApp(appChrome)
        backend.utTypeByExtension["pdf"] = .pdf
        backend.defaultAppByUTI[UTType.pdf.identifier] = appPreview
        backend.defaultAppByScheme["https"] = appSafari

        let failAllBackup = DefaultAppsBackup(
            exportedAt: "2026-12-11T00:00:00Z",
            extensions: ["pdf": appPixelmator.bundleID],
            urlSchemes: ["https": appChrome.bundleID]
        )
        let failPlan = store.buildImportPlan(from: failAllBackup, sourceURL: URL(fileURLWithPath: "/tmp/fail.json"))
        backend.utiWriteBehavior[UTType.pdf.identifier] = .fail("disk error")
        backend.schemeWriteBehavior["https"] = .fail("scheme error")

        let failReport = await store.applyImportPlan(failPlan)
        XCTAssertEqual(failReport.toastStyle, .error)
        XCTAssertEqual(failReport.failedOperations, 2)

        // Partial success -> .warning
        backend.utiWriteBehavior[UTType.pdf.identifier] = .succeed
        let partialReport = await store.applyImportPlan(failPlan)
        XCTAssertEqual(partialReport.toastStyle, .warning)
        XCTAssertEqual(partialReport.changedOperations, 1)
        XCTAssertEqual(partialReport.failedOperations, 1)
    }

    // MARK: - 5. Mixed Association Summaries & Preferences Persistence

    func testMixedAssociationSummariesAndPreferences() {
        let videoExts = (0..<10).map { idx -> ExtensionBinding in
            ExtensionBinding(
                spec: ExtensionSpec(ext: "v\(idx)", description: "Video", category: .video),
                utType: .mpeg4Movie,
                utiIdentifier: "public.mpeg-4.\(idx)",
                preferredMIMEType: nil,
                supertypes: [],
                isDynamicUTI: false,
                currentApp: idx < 6 ? appIINA : appVLC,
                candidateApps: [appIINA, appVLC]
            )
        }
        let mixedSummary = CategoryAssociationSummary.evaluate(bindings: videoExts)
        XCTAssertEqual(mixedSummary.primaryDisplayText, "多个应用 · IINA 负责 6/10 项")
        XCTAssertNil(mixedSummary.uniformApp)

        let https = URLSchemeBinding(spec: .init(scheme: "https", description: "HTTPS", sampleURL: "https://example.com", category: .webAndMail), currentApp: appChrome, candidateApps: [appChrome, appSafari])
        let http = URLSchemeBinding(spec: .init(scheme: "http", description: "HTTP", sampleURL: "http://example.com", category: .webAndMail), currentApp: appSafari, candidateApps: [appSafari, appChrome])
        let splitBrowser = WebBrowserAssociationSummary.evaluate(https: https, http: http)
        XCTAssertEqual(splitBrowser.displayText, "分别设置")
        XCTAssertTrue(splitBrowser.isSplit)

        // Preferences defaults & persistence
        let prefs1 = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs1.startupPage, .overview)
        XCTAssertFalse(prefs1.showTechnicalDetailsInList)
        XCTAssertFalse(prefs1.autoAddUnknownInspectedExtension)

        prefs1.startupPage = .lastVisited
        prefs1.showTechnicalDetailsInList = true
        prefs1.autoAddUnknownInspectedExtension = true
        prefs1.recordVisited(.urlSchemes)

        let prefs2 = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs2.startupPage, .lastVisited)
        XCTAssertTrue(prefs2.showTechnicalDetailsInList)
        XCTAssertTrue(prefs2.autoAddUnknownInspectedExtension)
        XCTAssertEqual(prefs2.resolveInitialDestination(), .urlSchemes)
    }
}
