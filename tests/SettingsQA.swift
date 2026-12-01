import AppKit
import Foundation
import PDFKit

@main
struct SettingsQA {
    @MainActor static func main() async throws {
        var passed = 0, failed = 0
        var results: [[String: String]] = []
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            let ok = condition(); if ok { passed += 1 } else { failed += 1 }
            results.append(["status": ok ? "PASS" : "FAIL", "name": name])
            print("\(ok ? "PASS" : "FAIL"): \(name)")
            fflush(nil)
        }
        let suite = "com.local.mopdf.settings-qa." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(false, forKey: "autosave"); prefs.set(150, forKey: "defaultZoom")
        AppPreferences.register(in: prefs)
        check(!prefs.bool(forKey: "autosave") && prefs.integer(forKey: "defaultZoom") == 150, "Registering new defaults preserves existing preferences")
        check(prefs.string(forKey: "appLanguage") == "vi" && prefs.object(forKey: "finderOpenMode") == nil, "Migration preserves Vietnamese UI; PDFs always open as tabs")
        check(prefs.bool(forKey: "restoreTabs") && prefs.bool(forKey: "rememberAnnotationTool"), "Session and tool memory have explicit defaults")
        prefs.set("keep", forKey: "unrelated")
        prefs.set("en", forKey: "appLanguage"); AppPreferences.reset(in: prefs)
        check(prefs.string(forKey: "unrelated") == "keep" && prefs.string(forKey: "appLanguage") == "vi", "Reset affects only app-owned preferences")
        prefs.set(5.0, forKey: "defaultInkWidth")
        check(AppPreferences.number("defaultInkWidth", range: 1...10, fallback: 3, store: prefs) == 5, "Valid stroke width is accepted")
        prefs.set(1000.0, forKey: "defaultInkWidth")
        check(AppPreferences.number("defaultInkWidth", range: 1...10, fallback: 3, store: prefs) == 3, "Out-of-range stroke width uses a safe default")
        prefs.set("invalid", forKey: "defaultTextSize")
        check(AppPreferences.number("defaultTextSize", range: 8...72, fallback: 14, store: prefs) == 14, "Invalid font size type uses a safe default")
        prefs.set("#123ABC", forKey: "defaultInkColor")
        check(AppPreferences.colorHex(AppPreferences.inkColor(store: prefs)) == "#123ABC", "Stroke color roundtrips without losing channels")
        prefs.set("not-a-color", forKey: "defaultInkColor")
        check(AppPreferences.colorHex(AppPreferences.inkColor(store: prefs)) == "#FF0000", "Malformed stroke color has a valid fallback")

        let local = AppLocalization(store: prefs, translations: ["Chung": "General", "Trang %@": "Page %@"])
        local.language = "en"
        check(local.text("Chung") == "General" && local.localeIdentifier == "en", "English choice resolves English interface labels")
        check(prefs.stringArray(forKey: "AppleLanguages") == ["en"], "Language override is confined to the application's preferences")
        local.language = "vi"
        check(local.text("Chung") == "Chung", "Vietnamese choice retains original labels")
        local.language = "system"
        check(prefs.persistentDomain(forName: suite)?["AppleLanguages"] == nil, "Follow System removes only the app's language override")
        local.language = "invalid"
        check(local.language == "vi", "Unsupported language values have a deterministic fallback")
        check(local.text("Unknown key") == "Unknown key", "Missing translations preserve the original label")
        check(AppLocalization.supportedLanguage(in: ["ja-JP", "vi-VN", "en-US"]) == "vi", "Follow System chooses the first supported preferred language")
        check(AppLocalization.supportedLanguage(in: ["fr-FR", "en-GB", "vi-VN"]) == "en", "Preferred English is respected even after an unsupported language")
        check(AppLocalization.supportedLanguage(in: ["ko-KR"]) == "en", "Unsupported system languages fall back to English")

