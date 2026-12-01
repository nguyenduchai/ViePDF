import AppKit
import ApplicationServices
import Foundation

// Called by the authorized external runner, scoped to a known VioPDF QA bundle.
let bundle = CommandLine.arguments[1]
guard ["com.local.mopdf", "com.local.mopdf.settings43.review","com.local.mopdf.tabs41.review", "com.local.mopdf.tabs42.review"].contains(bundle),
      AXIsProcessTrusted(),
      let target = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else {
    fatalError("Expected an authorized VioPDF QA session")
}
let element = AXUIElementCreateApplication(target.processIdentifier)
target.activate(options: [.activateAllWindows])
AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
let deadline = Date().addingTimeInterval(5)
while NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
let passed = NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
print(String(data: try JSONSerialization.data(withJSONObject: ["passed": passed, "pid": target.processIdentifier]), encoding: .utf8)!)
exit(passed ? 0 : 1)
