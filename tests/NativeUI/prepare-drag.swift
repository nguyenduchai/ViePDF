import AppKit
import ApplicationServices
import Foundation

let bundle = CommandLine.arguments[1]
guard ["com.local.mopdf", "com.local.mopdf.settings43.review","com.local.mopdf.tabs41.review", "com.local.mopdf.tabs42.review"].contains(bundle), AXIsProcessTrusted(),
      let target = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { fatalError("Expected VioPDF QA session") }
let app = AXUIElementCreateApplication(target.processIdentifier)
func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?; guard AXUIElementCopyAttributeValue(e, key as CFString, &value) == .success else { return nil }; return value
}
func text(_ e: AXUIElement, _ key: String) -> String { attr(e, key) as? String ?? "" }
func find(_ predicate: (AXUIElement) -> Bool) -> AXUIElement? {
    var queue = attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
    while !queue.isEmpty {
        let e = queue.removeFirst(); if predicate(e) { return e }
        if text(e, kAXRoleAttribute) != kAXScrollAreaRole { queue += attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    }
    return nil
}
target.activate(options: [.activateAllWindows])
AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
RunLoop.current.run(until: Date().addingTimeInterval(0.5))
let deadline = Date().addingTimeInterval(15)
while find({ text($0, kAXRoleAttribute) == kAXButtonRole && text($0, kAXDescriptionAttribute).hasPrefix("06 ") }) == nil && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier,
      let tab = find({ text($0, kAXRoleAttribute) == kAXButtonRole && [text($0, kAXDescriptionAttribute), text($0, kAXTitleAttribute)].contains(where: { $0.hasPrefix("06 ") }) }) else { fatalError("Expected fixture 06") }
AXUIElementPerformAction(tab, kAXPressAction as CFString)
RunLoop.current.run(until: Date().addingTimeInterval(0.5))
guard let field = find({ text($0, kAXPlaceholderValueAttribute) == "Trang" }) else { fatalError("Expected page field") }
let previous = text(field, kAXValueAttribute)
let focus = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        event.flags = flags; event.post(tap: .cghidEventTap)
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    }
}
// SwiftUI's formatter binding must receive editing events, not just AXValue.
key(0, .maskCommand); key(21); key(36)
RunLoop.current.run(until: Date().addingTimeInterval(1))
// Recreate the view by changing tabs: an unsubmitted field value cannot pass.
guard let other = find({ text($0, kAXRoleAttribute) == kAXButtonRole && [text($0, kAXDescriptionAttribute), text($0, kAXTitleAttribute)].contains(where: { $0.hasPrefix("05 ") }) }) else { fatalError("Expected fixture 05") }
AXUIElementPerformAction(other, kAXPressAction as CFString)
RunLoop.current.run(until: Date().addingTimeInterval(0.3))
let restoredTab = find({ text($0, kAXRoleAttribute) == kAXButtonRole && [text($0, kAXDescriptionAttribute), text($0, kAXTitleAttribute)].contains(where: { $0.hasPrefix("06 ") }) })!
let switchBack = AXUIElementPerformAction(restoredTab, kAXPressAction as CFString)
RunLoop.current.run(until: Date().addingTimeInterval(0.5))
let actual = find({ text($0, kAXPlaceholderValueAttribute) == "Trang" }).map { text($0, kAXValueAttribute) } ?? ""
let title = (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.first.map { text($0, kAXTitleAttribute) } ?? ""
let selected = find({ text($0, kAXRoleAttribute) == kAXButtonRole && text($0, kAXDescriptionAttribute).hasPrefix("06 ") }).flatMap { attr($0, kAXSelectedAttribute) as? NSNumber }?.boolValue == true
let passed = focus == .success && switchBack == .success && selected && actual == "4"
print(String(data: try JSONSerialization.data(withJSONObject: ["passed": passed, "previousPage": previous, "page": actual, "title": title, "switchBack": switchBack.rawValue, "method": "AX focus plus native Command-A, 4, Return; change tab away/back; XCTest verifies before mouse drag"]), encoding: .utf8)!)
exit(passed ? 0 : 1)
