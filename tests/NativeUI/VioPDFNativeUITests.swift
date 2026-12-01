import XCTest
import AppKit
import PDFKit

/// Drives only a disposable review bundle and source-controlled PDF fixtures.
/// Running the UI suite requires explicit authorization for native automation.
@MainActor
final class VioPDFNativeUITests: XCTestCase {
    private var app: XCUIApplication!
    // Keep the external runner's disposable files outside protected Documents.
    // The calling shell copies the resulting evidence into the project later.
    private var evidence: URL { URL(fileURLWithPath: "/Users/admin/Library/VQA41") }
    private var fixtures: URL { evidence.appendingPathComponent("fixtures") }
    private var outputs: URL!
    private var exports: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        let path = environment["VIOPDF_NATIVE_APP"] ?? "/Users/admin/Library/Developer/VioPDFBuilds/tabs41-review.app"
        app = XCUIApplication(url: URL(fileURLWithPath: path))
        let identifier = name.replacingOccurrences(of: "[^A-Za-z0-9]", with: "-", options: .regularExpression)
        let cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        outputs = cache.appendingPathComponent("NativeQA41/\(identifier)-\(Int(Date().timeIntervalSince1970 * 1000))")
        try FileManager.default.createDirectory(at: outputs, withIntermediateDirectories: true)
        print("NATIVE OUTPUT DIRECTORY: \(outputs.path)")
        let exportRoot = environment["VIOPDF_NATIVE_EXPORT_ROOT"] ?? evidence.appendingPathComponent("exports").path
        exports = URL(fileURLWithPath: exportRoot).appendingPathComponent(String(name.components(separatedBy: " ").last!.prefix(6)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: exports.path))
    }


    private func fresh() {
        // The review bundle contains only disposable QA documents.
        app.terminate()
        app.launchArguments = ["-appLanguage", "vi", "-AppleLanguages", "(en)", "-restoreTabs", "NO", "-finderOpenMode", "tab", "-sidebarOnOpen", "remember", "-autosave", "NO", "-NSQuitAlwaysKeepsWindows", "NO", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(app.windows.buttons["Mở PDF…"].waitForExistence(timeout: 15))
        let workspaces = app.windows.matching(NSPredicate(format: "identifier BEGINSWITH %@", "workspace-AppWindow"))
        while workspaces.count > 1 {
            let extra = workspaces.element(boundBy: workspaces.count - 1)
            // Never close a restored document: only an empty QA welcome window.
            XCTAssertTrue(extra.buttons["Mở PDF…"].exists)
            extra.buttons["_XCUI:CloseWindow"].click()
        }
    }
    private func capture(_ label: String) throws {
        try app.debugDescription.write(to: outputs.appendingPathComponent(label + ".txt"), atomically: true, encoding: .utf8)
        let surface = app.dialogs.firstMatch.exists ? app.dialogs.firstMatch : app.windows.firstMatch
        let shot = surface.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = label; attachment.lifetime = .keepAlways; add(attachment)
        try shot.pngRepresentation.write(to: outputs.appendingPathComponent(label + ".png"))
        print("NATIVE EVIDENCE: \(outputs.path)/\(label).png")
    }
    private func menu(_ title: String, item: String) {
        let aliases = ["File": "Tệp", "Edit": "Sửa", "View": "Xem", "Window": "Cửa sổ", "Help": "Trợ giúp"]
        let actual = app.menuBars.menuBarItems[title].exists ? title : (aliases[title] ?? title)
        app.menuBars.menuBarItems[actual].click()
        let command = app.menuItems[item].firstMatch
        XCTAssertTrue(command.waitForExistence(timeout: 5)); command.click()
    }
    private func goTo(_ url: URL) {
        app.typeKey("g", modifierFlags: [.command, .shift])
        let path = app.windows.textFields["PathTextField"].firstMatch
        if !path.waitForExistence(timeout: 3) { app.typeKey("g", modifierFlags: [.command, .shift]) }
        if !path.waitForExistence(timeout: 5) { try? capture("path-panel-not-ready") }
        XCTAssertTrue(path.exists)
        enter(url.path, into: path, identifier: "PathTextField")
        path.typeKey(.return, modifierFlags: [])
        if !path.waitForNonExistence(timeout: 4) { path.typeKey(.return, modifierFlags: []) }
        if path.exists { print("PATH NAVIGATION VALUE: \(path.value ?? "nil")"); try? capture("path-navigation-failure") }
        XCTAssertTrue(path.waitForNonExistence(timeout: 4))
    }
    private func open(_ url: URL) {
        app.typeKey("o", modifierFlags: .command)
        // File-panel navigation is meaningful only after the Open panel exists.
        XCTAssertTrue(app.windows.buttons["Open"].firstMatch.waitForExistence(timeout: 10))
        if url.path.unicodeScalars.allSatisfy({ $0.isASCII }) {
            goTo(url)
        } else {
            goTo(url.deletingLastPathComponent())
            let file = app.windows.images[url.lastPathComponent].firstMatch
            XCTAssertTrue(file.waitForExistence(timeout: 5)); file.click()
        }
        let button = app.windows.buttons["Open"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5)); wait(5) { button.isEnabled }; button.click()
        let title = app.windows.toolbars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", url.lastPathComponent.prefix(2).description)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
    }
    private func save(_ url: URL) {
        // Print's parent panel also exposes a Save button (PDPrint). The
        // standard file panel's OKButton is the action that writes the PDF.
        let button = app.windows.buttons.matching(NSPredicate(format: "identifier == %@ AND title == %@", "OKButton", "Save")).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15)); goTo(url.deletingLastPathComponent())
        let name = app.windows.textFields["saveAsNameTextField"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        enter(url.lastPathComponent, into: name, identifier: "saveAsNameTextField")
        button.click()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: url.path) }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 20), .completed)
    }
    private func enter(_ text: String, into field: XCUIElement, identifier: String) {
        field.click()
        let flag = exports.appendingPathComponent("field-\(UUID().uuidString).json")
        let request = try! JSONSerialization.data(withJSONObject: ["flag": flag.path, "text": text, "identifier": identifier])
        print("NATIVE FIELD VALUE: " + String(decoding: request, as: UTF8.self))
        wait(10) { FileManager.default.fileExists(atPath: flag.path) }
        let result = try! JSONSerialization.jsonObject(with: Data(contentsOf: flag)) as! [String: Any]
        XCTAssertEqual(result["passed"] as? Bool, true); XCTAssertEqual(field.value as? String, text)
    }
    private func tab(_ prefix: String) -> XCUIElement {
        app.windows.toolbars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }
    private func wait(_ timeout: TimeInterval = 30, _ condition: @escaping () -> Bool) {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: timeout), .completed)
    }
    private func chooseFolder(_ folder: URL, prompt: String) {
        goTo(folder)
        let choose = app.windows.buttons[prompt].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5)); XCTAssertTrue(choose.isEnabled); choose.click()
    }
    private func imageFiles(_ folder: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        return (files?.allObjects as? [URL] ?? []).filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
    }

    func test05RecoverExportAndEscape() throws {
        app.activate()
        let close = app.windows.buttons["Đóng Xuất"].firstMatch
        if !close.exists {
            fresh(); open(fixtures.appendingPathComponent("tabs/01 Hồ sơ A.pdf"))
            menu("File", item: "Xuất bản sao…")
        }
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        try capture("export-before-escape")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        try capture("export-recovered-with-escape")
    }

    private func windowLayout(_ action: String, size: [Int] = []) throws {
        let flag=exports.appendingPathComponent("layout-\(UUID().uuidString).json")
        let request=try JSONSerialization.data(withJSONObject:["flag":flag.path,"action":action,"size":size])
        print("NATIVE WINDOW LAYOUT: " + String(decoding:request,as:UTF8.self))
        wait(15) { FileManager.default.fileExists(atPath:flag.path) }
        let result=try JSONSerialization.jsonObject(with:Data(contentsOf:flag)) as! [String:Any]
        XCTAssertEqual(result["passed"] as? Bool,true)
    }

    private func loadSixFixtureTabs() throws {
        let names = ["01 Hồ sơ A.pdf", "02 Hồ sơ B.pdf", "03 Biên bản làm việc.pdf", "04 Kết luận kiểm tra.pdf", "05 Tài liệu đối chiếu.pdf", "06 Phụ lục bổ sung.pdf"]
        // This case targets mouse dragging. Load known fixtures through the
        // system open route already covered by the Finder matrix, and verify
        // native focus before sending any keyboard or mouse events.
        let flag = exports.appendingPathComponent("fixture-\(UUID().uuidString).json")
        let request = try JSONSerialization.data(withJSONObject: ["flag": flag.path, "paths": names.map { fixtures.appendingPathComponent("tabs/" + $0).path }])
        print("NATIVE FIXTURE OPEN: " + String(decoding: request, as: UTF8.self))
        wait(15) { FileManager.default.fileExists(atPath: flag.path) }
        let focus = try JSONSerialization.jsonObject(with: Data(contentsOf: flag)) as! [String: Any]
        XCTAssertEqual(focus["passed"] as? Bool, true)
        wait(10) { self.app.state == .runningForeground }
        try windowLayout("resize",size:[1200,720])
        for prefix in ["01", "02", "03", "04", "05", "06"] { XCTAssertTrue(tab(prefix).waitForExistence(timeout: 10)) }
        tab("06").click(); XCTAssertTrue(tab("06").isSelected)
    }

    func test10NativeTabReorderAndCancel() throws {
        fresh(); try loadSixFixtureTabs()
        let page = app.windows.textFields.matching(NSPredicate(format: "placeholderValue == %@", "Trang")).firstMatch
        XCTAssertTrue(page.exists)
        XCTAssertEqual(page.value as? String, "4", "Establish page 4 before starting the drag")
        try capture("drag-before")
        let source = tab("03"), destination = tab("02")
        source.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).click(forDuration: 0.3, thenDragTo: destination.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)))
        XCTAssertLessThan(tab("03").frame.minX, tab("02").frame.minX)
        XCTAssertTrue(tab("06").isSelected); XCTAssertEqual(page.value as? String, "4")
        try capture("drag-after")
        let before = tab("06").frame
        tab("06").coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).click(forDuration: 0.3, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4)))
        XCTAssertEqual(tab("06").frame, before); XCTAssertEqual(page.value as? String, "4")
        try capture("outside-drop-cancelled")
    }

    func test12TabHeaderGeometryTransitions() throws {
        fresh(); try loadSixFixtureTabs()
        let sidebarContents=app.windows.radioGroups["Nội dung thanh bên"].firstMatch
        if sidebarContents.exists { app.windows.toolbars.buttons["Thanh bên tài liệu"].click() }
        XCTAssertTrue(sidebarContents.waitForNonExistence(timeout:5))
        func verify(_ label: String, sidebarVisible: Bool) throws {
            let window=app.windows.firstMatch,toolbar=window.toolbars.firstMatch
            XCTAssertTrue(toolbar.waitForExistence(timeout:8))
            let sidebar=toolbar.buttons["Thanh bên tài liệu"].firstMatch
            XCTAssertTrue(sidebar.exists)
            wait(5) { sidebarContents.exists == sidebarVisible }
            let traffic=["_XCUI:CloseWindow","_XCUI:MinimizeWindow","_XCUI:FullScreenWindow"].map{window.buttons[$0]}.filter{$0.exists && $0.frame.minX.isFinite && $0.frame.width>0}
            let right=traffic.map{$0.frame.maxX}.max() ?? window.frame.minX+68
            try capture(label)
            XCTAssertGreaterThanOrEqual(sidebar.frame.minX,right+4,"Sidebar must clear window controls")
            let tabs=toolbar.buttons.matching(NSPredicate(format:"label MATCHES %@","0[1-6] .*"))
            XCTAssertGreaterThan(tabs.count,0)
            for tab in tabs.allElementsBoundByIndex {
                XCTAssertGreaterThanOrEqual(tab.frame.minX,sidebar.frame.maxX+4,"Tab must clear sidebar button")
                XCTAssertLessThanOrEqual(tab.frame.maxX,window.frame.maxX-8,"Tab must fit the window")
            }
            let newTab=toolbar.buttons["Tab mới"],overflow=toolbar.menuButtons.firstMatch
            XCTAssertTrue(newTab.exists);XCTAssertTrue(overflow.exists)
            XCTAssertLessThanOrEqual(newTab.frame.maxX,window.frame.maxX-8)
            XCTAssertLessThanOrEqual(overflow.frame.maxX,window.frame.maxX-8)
            XCTAssertGreaterThan(overflow.frame.minX,newTab.frame.maxX+2,"Tab actions must not overlap")
            XCTAssertFalse(toolbar.staticTexts["VioPDF"].exists,"System title must not overlap tab actions")
            XCTAssertTrue(tab("06").isSelected)
            let page=window.textFields.matching(NSPredicate(format:"placeholderValue == %@","Trang")).firstMatch
            XCTAssertEqual(page.value as? String,"4")
        }
        try windowLayout("resize",size:[900,650]); try verify("narrow-sidebar-hidden",sidebarVisible:false)
        app.windows.toolbars.buttons["Thanh bên tài liệu"].click(); try verify("narrow-sidebar-visible",sidebarVisible:true)
        try windowLayout("resize",size:[1200,720]); try verify("wide-sidebar-visible",sidebarVisible:true)
        app.windows.toolbars.buttons["Thanh bên tài liệu"].click(); try verify("wide-sidebar-hidden",sidebarVisible:false)
        try windowLayout("fullscreen"); try verify("fullscreen-sidebar-hidden",sidebarVisible:false)
        tab("03").coordinate(withNormalizedOffset:CGVector(dx:0.25,dy:0.5)).click(forDuration:0.3,thenDragTo:tab("02").coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:0.5)))
        XCTAssertLessThan(tab("03").frame.minX,tab("02").frame.minX,"Fullscreen tab drag must use its owning document window")
        app.windows.toolbars.buttons["Thanh bên tài liệu"].click(); try verify("fullscreen-sidebar-visible",sidebarVisible:true)
        try windowLayout("fullscreen"); try verify("fullscreen-exit",sidebarVisible:true)
        try windowLayout("resize",size:[900,650]); try verify("narrow-after-fullscreen",sidebarVisible:true)
    }

    private var settingsWindow: XCUIElement {
        app.windows.matching(NSPredicate(format: "title == %@ OR title == %@", "Cài đặt", "Settings")).firstMatch
    }
    private func settingsControl(_ identifier: String) -> XCUIElement {
        settingsWindow.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
    private func openSettings() throws {
        app.typeKey(",", modifierFlags: .command)
        if !settingsWindow.waitForExistence(timeout: 8) { try capture("settings-window-not-found") }
        XCTAssertTrue(settingsWindow.exists)
    }
    private func settingsCategory(_ key: String) {
        let item = settingsControl("settings.category." + key)
        XCTAssertTrue(item.waitForExistence(timeout: 5)); item.click()
    }
    private func preference(_ key: String, choose value: String) {
        let picker = settingsControl("settings." + key)
        XCTAssertTrue(picker.waitForExistence(timeout: 5)); picker.click()
        let candidates = app.menuItems.matching(NSPredicate(format: "title == %@ OR label == %@", value, value))
        wait(5) { candidates.allElementsBoundByIndex.contains(where: { $0.isHittable }) }
        guard let option = candidates.allElementsBoundByIndex.first(where: { $0.isHittable }) else { XCTFail("Missing preference option " + value); return }
        option.click()
    }
    private func settingFlag(_ key: String, enabled: Bool) {
        let toggle = settingsControl("settings." + key)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        func checked() -> Bool { (toggle.value as? String) == "1" }
        if checked() != enabled { toggle.click() }
        wait(5) { checked() == enabled }
    }
    private func captureSettings(_ label: String) throws {
        try app.debugDescription.write(to: outputs.appendingPathComponent(label + ".txt"), atomically: true, encoding: .utf8)
        let screenshot = settingsWindow.screenshot()
        try screenshot.pngRepresentation.write(to: outputs.appendingPathComponent(label + ".png"))
        let attachment = XCTAttachment(screenshot: screenshot); attachment.name = label; attachment.lifetime = .keepAlways; add(attachment)
        print("NATIVE EVIDENCE: \(outputs.path)/\(label).png")
    }
    func test15SettingsLanguageAndDefaults() throws {
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-NSQuitAlwaysKeepsWindows", "NO", "-ApplePersistenceIgnoreState", "YES"]
        app.launch(); XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        try openSettings(); settingsCategory("general"); preference("language", choose: "Tiếng Việt")
        XCTAssertTrue(settingsWindow.staticTexts["Chung"].firstMatch.waitForExistence(timeout: 5))
        for category in ["general", "reading", "annotations", "ocr", "files", "about"] {
            settingsCategory(category); try captureSettings("settings-vi-" + category)
        }
        settingsCategory("general"); preference("language", choose: "English")
        XCTAssertTrue(settingsWindow.staticTexts["General"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.menuBars.menuBarItems["File"].waitForExistence(timeout: 5))
        for category in ["general", "reading", "annotations", "ocr", "files", "about"] {
            settingsCategory(category); try captureSettings("settings-en-" + category)
        }
        settingsCategory("general")
        let dark = settingsWindow.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Dark")).firstMatch
        XCTAssertTrue(dark.exists); dark.click(); try captureSettings("settings-dark")
        let light = settingsWindow.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Light")).firstMatch
        XCTAssertTrue(light.exists); light.click()
        settingFlag("restore-tabs", enabled: false); settingFlag("restore-tabs", enabled: true)
        preference("finder-mode", choose: "New window"); preference("finder-mode", choose: "New tab")
        settingsCategory("reading"); preference("zoom", choose: "Fit width")
        preference("sidebar-mode", choose: "Always hide"); preference("sidebar-mode", choose: "Remember last state")
        settingsCategory("annotations"); preference("ink-width", choose: "5 pt"); preference("text-size", choose: "18 pt")
        settingsCategory("ocr"); preference("ocr-language", choose: "English"); preference("export-directory", choose: "Last used folder")
        settingsCategory("files"); settingFlag("autosave", enabled: false); settingFlag("autosave", enabled: true)
        settingsControl("settings.reset").click()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 5)); app.buttons["Cancel"].firstMatch.click()
        settingsCategory("general"); preference("language", choose: "Tiếng Việt")
        settingsCategory("annotations")
        XCTAssertTrue(settingsWindow.staticTexts["Chú thích"].firstMatch.exists)
        XCTAssertTrue(settingsControl("settings.ink-width").value as? String == "5 pt")
        settingsCategory("ocr")
        XCTAssertTrue(settingsControl("settings.ocr-language").value as? String == "Tiếng Anh")
        settingsCategory("general"); preference("language", choose: "English")
        settingsWindow.buttons["_XCUI:CloseWindow"].click()
        try open(fixtures.appendingPathComponent("tabs/01 Hồ sơ A.pdf"))
        let beforeCount = app.windows.toolbars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Close ")).count
        XCTAssertGreaterThanOrEqual(beforeCount, 1)
        try openSettings(); preference("language", choose: "Tiếng Việt")
        settingsWindow.buttons["_XCUI:CloseWindow"].click()
        XCTAssertTrue(tab("01 ").exists)
        XCTAssertEqual(app.windows.toolbars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Đóng ")).count, beforeCount)
        try openSettings(); preference("language", choose: "English")
        settingsWindow.buttons["_XCUI:CloseWindow"].click()
        app.typeKey("q", modifierFlags: .command); wait(10) { self.app.state == .notRunning }
        app.launch(); XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        try openSettings()
        XCTAssertTrue(settingsWindow.staticTexts["General"].firstMatch.waitForExistence(timeout: 5))
        try captureSettings("settings-language-persisted-after-relaunch")
        preference("language", choose: "Tiếng Việt")
        let system = settingsWindow.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Hệ thống")).firstMatch
        XCTAssertTrue(system.exists); system.click()
        settingsWindow.buttons["_XCUI:CloseWindow"].click()
        app.typeKey("q", modifierFlags: .command); wait(10) { self.app.state == .notRunning }
    }

    func test20ExportPDFVariantsAndEscape() throws {
        fresh(); open(fixtures.appendingPathComponent("tabs/01 Hồ sơ A.pdf"))
        menu("File", item: "Xuất bản sao…")
        XCTAssertTrue(app.windows.buttons["Xuất PDF…"].waitForExistence(timeout: 5))
        try capture("export-sheet")
        app.windows.buttons["Xuất PDF…"].click()
        let plain = exports.appendingPathComponent("export.pdf"); save(plain)
        XCTAssertEqual(PDFDocument(url: plain)?.pageCount, 10)
        app.windows.buttons["Xuất tối ưu ảnh…"].click()
        let optimized = exports.appendingPathComponent("optimized.pdf"); save(optimized)
        XCTAssertEqual(PDFDocument(url: optimized)?.pageCount, 10)
        let passwords = app.windows.secureTextFields
        XCTAssertEqual(passwords.count, 2)
        passwords.element(boundBy: 0).click(); passwords.element(boundBy: 0).typeText("41004100")
        passwords.element(boundBy: 1).click(); passwords.element(boundBy: 1).typeText("41004101")
        app.windows.buttons["Xuất mã hóa…"].click()
        let encrypted = exports.appendingPathComponent("encrypted.pdf"); save(encrypted)
        let pdf = try XCTUnwrap(PDFDocument(url: encrypted)); XCTAssertTrue(pdf.isLocked)
        XCTAssertTrue(pdf.unlock(withPassword: "41004100")); XCTAssertEqual(pdf.pageCount, 10)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.windows.buttons["Đóng Xuất"].waitForNonExistence(timeout: 5))
        try capture("export-complete-and-closed")
    }

    func test30CompressionPreviewAndImageExport() throws {
        fresh(); open(fixtures.appendingPathComponent("Scan.pdf"))
        menu("File", item: "Xuất bản sao…")
        app.windows.buttons["Nén & lưu…"].click()
        XCTAssertTrue(app.windows.buttons["Chọn nơi lưu…"].waitForExistence(timeout: 30))
        try capture("compression-preview")
        app.windows.buttons["Chọn nơi lưu…"].click()
        let compressed = exports.appendingPathComponent("compressed.pdf"); save(compressed)
        XCTAssertEqual(PDFDocument(url: compressed)?.pageCount, 1)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.windows.buttons["Chọn nơi lưu…"].waitForNonExistence(timeout: 5))
        for format in ["PNG", "JPEG"] {
            let folder = exports.appendingPathComponent(format)
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
            app.windows.radioButtons["Trang này"].click(); app.windows.radioButtons[format].click()
            app.windows.buttons["Xuất ảnh…"].click(); chooseFolder(folder, prompt: "Xuất vào đây")
            wait { self.imageFiles(folder).count == 1 }
            let file = try XCTUnwrap(imageFiles(folder).first)
            XCTAssertNotNil(NSImage(contentsOf: file))
            app.activate()
            try capture("image-" + format)
        }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.windows.buttons["Đóng Xuất"].waitForNonExistence(timeout: 5))
    }

    func test40SearchableOCRApplySaveReopen() throws {
        fresh(); open(fixtures.appendingPathComponent("Scan.pdf"))
        menu("File", item: "Tạo bản làm việc…")
        let working = exports.appendingPathComponent("ocr-working.pdf"); save(working)
        menu("OCR", item: "Tạo PDF tìm kiếm được…")
        app.windows.buttons["Nhận dạng"].click()
        let apply = app.windows.buttons["Áp dụng lớp chữ"]
        wait(60) { apply.exists && apply.isEnabled }
        try capture("ocr-recognized")
        apply.click(); app.typeKey(.escape, modifierFlags: [])
        app.typeKey("s", modifierFlags: .command)
        wait { !(PDFDocument(url: working)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
        let pdf = try XCTUnwrap(PDFDocument(url: working)); XCTAssertEqual(pdf.pageCount, 1)
        try XCTUnwrap(pdf.string).write(to: outputs.appendingPathComponent("independent-ocr-text.txt"), atomically: true, encoding: .utf8)
        try capture("ocr-applied-saved")
    }

    func test70NativePrintToPDF() throws {
        fresh(); open(fixtures.appendingPathComponent("tabs/01 Hồ sơ A.pdf"))
        app.typeKey("p", modifierFlags: .command)
        XCTAssertTrue(app.windows.buttons["Print"].waitForExistence(timeout: 15))
        try capture("native-print-panel")
        let pdfMenu = app.windows.menuButtons["PDF"].firstMatch
        XCTAssertTrue(pdfMenu.exists); pdfMenu.click()
        try capture("native-print-pdf-menu")
        let savePDF = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Save as PDF")).firstMatch
        XCTAssertTrue(savePDF.waitForExistence(timeout: 5)); savePDF.click()
        try capture("native-print-save-panel")
        let printed = exports.appendingPathComponent("printed.pdf"); save(printed)
        XCTAssertEqual(PDFDocument(url: printed)?.pageCount, 10)
        try capture("native-print-to-pdf-complete")
    }

    func test85VietnameseIMEAndTabSwitch() throws {
        throw XCTSkip("XCTest configures an ABC keyboard on this machine. Native Telex is verified separately with ime-native.swift, including tab switching and input-source restoration.")
    }

    func test00InstalledFinderLifecycleAndRouting() throws {
        guard ProcessInfo.processInfo.environment["VIOPDF_NATIVE_APP"] == "/Applications/VioPDF.app" else {
            throw XCTSkip("Finder matrix runs against the installed build after installation")
        }
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        let folder = fixtures.appendingPathComponent("tabs")
        func select(_ directory: URL, file: String? = nil) {
            finder.activate(); finder.typeKey("g", modifierFlags: [.command, .shift])
            let path = finder.windows.textFields["PathTextField"].firstMatch
            XCTAssertTrue(path.waitForExistence(timeout: 5))
            enter(directory.path, into: path, identifier: "PathTextField")
            path.typeKey(.return, modifierFlags: [])
            // Finder may accept an autocomplete candidate on the first Return.
            // Commit navigation with a second Return only while the panel remains.
            if !path.waitForNonExistence(timeout: 3) { path.typeKey(.return, modifierFlags: []) }
            XCTAssertTrue(path.waitForNonExistence(timeout: 5))
            finder.typeKey("1", modifierFlags: .command)
            if let file {
                let icon = finder.windows.images[file].firstMatch
                XCTAssertTrue(icon.waitForExistence(timeout: 8)); icon.click()
            }
        }
        func openSelection(_ label: String) throws {
            finder.typeKey("o", modifierFlags: .command)
            // Read state before any target AX/window query, which might focus it.
            wait(15) { self.app.state == .runningForeground }
            print("FINDER FOREGROUND BEFORE AX: \(label) = \(app.state.rawValue)")
            try capture(label)
        }
        // Establish a normal, empty QA session before the cold Finder launch.
        // Earlier launch-argument tests ignore saved scenes; Finder launches
        // normally and may otherwise restore an older empty QA welcome scene.
        // Close only exact disposable fixtures or an empty welcome window.
        do {
            app.activate()
            let aboutClose = app.dialogs.buttons["_XCUI:CloseWindow"].firstMatch
            if aboutClose.exists { aboutClose.click() }
            let allowed = Set(["01 Hồ sơ A.pdf", "02 Hồ sơ B.pdf", "03 Biên bản làm việc.pdf", "04 Kết luận kiểm tra.pdf", "05 Tài liệu đối chiếu.pdf", "06 Phụ lục bổ sung.pdf", "Multi-A.pdf", "Multi-B.pdf"])
            while app.windows.count > 0 {
                let window = app.windows.firstMatch
                XCTAssertTrue(window.buttons["Mở PDF…"].exists || allowed.contains(window.title.precomposedStringWithCanonicalMapping), "Refuse to close a document outside this QA session")
                window.buttons["_XCUI:CloseWindow"].click()
            }
            app.typeKey("q", modifierFlags: .command)
            wait(10) { self.app.state == .notRunning }
        }
        finder.activate()
        let previousPath = finder.windows.textFields["PathTextField"].firstMatch
        if previousPath.exists {
            XCTAssertTrue((previousPath.value as? String ?? "").hasPrefix(fixtures.path), "Refuse to dismiss an unrelated Finder path panel")
            finder.typeKey(.escape, modifierFlags: [])
        }
        finder.typeKey("n", modifierFlags: .command)
        select(folder, file: "01 Hồ sơ A.pdf"); try openSelection("finder-cold")
        XCTAssertTrue(tab("01").exists)
        print("COLD NATIVE WINDOWS: \(app.windows.allElementsBoundByIndex.map { $0.identifier + " / " + $0.title + " / hittable=" + String($0.isHittable) + " / frame=" + String(describing: $0.frame) })")
        wait(8) { self.app.windows.count == 1 }
        try capture("finder-cold-settled")
        app.windows.firstMatch.buttons["_XCUI:CloseWindow"].click()
        wait(5) { self.app.windows.count == 0 }
        select(folder, file: "02 Hồ sơ B.pdf"); try openSelection("finder-no-window")
        XCTAssertTrue(tab("02").exists); XCTAssertEqual(app.windows.count, 1)
        let page = app.windows.textFields.matching(NSPredicate(format: "placeholderValue == %@", "Trang")).firstMatch
        let pageFlag=exports.appendingPathComponent("page-\(UUID().uuidString).json")
        let request=try JSONSerialization.data(withJSONObject:["flag":pageFlag.path,"prefix":"02 "])
        print("NATIVE PAGE SETUP: " + String(decoding:request,as:UTF8.self))
        wait(15){FileManager.default.fileExists(atPath:pageFlag.path)}
        let proof=try JSONSerialization.jsonObject(with:Data(contentsOf:pageFlag)) as! [String:Any]
        XCTAssertEqual(proof["passed"] as? Bool,true)
        XCTAssertEqual(page.value as? String,"4","Confirm model page before hiding and reopening")
        app.typeKey("h", modifierFlags: .command)
        select(folder, file: "03 Biên bản làm việc.pdf"); try openSelection("finder-hidden")
        XCTAssertTrue(tab("03").exists)
        app.windows.firstMatch.buttons["_XCUI:MinimizeWindow"].click()
        select(folder, file: "04 Kết luận kiểm tra.pdf"); try openSelection("finder-minimized")
        XCTAssertTrue(tab("04").exists); XCTAssertTrue(app.windows.firstMatch.isHittable)
        select(folder, file: "02 Hồ sơ B.pdf"); try openSelection("finder-reuse-page")
        XCTAssertEqual(page.value as? String, "4"); XCTAssertEqual(app.windows.count, 1)
        XCTAssertEqual(app.windows.toolbars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Đóng ")).count, 3)
        let multi = fixtures.appendingPathComponent("multi41")
        select(multi); finder.typeKey("a", modifierFlags: .command); try openSelection("finder-two-files")
        XCTAssertTrue(tab("Multi-A").exists); XCTAssertTrue(tab("Multi-B").exists)
        XCTAssertEqual(app.windows.count, 1)
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.windows.buttons["Mở PDF…"].waitForExistence(timeout: 8))
        open(fixtures.appendingPathComponent("tabs/06 Phụ lục bổ sung.pdf"))
        XCTAssertEqual(app.windows.count, 2)
        select(folder, file: "02 Hồ sơ B.pdf"); try openSelection("finder-existing-other-window")
        let owner = app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", "02 ")).firstMatch
        XCTAssertTrue(owner.exists); XCTAssertTrue(owner.isHittable)
        XCTAssertEqual(owner.title.precomposedStringWithCanonicalMapping, "02 Hồ sơ B.pdf")
        XCTAssertEqual(owner.textFields.matching(NSPredicate(format: "placeholderValue == %@", "Trang")).firstMatch.value as? String, "4")
        XCTAssertEqual(owner.toolbars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Đóng ")).count, 5)
        let second = app.windows.matching(NSPredicate(format: "title BEGINSWITH %@", "06 ")).firstMatch
        XCTAssertTrue(second.exists)
        // Native AX may omit toolbar children of a fully covered window.
        // Focus the owning window through macOS before inspecting its controls.
        let windowMenu = app.menuBars.menuBarItems["Window"].exists ? "Window" : "Cửa sổ"
        app.menuBars.menuBarItems[windowMenu].click()
        let secondEntry = app.menuBars.menuBarItems[windowMenu].menus.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "06 ")).firstMatch
        XCTAssertTrue(secondEntry.waitForExistence(timeout: 5)); secondEntry.click()
        wait(5) { second.isHittable }
        XCTAssertEqual(second.toolbars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Đóng ")).count, 1)
        XCTAssertEqual(second.textFields.matching(NSPredicate(format: "placeholderValue == %@", "Trang")).firstMatch.value as? String, "1")
        try capture("second-window-independent-toolbar")
        second.buttons["_XCUI:CloseWindow"].click()
        finder.activate(); finder.typeKey("w", modifierFlags: .command)
        app.activate()
    }

    func test95InstalledAboutAndNormalQuit() throws {
        guard ProcessInfo.processInfo.environment["VIOPDF_NATIVE_APP"] == "/Applications/VioPDF.app" else {
            throw XCTSkip("About/quit confirmation runs against installed build")
        }
        app.activate(); app.typeKey(.escape, modifierFlags: [])
        let expectedVersion="1.0 (\(ProcessInfo.processInfo.environment["VIOPDF_NATIVE_BUILD"] ?? "41"))"
        let version = app.dialogs.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR title CONTAINS %@ OR label CONTAINS %@", expectedVersion, expectedVersion, expectedVersion)).firstMatch
        for _ in 0..<2 {
            if version.exists { break }
            app.menuBars.menuBarItems["VioPDF"].click()
            let about = app.menuBars.menuBarItems["VioPDF"].menus.menuItems.matching(NSPredicate(format: "title CONTAINS[c] %@ OR title CONTAINS[c] %@", "About VioPDF", "Về VioPDF")).firstMatch
            XCTAssertTrue(about.waitForExistence(timeout: 5)); wait(5) { about.isHittable }; about.click()
            if version.waitForExistence(timeout: 3) { break }
            app.typeKey(.escape, modifierFlags: [])
        }
        try capture("installed-about-before-version-query")
        XCTAssertTrue(version.waitForExistence(timeout: 5)); try capture("installed-about-41")
        app.typeKey("q", modifierFlags: .command)
        wait(10) { self.app.state == .notRunning }
        print("INSTALLED APP QUIT CONFIRMED WITHOUT AX INSPECTION")
    }
}
