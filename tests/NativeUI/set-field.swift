import AppKit
import ApplicationServices
import Foundation
let args=CommandLine.arguments
let allowed=["com.local.mopdf.settings43.review","com.local.mopdf.tabs41.review","com.local.mopdf","com.apple.finder"]
guard args.count==3,AXIsProcessTrusted(),let front=NSWorkspace.shared.frontmostApplication,allowed.contains(front.bundleIdentifier ?? "") else {exit(2)}
func value(_ e:AXUIElement,_ key:String)->CFTypeRef? {var v:CFTypeRef?;guard AXUIElementCopyAttributeValue(e,key as CFString,&v) == .success else{return nil};return v}
let app=AXUIElementCreateApplication(front.processIdentifier)
var candidates:[AXUIElement]=[]
if let raw=value(app,kAXFocusedUIElementAttribute),CFGetTypeID(raw)==AXUIElementGetTypeID() {candidates.append(raw as! AXUIElement)}
var queue=(value(app,kAXWindowsAttribute) as? [AXUIElement]) ?? []
while !queue.isEmpty {
 let node=queue.removeFirst()
 if value(node,kAXIdentifierAttribute) as? String == args[1] {candidates.append(node)}
 if value(node,kAXRoleAttribute) as? String != kAXScrollAreaRole {queue += value(node,kAXChildrenAttribute) as? [AXUIElement] ?? []}
}
guard let field=candidates.first(where:{value($0,kAXIdentifierAttribute) as? String==args[1]}) else{print("Field not found in \(front.bundleIdentifier ?? "")");exit(3)}
let identifier=value(field,kAXIdentifierAttribute) as? String ?? ""
guard ["PathTextField","saveAsNameTextField"].contains(identifier) else{exit(4)}
let status=AXUIElementSetAttributeValue(field,kAXValueAttribute as CFString,args[2] as CFString)
let actual=value(field,kAXValueAttribute) as? String ?? ""
print(String(data:try JSONSerialization.data(withJSONObject:["passed":status == .success && actual==args[2],"identifier":identifier,"actual":actual]),encoding:.utf8)!)
exit(status == .success && actual==args[2] ? 0:5)
