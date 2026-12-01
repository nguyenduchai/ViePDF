import Cocoa
import ApplicationServices

// A disposable review app only. Read process/WindowServer state before AX so
// accessibility cannot supply the activation that the file launch must cause.
let bundle = "com.local.mopdf.tabs41.review"
let appURL = URL(fileURLWithPath: "/Users/admin/Library/Developer/VioPDFBuilds/tabs41-review.app")
let pdf = URL(fileURLWithPath: "/Users/admin/Library/VQA41/fixtures/tabs/01 Hồ sơ A.pdf")
precondition(NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty)
var results: [[String: Any]] = []
func pump(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
for iteration in 1...3 {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    config.arguments = ["-ApplePersistenceIgnoreState", "YES", "-NSQuitAlwaysKeepsWindows", "NO"]
    var launched: NSRunningApplication?
    var failure: Error?
    NSWorkspace.shared.open([pdf], withApplicationAt: appURL, configuration: config) { app, error in
        launched = app; failure = error
    }
    let deadline = Date().addingTimeInterval(12)
    while launched == nil && failure == nil && Date() < deadline { pump(0.05) }
    precondition(failure == nil && launched != nil)
    let app = launched!
    pump(1)
    let activeBeforeAX = app.isActive
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
    let documents = windows.filter { window in
        guard window[kCGWindowOwnerPID as String] as? Int == Int(app.processIdentifier),
              window[kCGWindowLayer as String] as? Int == 0,
              let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let height = bounds["Height"] as? Double else { return false }
        return height >= 500
    }
    let element = AXUIElementCreateApplication(app.processIdentifier)
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
    let axWindows = value as? [AXUIElement] ?? []
    let titles: [String] = axWindows.compactMap { window in
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
        return title as? String
    }
    let passed = activeBeforeAX && documents.count == 1 && titles.count == 1 && titles.first?.precomposedStringWithCanonicalMapping == pdf.lastPathComponent
    results.append(["kind": "cold", "iteration": iteration, "pid": app.processIdentifier, "foregroundBeforeAX": activeBeforeAX, "onscreenDocumentWindows": documents.count, "axWindowTitles": titles, "passed": passed])
    if passed, let window = axWindows.first {
        var closeValue: CFTypeRef?
        precondition(AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &closeValue) == .success)
        precondition(AXUIElementPerformAction(closeValue as! AXUIElement, kAXPressAction as CFString) == .success)
        pump(0.5)
        precondition(!app.isTerminated)
        var closedValue: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &closedValue)
        precondition((closedValue as? [AXUIElement] ?? []).isEmpty)
        launched = nil
        NSWorkspace.shared.open([pdf], withApplicationAt: appURL, configuration: config) { reopened, error in
            launched = reopened; failure = error
        }
        let reopenDeadline = Date().addingTimeInterval(10)
        while launched == nil && failure == nil && Date() < reopenDeadline { pump(0.05) }
        precondition(failure == nil && launched?.processIdentifier == app.processIdentifier)
        pump(1)
        let foreground = app.isActive
        let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
        let count = visible.filter {
            $0[kCGWindowOwnerPID as String] as? Int == Int(app.processIdentifier) &&
            $0[kCGWindowLayer as String] as? Int == 0 &&
            (($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0) >= 500
        }.count
        var reopenedValue: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &reopenedValue)
        let reopenedWindows = reopenedValue as? [AXUIElement] ?? []
        let valid = foreground && count == 1 && reopenedWindows.count == 1
        results.append(["kind": "no-window", "iteration": iteration, "pid": app.processIdentifier, "foregroundBeforeAX": foreground, "onscreenDocumentWindows": count, "axWindowCount": reopenedWindows.count, "passed": valid])
    }
    precondition(app.terminate())
    let quitDeadline = Date().addingTimeInterval(10)
    while !app.isTerminated && Date() < quitDeadline { pump(0.05) }
    precondition(app.isTerminated)
    if !passed { break }
}
let payload: [String: Any] = ["passed": results.count == 6 && results.allSatisfy { $0["passed"] as? Bool == true }, "runs": results]
let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
exit(payload["passed"] as? Bool == true ? 0 : 1)
