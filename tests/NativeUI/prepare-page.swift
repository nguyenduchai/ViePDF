import AppKit
import ApplicationServices
import Foundation
let bundle=CommandLine.arguments[1],prefix=CommandLine.arguments[2]
guard ["com.local.mopdf","com.local.mopdf.tabs42.review","com.local.mopdf.settings43.review","com.local.mopdf.tabs41.review"].contains(bundle),["01 ","02 "].contains(prefix),AXIsProcessTrusted(),let target=NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first else{fatalError("Expected authorized fixture session")}
let app=AXUIElementCreateApplication(target.processIdentifier)
AXUIElementSetMessagingTimeout(app,2)
func attr(_ e:AXUIElement,_ key:String)->CFTypeRef?{var v:CFTypeRef?;guard AXUIElementCopyAttributeValue(e,key as CFString,&v) == .success else{return nil};return v}
func text(_ e:AXUIElement,_ key:String)->String{attr(e,key) as? String ?? ""}
func find(_ predicate:(AXUIElement)->Bool)->AXUIElement?{
 var queue=attr(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
 while !queue.isEmpty{let e=queue.removeFirst();if predicate(e){return e};if text(e,kAXRoleAttribute) != kAXScrollAreaRole{queue += attr(e,kAXChildrenAttribute) as? [AXUIElement] ?? []}}
 return nil
}
func page()->String{find{text($0,kAXPlaceholderValueAttribute)=="Trang"}.map{text($0,kAXValueAttribute)} ?? ""}
func key(_ code:CGKeyCode,_ flags:CGEventFlags=[]){for down in [true,false]{let event=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)!;event.flags=flags;event.post(tap:.cghidEventTap);RunLoop.current.run(until:Date().addingTimeInterval(0.12))}}
target.activate(options:[.activateAllWindows]);AXUIElementSetAttributeValue(app,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
let focusDeadline=Date().addingTimeInterval(5)
func ready()->Bool {
 NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier && (find({text($0,kAXRoleAttribute)==kAXButtonRole && text($0,kAXDescriptionAttribute).hasPrefix(prefix) && ((attr($0,kAXSelectedAttribute) as? NSNumber)?.boolValue == true || text($0,kAXIdentifierAttribute) == "workspace.title")}) != nil
  // One open document has no tab bar; the native window title names it (build 55).
  || find({text($0,kAXRoleAttribute)==kAXWindowRole && text($0,kAXTitleAttribute).hasPrefix(prefix)}) != nil)
}
while !ready() && Date()<focusDeadline {RunLoop.current.run(until:Date().addingTimeInterval(0.1))}
guard ready() else{fatalError("Expected selected fixture tab")}
var trace:[[String:Any]]=[],passed=false
for attempt in 1...3 {
 guard let field=find({text($0,kAXPlaceholderValueAttribute)=="Trang"}) else{break}
 AXUIElementSetAttributeValue(field,kAXFocusedAttribute as CFString,kCFBooleanTrue)
 key(0,.maskCommand);key(21);key(36)
 RunLoop.current.run(until:Date().addingTimeInterval(0.35))
 let entered=page()
 guard let next=find({text($0,kAXRoleAttribute)==kAXButtonRole && text($0,kAXDescriptionAttribute)=="Trang sau"}) else{break}
 AXUIElementPerformAction(next,kAXPressAction as CFString)
 RunLoop.current.run(until:Date().addingTimeInterval(0.35))
 let afterNext=page()
 guard let previous=find({text($0,kAXRoleAttribute)==kAXButtonRole && text($0,kAXDescriptionAttribute)=="Trang trước"}) else{break}
 AXUIElementPerformAction(previous,kAXPressAction as CFString)
 RunLoop.current.run(until:Date().addingTimeInterval(0.35))
 let afterPrevious=page()
 passed=entered=="4" && afterNext=="5" && afterPrevious=="4"
 trace.append(["attempt":attempt,"entered":entered,"afterNext":afterNext,"afterPrevious":afterPrevious,"passed":passed])
 if passed{break}
}
print(String(data:try JSONSerialization.data(withJSONObject:["passed":passed,"page":page(),"fixturePrefix":prefix,"trace":trace,"method":"Native editing events; navigate 4 to 5 to 4 to prove model commit before Finder routing"]),encoding:.utf8)!);exit(passed ? 0:1)