        let store = UserDefaults.standard
        AppPreferences.register()
        let currentLanguage = AppLocalization.shared.language
        defer { AppLocalization.shared.language = currentLanguage }
        AppLocalization.shared.language = "en"
        check(AppLocalization.shared.translationCount >= 700, "English catalog loads in the functional test target")
        check(L("Chung") == "General" && L("Chú thích") == "Annotations", "Settings and PDF tools use the same catalog")
        check(L("Có %@ tài liệu chưa lưu", "2") == "2 documents have unsaved changes", "Interpolated message preserves its argument")
        check(L("Độ đậm: %@%%", "75") == "Opacity: 75%", "Percent formatting is preserved")
        check(SettingsCategory.allCases.count == 6 && SettingsCategory.files.title == "Files & data", "All six settings categories localize")
        check(OCRLanguage.vietnamese.recognitionLanguages == ["vi"], "UI language never changes OCR recognition languages")
        let ocrValue = store.string(forKey: "defaultOCRLanguage")
        AppLocalization.shared.language = "vi"
        check(store.string(forKey: "defaultOCRLanguage") == ocrValue, "Switching interface language preserves the OCR preference")

        let folder = LibraryStore.supportDirectory
        func fixture(_ name: String, pages: Int = 3) throws -> URL {
            let document = PDFDocument()
            for _ in 0..<pages {
                let image = NSImage(size: NSSize(width: 400, height: 600), flipped: false) { rect in NSColor.white.setFill(); rect.fill(); return true }
                document.insert(PDFPage(image: image)!, at: document.pageCount)
            }
            let url = folder.appendingPathComponent(name)
            guard document.write(to: url) else { throw CocoaError(.fileWriteUnknown) }
            return url
        }
        let a = try fixture("Hồ sơ A.pdf"), b = try fixture("Hồ sơ B.pdf"), c = try fixture("Scan C.pdf")
        let startupPDF = SourceProtectedPDFView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        startupPDF.document = PDFDocument(url: a)
        startupPDF.go(to: startupPDF.document!.page(at: 0)!)
        var startupPage: Int?
        let coordinator = PDFViewWrapper.Coordinator(onPageChange: { startupPage = $0 })
        coordinator.pdfView = startupPDF
        startupPDF.pendingInitialPageIndex = 1
        coordinator.pdfViewPageChanged()
        check(startupPage == nil, "Initial PDFKit notifications cannot overwrite a pending restored page")
        startupPDF.pendingInitialPageIndex = nil
        coordinator.pdfViewPageChanged()
        check(startupPage == 0, "Normal page notifications resume after initial positioning")
        let sourceBytes = try Data(contentsOf: a)
        let workspace = DocumentWorkspace(); let aid = workspace.open(url: a), bid = workspace.open(url: b)
        workspace.viewModels[aid]!.goToPage(1); workspace.viewModels[bid]!.goToPage(2)
        workspace.move(bid, before: aid); workspace.activeItemID = aid
        let other = DocumentWorkspace(); _ = other.open(url: c)
        store.set(true, forKey: "restoreTabs"); WorkspaceResumeStore.capture([workspace, workspace, other])
        let records = WorkspaceResumeStore.read()
        check(Set(records.map(\.key)).count == 2 && records.count == 2, "Duplicate native registrations cannot create extra restored windows")
        check(records.count == 2 && records[0].documents.count == 2, "Session snapshot preserves independent windows and tab counts")
        check(records[0].activeIndex == 1 && records[0].documents.map(\.page) == [2,1], "Session snapshot preserves tab order, active tab and reading pages")
        check(WorkspaceResumeStore.resolve(records[0].documents[0])?.lastPathComponent == b.lastPathComponent, "Restored security bookmark resolves the correct Unicode filename")
        let beforeModel = workspace.viewModels[aid]!
        AppLocalization.shared.language = "en"
        check(workspace.viewModels[aid] === beforeModel && workspace.activeItemID == aid && beforeModel.currentPageIndex == 1, "Changing language preserves document identity, selection and page")
        AppLocalization.shared.language = "vi"
        // Build 56: one window. Every saved window is restored as tabs of it.
        let firstWindow = UUID(), secondWindow = UUID()
        let plan = WorkspaceOpeningPlan.takeRestoration("main", workspace: firstWindow)
        check(plan?.documents.count == 3 && plan?.activeIndex == 1, "Restoration merges every saved window into one window's tabs")
        check(WorkspaceOpeningPlan.takeRestoration("main", workspace: secondWindow) == nil && WorkspaceOpeningPlan.owns(firstWindow),
              "While the restoring window is open, no other window restores the tabs again")
        // Build 58: Quit after the window was closed keeps the session; the
        // next window (Dock) restores it.
        WorkspaceResumeStore.capture([])
        check(WorkspaceResumeStore.read().flatMap(\.documents).count == 3, "Quit with no open window keeps the tabs of the closed window")
        WorkspaceOpeningPlan.release(firstWindow)
        check(WorkspaceOpeningPlan.takeRestoration("main", workspace: secondWindow)?.documents.count == 3,
              "After the window closes, the next window restores its tabs")
        WorkspaceOpeningPlan.release(secondWindow)
        let live = DocumentWorkspace(); _ = live.open(url: a); _ = live.open(url: c)
        WorkspaceResumeStore.scheduleCapture(live); try await Task.sleep(for: .milliseconds(900))
        check(WorkspaceResumeStore.read().map(\.documents.count) == [2], "Tab changes are saved without waiting for Quit, so a crash keeps the latest tabs")
        store.set(false, forKey: "restoreTabs"); WorkspaceResumeStore.capture([workspace])
        check(WorkspaceResumeStore.read().isEmpty && !FileManager.default.fileExists(atPath: folder.appendingPathComponent("reading-session.json").path), "Disabling restoration removes the previous session snapshot")
        store.set(true, forKey: "restoreTabs")
        try Data("invalid session".utf8).write(to: folder.appendingPathComponent("reading-session.json"))
        check(WorkspaceResumeStore.read().isEmpty, "Corrupt session state does not crash or open arbitrary files")

