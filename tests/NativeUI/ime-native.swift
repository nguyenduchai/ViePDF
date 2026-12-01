import AppKit
import ApplicationServices
import Carbon
import Foundation
let expected="com.local.mopdf.tabs41.review"
if let target=NSRunningApplication.runningApplications(withBundleIdentifier:expected).first {
 target.activate(options:[.activateAllWindows])
 if AXIsProcessTrusted() { AXUIElementSetAttributeValue(AXUIElementCreateApplication(target.processIdentifier),kAXFrontmostAttribute as CFString,kCFBooleanTrue) }
}
let focusDeadline=Date().addingTimeInterval(5)
while NSWorkspace.shared.frontmostApplication?.bundleIdentifier != expected && Date()<focusDeadline {RunLoop.current.run(until:Date().addingTimeInterval(0.1))}
guard AXIsProcessTrusted(),CGPreflightPostEventAccess(),let running=NSWorkspace.shared.frontmostApplication,running.bundleIdentifier==expected else{
 let diagnostic:[String:Any]=["passed":false,"accessibilityTrusted":AXIsProcessTrusted(),"eventPostAccess":CGPreflightPostEventAccess(),"reviewIsFrontmost":NSWorkspace.shared.frontmostApplication?.bundleIdentifier==expected,"reason":"Native QA preconditions not ready; no typing performed"]
 print(String(data:try JSONSerialization.data(withJSONObject:diagnostic,options:[.prettyPrinted,.sortedKeys]),encoding:.utf8)!);exit(2)
}
func attr(_ e:AXUIElement,_ k:String)->CFTypeRef?{var v:CFTypeRef?;guard AXUIElementCopyAttributeValue(e,k as CFString,&v) == .success else{return nil};return v}
func str(_ e:AXUIElement,_ k:String)->String{attr(e,k) as? String ?? ""}
func sid(_ source:TISInputSource)->String{Unmanaged<CFString>.fromOpaque(TISGetInputSourceProperty(source,kTISPropertyInputSourceID)).takeUnretainedValue() as String}
func current()->String{sid(TISCopyCurrentKeyboardInputSource().takeRetainedValue())}
let app=AXUIElementCreateApplication(running.processIdentifier)
func find(_ predicate:(AXUIElement)->Bool)->AXUIElement? {
 var q=attr(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
 while !q.isEmpty {let n=q.removeFirst();if predicate(n){return n};if str(n,kAXRoleAttribute) != kAXScrollAreaRole{q += attr(n,kAXChildrenAttribute) as? [AXUIElement] ?? []}}
 return nil
}
func search()->AXUIElement? {find{str($0,kAXPlaceholderValueAttribute)=="Tìm trong PDF"}}
func tab(_ prefix:String)->AXUIElement? {find{str($0,kAXRoleAttribute)==kAXButtonRole && [str($0,kAXDescriptionAttribute),str($0,kAXTitleAttribute)].contains(where:{$0.hasPrefix(prefix)})}}
func selected(_ prefix:String)->Bool {tab(prefix).flatMap{attr($0,kAXSelectedAttribute) as? NSNumber}?.boolValue == true}
guard let initial=tab("02 ") else {fatalError("Expected fixture 02")}
AXUIElementPerformAction(initial,kAXPressAction as CFString)
RunLoop.current.run(until:Date().addingTimeInterval(0.4))
if search()==nil {
 for down in [true,false] {let e=CGEvent(keyboardEventSource:nil,virtualKey:3,keyDown:down)!;e.flags = .maskCommand;e.post(tap:.cghidEventTap);RunLoop.current.run(until:Date().addingTimeInterval(0.15))}
 RunLoop.current.run(until:Date().addingTimeInterval(0.4))
}
guard let field=search() else{fatalError("No search field")}
let windows=attr(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
guard windows.count==1,
      ["01 ","02 "].allSatisfy({ prefix in find{str($0,kAXRoleAttribute)==kAXButtonRole && [str($0,kAXDescriptionAttribute),str($0,kAXTitleAttribute)].contains(where:{$0.hasPrefix(prefix)})} != nil }) else {fatalError("Expected both fixture tabs in one review window")}
AXUIElementSetAttributeValue(field,kAXFocusedAttribute as CFString,kCFBooleanTrue)
AXUIElementSetAttributeValue(field,kAXValueAttribute as CFString,"" as CFString)
let original=TISCopyCurrentKeyboardInputSource().takeRetainedValue()
let sources=TISCreateInputSourceList(nil,true).takeRetainedValue() as! [TISInputSource]
let telex=sources.first{sid($0)=="com.apple.inputmethod.VietnameseIM.VietnameseTelex"}!
// Re-enter the actual text client after changing input methods. SwiftUI's
// AX focus alone can leave an older field editor/input context active.
func click(_ element:AXUIElement) {
 guard let p=attr(element,kAXPositionAttribute),let s=attr(element,kAXSizeAttribute),CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID() else{return}
 var point=CGPoint.zero,size=CGSize.zero
 AXValueGetValue(p as! AXValue,.cgPoint,&point);AXValueGetValue(s as! AXValue,.cgSize,&size)
 point.x += size.width*0.5;point.y += size.height*0.5
 for type in [CGEventType.leftMouseDown,.leftMouseUp] {let event=CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:.left)!;event.flags=[];event.post(tap:.cghidEventTap);RunLoop.current.run(until:Date().addingTimeInterval(0.15))}
}
click(field)
func key(_ code:CGKeyCode,_ flags:CGEventFlags=[]) {
 for down in [true,false] {let event=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)!;event.flags=flags;event.post(tap:.cghidEventTap);RunLoop.current.run(until:Date().addingTimeInterval(0.12))}
}
key(0,.maskCommand);key(51)
// macOS can restore a per-document input source when the field receives focus.
// Select Telex only after that real focus transition has completed.
let selection=TISSelectInputSource(telex)
RunLoop.current.run(until:Date().addingTimeInterval(1))
let before=current()
let map:[Character:CGKeyCode]=["t":17,"i":34,"e":14,"n":45,"g":5,"s":1," ":49,"v":9,"j":38]
for letter in "tieengs Vieetj" {
 for down in [true,false] {let event=CGEvent(keyboardEventSource:nil,virtualKey:map[Character(String(letter).lowercased())]!,keyDown:down)!;event.flags=letter.isUppercase ? .maskShift:[];event.post(tap:.cghidEventTap);RunLoop.current.run(until:Date().addingTimeInterval(0.12))}
}
RunLoop.current.run(until:Date().addingTimeInterval(0.4))
let entered=str(field,kAXValueAttribute).precomposedStringWithCanonicalMapping,afterTyping=current()
var switches:[[String:Any]]=[]
for prefix in ["01 ","02 "] {
 let target=tab(prefix)
 if let target {click(target)}
 let deadline=Date().addingTimeInterval(2)
 while !selected(prefix) && Date()<deadline {RunLoop.current.run(until:Date().addingTimeInterval(0.1))}
 let title=(attr(app,kAXWindowsAttribute) as? [AXUIElement])?.first.map{str($0,kAXTitleAttribute)} ?? ""
 switches.append(["target":prefix,"windowTitle":title,"passed":target != nil && selected(prefix)])
}
let retained=search().map{str($0,kAXValueAttribute).precomposedStringWithCanonicalMapping} ?? ""
let restored=TISSelectInputSource(original);RunLoop.current.run(until:Date().addingTimeInterval(0.3))
let passed=entered=="tiếng Việt" && retained==entered && selection==0 && restored==0 && current()==sid(original) && switches.allSatisfy{$0["passed"] as? Bool == true}
let result:[String:Any]=["passed":passed,"inputBefore":sid(original),"inputAtTyping":before,"inputAfterTyping":afterTyping,"inputRestored":current(),"entered":entered,"retainedAfterSwitch":retained,"switches":switches,"windowCount":windows.count,"method":"Native virtual keycodes outside XCTest keyboard configuration"]
print(String(data:try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]),encoding:.utf8)!);exit(passed ? 0:1)
