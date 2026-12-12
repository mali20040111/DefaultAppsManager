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
    var coupleHTTPWithHTTPS = false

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

    private let countsLock = NSLock()
    private var candidateQueries: [String: Int] = [:]

    func queryCount(for type: UTType) -> Int {
        countsLock.withLock { candidateQueries[type.identifier, default: 0] }
    }

    func candidateApps(for utType: UTType) -> [AppInfo] {
        countsLock.withLock { candidateQueries[utType.identifier, default: 0] += 1 }
        return candidatesByUTI[utType.identifier] ?? []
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
            if coupleHTTPWithHTTPS && key == "https" {
                defaultAppByScheme["http"] = app
            }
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
    private lazy var defaults: UserDefaults = {
        let suite = "DefaultAppsCoreTests.\(UUID().uuidString)"
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        return UserDefaults(suiteName: suite)!
    }()

    private let appPreview = AppInfo(url: URL(fileURLWithPath: "/System/Applications/Preview.app"), bundleID: "com.apple.Preview", name: "预览", version: "11.0")
    private let appPixelmator = AppInfo(url: URL(fileURLWithPath: "/Applications/Pixelmator.app"), bundleID: "com.pixelmatorteam.pixelmator", name: "Pixelmator", version: "3.5")
    private let appIINA = AppInfo(url: URL(fileURLWithPath: "/Applications/IINA.app"), bundleID: "com.colliderli.iina", name: "IINA", version: "1.3.5")
    private let appVLC = AppInfo(url: URL(fileURLWithPath: "/Applications/VLC.app"), bundleID: "org.videolan.vlc", name: "VLC", version: "3.0")
    private let appChrome = AppInfo(url: URL(fileURLWithPath: "/Applications/Google Chrome.app"), bundleID: "com.google.Chrome", name: "Google Chrome", version: "130.0")
    private let appSafari = AppInfo(url: URL(fileURLWithPath: "/Applications/Safari.app"), bundleID: "com.apple.Safari", name: "Safari", version: "18.0")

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

// MARK: - Association and restore regressions

extension DefaultAppsCoreTests {
    private func fixture() -> (MockLaunchServicesBackend, LaunchServicesStore) {
        let backend = MockLaunchServicesBackend()
        [appPixelmator, appPreview, appChrome, appSafari].forEach(backend.registerApp)
        backend.utTypeByExtension = ["jpg": .jpeg, "jpeg": .jpeg, "png": .png, "auxpic": .png]
        backend.defaultAppByUTI = [UTType.jpeg.identifier: appPreview, UTType.png.identifier: appPreview]
        backend.defaultAppByScheme = ["https": appSafari, "http": appSafari]
        let specs = ["jpg", "jpeg", "png"].map { ExtensionSpec(ext: $0, description: $0, category: .imageAndDesign) }
        return (backend, makeStore(backend: backend, exts: specs, schemes: Array(BuiltinCatalog.urlSchemes.prefix(2))))
    }

    private func preview(
        _ store: LaunchServicesStore, _ extensions: [String: String], schemes: [String: String] = [:]
    ) -> BackupImportPlan {
        store.buildImportPlan(
            from: DefaultAppsBackup(exportedAt: "", extensions: extensions, urlSchemes: schemes),
            sourceURL: URL(fileURLWithPath: "/tmp/mock.json")
        )
    }

    func testSharedTypeSelectionIsAtomicAndShowsCollateral() async {
        let (backend, store) = fixture()
        var plan = preview(store, ["jpg": appPixelmator.bundleID, "jpeg": appPixelmator.bundleID])
        XCTAssertEqual(plan.selectedActionableCount, 1)
        plan.selectItem(at: 0, selected: false)
        XCTAssertTrue(plan.items.allSatisfy { !$0.isSelected })
        plan.items[1].isSelected = true
        let report = await store.applyImportPlan(plan)
        XCTAssertEqual(report.skippedCount, 2)
        XCTAssertTrue(backend.utiWriteCount.isEmpty)
        let onlyJpg = preview(store, ["jpg": appPixelmator.bundleID])
        XCTAssertEqual(onlyJpg.affectedExtensionsByUTI[UTType.jpeg.identifier], ["jpeg", "jpg"])
        let applied = await store.applyImportPlan(onlyJpg)
        XCTAssertEqual(applied.changedOperations, 1)
        XCTAssertEqual(store.bindings[1].currentApp, appPixelmator)
        XCTAssertEqual(backend.utiWriteCount[UTType.jpeg.identifier], 1)
    }

    func testDeselectAllAlsoSkipsResolvedConflicts() async {
        let (backend, store) = fixture()
        var plan = preview(store, ["jpg": appPixelmator.bundleID, "jpeg": appPreview.bundleID, "png": appPixelmator.bundleID])
        plan.conflictGroups[0].resolution = .chooseBundleID(appPixelmator.bundleID)
        XCTAssertEqual(plan.selectedActionableCount, 2)
        plan.deselectAll()
        XCTAssertEqual(plan.selectedActionableCount, 0)
        let report = await store.applyImportPlan(plan)
        XCTAssertEqual(report.skippedCount, 3)
        XCTAssertTrue(backend.utiWriteCount.isEmpty)
    }

    func testUndoNeverRedirectsToAnotherType() async {
        let (backend, store) = fixture()
        await store.setDefaultApp(appPixelmator, for: store.bindings[0])
        backend.utTypeByExtension["jpg"] = .png
        backend.defaultAppByUTI[UTType.png.identifier] = appChrome
        store.reloadSync()
        await store.undoChange(store.changeHistory[0])
        XCTAssertEqual(backend.utiWriteCount[UTType.png.identifier, default: 0], 0)
        XCTAssertEqual(backend.defaultApp(for: .png), appChrome)
        XCTAssertEqual(store.changeHistory.count, 1)
    }

    func testStaleUndoPreservesLaterChangesAndRecognizesExternalRestore() async {
        let (backend, store) = fixture()
        await store.setDefaultApp(appPixelmator, for: store.bindings[0])
        let item = store.changeHistory[0]
        backend.defaultAppByUTI[UTType.jpeg.identifier] = appChrome
        await store.undoChange(item)
        XCTAssertEqual(backend.defaultApp(for: .jpeg), appChrome)
        XCTAssertEqual(store.changeHistory.count, 1)
        backend.defaultAppByUTI[UTType.jpeg.identifier] = appPreview
        let restored = await store.undoChange(item)
        XCTAssertEqual(restored?.status, .alreadyMatched)
        XCTAssertTrue(store.changeHistory.isEmpty)
        XCTAssertEqual(backend.utiWriteCount[UTType.jpeg.identifier], 1)
    }

    func testImportRejectsMissingOrRemappedTypeAndChangedSibling() async {
        for (ext, type) in [("jpg", UTType.png), ("jpg", nil), ("jpeg", UTType.png)] {
            let (backend, store) = fixture()
            let plan = preview(store, ["jpg": appPixelmator.bundleID])
            backend.utTypeByExtension[ext] = type
            let report = await store.applyImportPlan(plan)
            XCTAssertEqual(report.failedOperations, 1)
            XCTAssertEqual(report.toastStyle, .error)
            XCTAssertFalse(report.updatedPlan.items.contains { $0.outcome == .pending })
            XCTAssertTrue(backend.utiWriteCount.isEmpty)
            XCTAssertTrue(store.changeHistory.isEmpty)
        }
    }

    func testReloadDuringAddAndRemovePreservesLatestEdits() async throws {
        let (_, store) = fixture()
        for add in [true, false] {
            store.reloadAllAsync()
            XCTAssertNil(store.makeBackup())
            if add {
                store.addCustomExtension("auxpic")
                store.addCustomURLScheme("review")
            } else {
                store.removeCustomExtension("auxpic")
                store.removeCustomURLScheme("review")
            }
            for _ in 0..<200 where store.isLoading { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertFalse(store.isLoading)
            XCTAssertEqual(store.isExtensionManaged("auxpic"), add)
            XCTAssertEqual(store.urlSchemeBindings.contains { $0.id == "review" }, add)
            XCTAssertNotNil(store.makeBackup())
        }
    }

    func testImportKeyNormalizationAndConflictingSchemeTargets() async {
        let (backend, store) = fixture()
        let invalid = preview(store, [:], schemes: [
            "HTTPS": appChrome.bundleID, "https": appPixelmator.bundleID, "foo://host": appSafari.bundleID
        ])
        XCTAssertEqual(invalid.invalidEntryCount, 2)
        XCTAssertTrue(invalid.hasOnlyUnavailableItems)
        let report = await store.applyImportPlan(invalid)
        XCTAssertTrue(backend.schemeWriteCount.isEmpty)
        XCTAssertEqual(report.unavailableCount, 2)
        let plan = preview(store, [".JPG": appPixelmator.bundleID, "jpg": appPixelmator.bundleID],
                           schemes: ["HTTPS://": appChrome.bundleID, "https": appChrome.bundleID])
        XCTAssertEqual(plan.items.count, 2)
        await store.applyImportPlan(plan)
        XCTAssertEqual(backend.schemeWriteCount, ["https": 1])
        XCTAssertEqual(backend.utiWriteCount, [UTType.jpeg.identifier: 1])
    }

    func testUnconfirmedImportDoesNotPersistOrCreateHistory() async {
        let (backend, store) = fixture()
        for behavior in [MockLaunchServicesBackend.WriteBehavior.cancel, .fail("error"), .succeedWithoutPersisting] {
            backend.utiWriteBehavior[UTType.png.identifier] = behavior
            backend.schemeWriteBehavior["review"] = behavior
            let plan = preview(store, ["auxpic": appPixelmator.bundleID], schemes: ["review": appChrome.bundleID])
            let report = await store.applyImportPlan(plan)
            XCTAssertEqual(report.unsuccessfulOperations, 2)
            XCTAssertTrue(store.customExtensions.isEmpty && store.customURLSchemes.isEmpty)
            XCTAssertTrue(store.changeHistory.isEmpty)
            XCTAssertNil(defaults.object(forKey: "DefaultAppsManager.customExtensions"))
            XCTAssertNil(defaults.object(forKey: "DefaultAppsManager.customURLSchemes"))
        }
    }

    func testSuccessfulImportTracksNewKeysAndCanUndoFileAndScheme() async {
        let (backend, store) = fixture()
        backend.defaultAppByScheme["review"] = appSafari
        store.inspectDroppedFile(url: URL(fileURLWithPath: "/tmp/test.png"))
        let plan = preview(store, ["auxpic": appPixelmator.bundleID], schemes: ["review": appChrome.bundleID])
        let report = await store.applyImportPlan(plan)
        XCTAssertEqual(report.changedOperations, 2)
        XCTAssertEqual(store.changeHistory.count, 2)
        XCTAssertEqual(store.customExtensions, ["auxpic"])
        XCTAssertEqual(store.customURLSchemes, ["review"])
        XCTAssertEqual(store.droppedInspection?.globalDefaultApp, appPixelmator)
        XCTAssertEqual(store.makeBackup()?.urlSchemes["review"], appChrome.bundleID)
        for item in store.changeHistory { await store.undoChange(item) }
        XCTAssertTrue(store.changeHistory.isEmpty)
        XCTAssertEqual(store.droppedInspection?.globalDefaultApp, appPreview)
        XCTAssertEqual(backend.defaultAppByScheme["review"], appSafari)
    }

    func testBatchAndUndoRefreshDropAndScanEachUTIOnce() async {
        let (backend, store) = fixture()
        XCTAssertEqual(backend.queryCount(for: .jpeg), 1)
        store.inspectDroppedFile(url: URL(fileURLWithPath: "/tmp/test.jpg"))
        await store.setDefaultAppBatch(appPixelmator, for: store.bindings, title: "test")
        XCTAssertEqual(backend.queryCount(for: .jpeg), 2)
        XCTAssertEqual(backend.queryCount(for: .png), 2)
        XCTAssertEqual(store.droppedInspection?.globalDefaultApp, appPixelmator)
        XCTAssertEqual(store.cachedAppSummaries.first?.ownedCount, 3)
        for item in store.changeHistory { await store.undoChange(item) }
        XCTAssertEqual(store.droppedInspection?.globalDefaultApp, appPreview)
        XCTAssertEqual(store.bindings[0].currentApp, appPreview)
        XCTAssertEqual(store.cachedAppSummaries.first?.app, appPreview)
    }

    func testBrowserChangeStopsOnCancellationAndReportsPartialFailure() async {
        let (backend, store) = fixture()
        backend.schemeWriteBehavior["https"] = .cancel
        await store.setWebBrowser(appChrome)
        XCTAssertNil(backend.schemeWriteCount["http"])
        XCTAssertTrue(store.toast?.text.contains("未执行") == true)
        backend.schemeWriteBehavior["https"] = .succeed
        backend.schemeWriteBehavior["http"] = .fail("denied")
        let results = await store.setWebBrowser(appChrome)
        XCTAssertEqual(results.map(\.status), [.changed, .failed("denied")])
        XCTAssertEqual(store.toast?.style, .warning)
        XCTAssertTrue(store.toast?.text.contains("HTTPS 已更改") == true)
        XCTAssertTrue(store.toast?.text.contains("HTTP 失败") == true)
        XCTAssertEqual(store.changeHistory.count, 1)
        backend.defaultAppByScheme["https"] = appPixelmator
        await store.undoChange(store.changeHistory[0])
        XCTAssertEqual(backend.defaultAppByScheme["https"], appPixelmator)
        XCTAssertEqual(store.changeHistory.count, 1)
    }

    func testEmptyBackupAndUnsupportedApplicationAreRejected() {
        let store = makeStore(backend: MockLaunchServicesBackend(), exts: [])
        XCTAssertNil(store.makeBackup())
        XCTAssertNil(store.inspectDroppedFile(url: appPixelmator.url))
        XCTAssertEqual(store.toast?.style, .warning)
        XCTAssertNil(AssociationKey.scheme("http:s"))
        XCTAssertNil(AssociationKey.fileExtension("bad\next"))
    }
}

extension DefaultAppsCoreTests {
    func testImportRejectsNewCollateralExtensionsAndChangedDefaults() async {
        let (backend, store) = fixture()
        let plan = preview(store, ["png": appPixelmator.bundleID], schemes: ["https": appChrome.bundleID])
        backend.utTypeByExtension["jpg"] = .png
        backend.defaultAppByScheme["https"] = appPixelmator
        let report = await store.applyImportPlan(plan)
        XCTAssertEqual(report.failedOperations, 2)
        XCTAssertTrue(backend.utiWriteCount.isEmpty)
        XCTAssertTrue(backend.schemeWriteCount.isEmpty)
        XCTAssertEqual(backend.defaultAppByScheme["https"], appPixelmator)
    }

    func testConflictingRestoreValidatesEveryMemberAndHasOneUndo() async {
        let (backend, store) = fixture()
        let backup = ["jpg": appPixelmator.bundleID, "jpeg": appPreview.bundleID]
        var plan = preview(store, backup)
        plan.conflictGroups[0].resolution = .chooseBundleID(appPixelmator.bundleID)
        backend.utTypeByExtension["jpg"] = .png
        let failed = await store.applyImportPlan(plan)
        XCTAssertEqual(failed.failedOperations, 1)
        XCTAssertTrue(backend.utiWriteCount.isEmpty)
        backend.utTypeByExtension["jpg"] = .jpeg
        store.reloadSync()
        plan = preview(store, backup)
        plan.conflictGroups[0].resolution = .chooseBundleID(appPixelmator.bundleID)
        await store.applyImportPlan(plan)
        XCTAssertEqual(store.changeHistory.count, 1)
        await store.undoChange(store.changeHistory[0])
        XCTAssertEqual(backend.defaultApp(for: .jpeg), appPreview)
        XCTAssertTrue(store.changeHistory.isEmpty)
    }

    func testBatchRejectsNewAliasInSelectedGroup() async {
        let (backend, store) = fixture()
        backend.utTypeByExtension["jpg"] = .png
        let report = await store.setDefaultAppBatch(appPixelmator, for: store.bindings, title: "test")
        XCTAssertEqual(report.failedGroupCount, 2)
        XCTAssertTrue(backend.utiWriteCount.isEmpty)
    }

    func testBatchRejectsDriftAndRetainsSuccessfulResults() async {
        let (backend, store) = fixture()
        let plan = store.buildBatchImpactPlan(targetApp: appPixelmator, for: store.bindings, title: "test")
        var selected = plan
        for i in selected.groups.indices { selected.groups[i].isSelected = true }
        backend.utTypeByExtension["jpg"] = .pdf
        let report = await store.executeBatchPlan(selected)
        XCTAssertEqual(report.failedGroupCount, 1)
        XCTAssertEqual(report.changedGroupCount, 1)
        XCTAssertEqual(backend.utiWriteCount, [UTType.png.identifier: 1])
    }

    func testAliasDriftRefreshesNewlyJoinedExtensionSoRetrySucceeds() async {
        let (backend, store) = fixture()
        // Initially jpg -> public.jpeg and png -> public.png.
        // Simulate jpg newly joining public.png without a full reload.
        backend.utTypeByExtension["jpg"] = .png
        let stalePng = store.bindings.first { $0.id == "png" }!

        let first = await store.setDefaultApp(appPixelmator, for: stalePng)
        if case .failed = first.status {
            // expected drift failure
        } else {
            XCTFail("Expected drift failure, got \(first.status)")
        }
        XCTAssertTrue(backend.utiWriteCount.isEmpty)

        // Refresh must have updated jpg too so bindings are no longer stale.
        let updatedJpg = store.bindings.first { $0.id == "jpg" }!
        let updatedPng = store.bindings.first { $0.id == "png" }!
        XCTAssertEqual(updatedJpg.utiIdentifier, UTType.png.identifier)
        XCTAssertTrue(store.sharedExtensions(for: updatedPng).contains("jpg"))

        // Immediate retry without manual reloadSync must now succeed cleanly.
        let retry = await store.setDefaultApp(appPixelmator, for: updatedPng)
        XCTAssertEqual(retry.status, .changed)
        XCTAssertEqual(backend.utiWriteCount[UTType.png.identifier], 1)
        XCTAssertEqual(store.bindings.first { $0.id == "jpg" }?.currentApp, appPixelmator)
        XCTAssertEqual(store.bindings.first { $0.id == "png" }?.currentApp, appPixelmator)
    }

    func testWebSchemeSingleChangeAndUndoRefreshPairedHTTPAndHTTPS() async {
        let (backend, store) = fixture()
        backend.coupleHTTPWithHTTPS = true
        let httpsBinding = store.urlSchemeBindings.first { $0.id == "https" }!

        let change = await store.setDefaultApp(appChrome, for: httpsBinding)
        XCTAssertEqual(change.status, .changed)
        XCTAssertEqual(store.urlSchemeBindings.first { $0.id == "https" }?.currentApp, appChrome)
        XCTAssertEqual(store.urlSchemeBindings.first { $0.id == "http" }?.currentApp, appChrome)

        let undo = await store.undoChange(store.changeHistory[0])
        XCTAssertEqual(undo?.status, .changed)
        XCTAssertEqual(store.urlSchemeBindings.first { $0.id == "https" }?.currentApp, appSafari)
        XCTAssertEqual(store.urlSchemeBindings.first { $0.id == "http" }?.currentApp, appSafari)
    }

    func testExtensionlessDroppedFileUndoUsesUTIIdentifierLabel() async {
        let (backend, store) = fixture()
        backend.utTypeByExtension[""] = .plainText
        backend.defaultAppByUTI[UTType.plainText.identifier] = appPreview

        store.inspectDroppedFile(url: URL(fileURLWithPath: "/tmp/Makefile"))
        let inspection = try! XCTUnwrap(store.droppedInspection)
        XCTAssertEqual(inspection.ext, "")

        let changed = await store.setDefaultApp(appPixelmator, forDropped: inspection)
        XCTAssertEqual(changed.status, .changed)
        XCTAssertEqual(store.changeHistory.first?.displayLabel, UTType.plainText.identifier)

        let undone = await store.undoChange(store.changeHistory[0])
        XCTAssertEqual(undone?.status, .changed)
        XCTAssertEqual(undone?.displayLabel, UTType.plainText.identifier)
        XCTAssertTrue(store.changeHistory.isEmpty)
        XCTAssertEqual(backend.defaultApp(for: .plainText), appPreview)
    }

    func testUndoWhileBusyShowsWarningAndRetainsHistory() async {
        let (_, store) = fixture()
        let png = store.bindings.first { $0.id == "png" }!
        let changed = await store.setDefaultApp(appPixelmator, for: png)
        XCTAssertEqual(changed.status, .changed)
        let item = store.changeHistory[0]

        store.busyKey = "ext:other"
        let blocked = await store.undoChange(item)
        XCTAssertNil(blocked)
        XCTAssertEqual(store.changeHistory.count, 1)
        XCTAssertEqual(store.toast?.style, .warning)

        store.busyKey = nil
        let undone = await store.undoChange(item)
        XCTAssertEqual(undone?.status, .changed)
        XCTAssertTrue(store.changeHistory.isEmpty)
    }

    func testNormalizationAndWhitespaceBackupBundleID() {
        let (_, store) = fixture()
        XCTAssertTrue(store.isExtensionManaged(" .PNG "))
        XCTAssertFalse(store.isExtensionManaged("bad/ext"))

        let plan = preview(store, ["png": "   "])
        XCTAssertEqual(plan.invalidEntryCount, 1)
        XCTAssertEqual(plan.appNotInstalledCount, 0)
        XCTAssertTrue(plan.hasOnlyUnavailableItems)
    }
}