        let router = ExternalPDFOpenRouter(windowAttachmentGrace: .milliseconds(1)); var existingOpens = 0
        router.configurePresentation(requestWorkspace: {}, activateApplication: {})
        router.register(id: UUID(), isActive: true, contains: { $0 == a }, open: { existingOpens += $0.count }, focus: {})
        _ = router.submit([a,b,b,c]); try await Task.sleep(for: .milliseconds(100))
        check(existingOpens == 3, "Finder files open as tabs of the window: one existing, two new, duplicates ignored")
        let cold = ExternalPDFOpenRouter(windowAttachmentGrace: .milliseconds(1)); var coldOpened = 0
        cold.configurePresentation(requestWorkspace: {}, activateApplication: {})
        _ = cold.submit([a]); cold.register(id: UUID(), isActive: true, contains: { _ in false }, open: { coldOpened += $0.count }, focus: {})
        check(coldOpened == 1, "Cold Finder opening uses the first window")
        _ = router.submit([URL(fileURLWithPath: "/tmp/settings-qa-new.pdf")])
        check(existingOpens == 4, "A new Finder file opens in the active window")

        store.set(5.0, forKey: "defaultInkWidth"); store.set("#123ABC", forKey: "defaultInkColor"); store.set(18.0, forKey: "defaultTextSize")
        let model = ViewerViewModel(); model.open(url: a); model.makeQAWorkingCopy()
        store.set("english", forKey: "defaultOCRLanguage")
        check(ViewerViewModel().ocrLanguage == .english, "New OCR models use the configured recognition language")
        store.set("vietnameseEnglish", forKey: "defaultOCRLanguage")
        check(model.inkLineWidth == 5 && AppPreferences.colorHex(NSColor(model.inkColor)) == "#123ABC", "New document models use the configured drawing defaults")
        let annotation = AnnotationService.addFreeText(in: model.session, pageIndex: 0, text: "Test", color: .black)!
        check(annotation.font?.pointSize == 18, "New text objects use the configured font size")
        store.set(24.0, forKey: "defaultTextSize")
        check(annotation.font?.pointSize == 18, "Changing defaults never restyles existing objects")
        store.set(true, forKey: "rememberAnnotationTool"); model.chooseAnnotationTool(.draw)
        check(store.string(forKey: "lastAnnotationTool") == "draw", "Selecting a tool persists its stable identifier")
        model.goToPage(1)
        check(model.inkDrawingEnabled, "Enabled tool memory preserves drawing across pages")
        store.set(false, forKey: "rememberAnnotationTool"); model.goToPage(2)
        let returnedToText: Bool
        if case .text = model.interaction { returnedToText = true } else { returnedToText = false }
        check(!model.inkDrawingEnabled && returnedToText, "Disabled tool memory returns to text selection on page changes")
        store.set(true, forKey: "rememberAnnotationTool"); model.activateTask(.annotate)
        check(model.inkDrawingEnabled, "Returning to annotations restores the last drawing tool")

        let locked = folder.appendingPathComponent("Locked.pdf")
        let encrypted = PDFDocument(url: a)!
        check(encrypted.write(to: locked, withOptions: [.userPasswordOption: "QA-secret", .ownerPasswordOption: "QA-owner"]), "Encrypted session fixture is created")
        let lockedWorkspace = DocumentWorkspace(); let lockedID = lockedWorkspace.open(url: locked, lastPage: 2)
        let lockedModel = lockedWorkspace.viewModels[lockedID]!
        check(lockedModel.passwordNeeded, "Restoring an encrypted document still requires its password")
        WorkspaceResumeStore.capture([lockedWorkspace])
        check(WorkspaceResumeStore.read().first?.documents.count == 1 && WorkspaceResumeStore.read().first?.documents.first?.page == 2, "Locked documents retain their pending reading page in session snapshots")
        let rawSession = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("reading-session.json"))) as! [[String: Any]]
        let rawDocument = (rawSession[0]["documents"] as! [[String: Any]])[0]
        check(Set(rawDocument.keys) == Set(["bookmark", "page"]), "Session records contain no password or document content fields")
        lockedModel.passwordInput = "wrong"; lockedModel.unlock()
        check(lockedModel.passwordNeeded && lockedModel.pageAfterUnlock == 2, "Wrong password does not discard the saved reading position")
        lockedModel.passwordInput = "QA-secret"; lockedModel.unlock()
        check(!lockedModel.passwordNeeded && lockedModel.currentPageIndex == 2 && lockedModel.passwordInput.isEmpty, "Unlock restores the saved page and clears the entered password")

        store.removeObject(forKey: "lastExportDirectory"); store.set("ask", forKey: "exportDirectoryPolicy")
        ExportDirectoryPreference.remember(a)
        check(store.data(forKey: "lastExportDirectory") == nil, "Ask-every-time mode does not remember an export folder")
        store.set("recent", forKey: "exportDirectoryPolicy"); ExportDirectoryPreference.remember(a)
        check(store.data(forKey: "lastExportDirectory") != nil, "Recent-folder mode stores a security-scoped directory bookmark")
        let panel = NSSavePanel(); ExportDirectoryPreference.configure(panel)
        check(panel.directoryURL?.standardizedFileURL == folder.standardizedFileURL, "The output panel starts in the remembered export directory")
        store.set("invalid bookmark".data(using: .utf8), forKey: "lastExportDirectory")
        let invalidPanel = NSSavePanel(); ExportDirectoryPreference.configure(invalidPanel)
        check(invalidPanel.directoryURL?.standardizedFileURL != URL(fileURLWithPath: "invalid bookmark"), "A malformed export bookmark is ignored safely")

        // Build 56 removed settings backup/restore.
        let afterSource = try Data(contentsOf: a)
        check(afterSource == sourceBytes, "Settings and language workflows preserve source PDF bytes")
        let report: [String: Any] = ["pass": passed, "fail": failed, "cases": results]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys]).write(to: folder.appendingPathComponent("settings-results.json"))
        print("TOTAL \(passed + failed); PASS \(passed); FAIL \(failed)")
        print("Evidence: \(folder.path)")
        if failed > 0 { exit(1) }
    }
}
