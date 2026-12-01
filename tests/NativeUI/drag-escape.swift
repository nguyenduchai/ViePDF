import AppKit
import ApplicationServices
import Foundation

let pid = pid_t(CommandLine.arguments[1])!
guard let running=NSRunningApplication(processIdentifier:pid), running.bundleIdentifier?.hasSuffix(".review")==true,
      AXIsProcessTrusted(), CGPreflightPostEventAccess() else { fatalError("Only an authorized, disposable review session is supported") }
func attribute(_ e:AXUIElement,_ key:String)->CFTypeRef? {
 var value:CFTypeRef?; guard AXUIElementCopyAttributeValue(e,key as CFString,&value) == .success else{return nil};return value
}
func children(_ e:AXUIElement)->[AXUIElement] { attribute(e,kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func text(_ e:AXUIElement,_ key:String)->String { attribute(e,key) as? String ?? "" }
func frame(_ e:AXUIElement)->CGRect? {
 guard let p=attribute(e,kAXPositionAttribute),let s=attribute(e,kAXSizeAttribute),CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID() else{return nil}
 var point=CGPoint.zero,size=CGSize.zero
 guard AXValueGetValue(p as! AXValue,.cgPoint,&point),AXValueGetValue(s as! AXValue,.cgSize,&size) else{return nil}
 return CGRect(origin:point,size:size)
}
let app=AXUIElementCreateApplication(pid)
running.activate(options:[.activateAllWindows])
AXUIElementSetAttributeValue(app,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
RunLoop.current.run(until:Date().addingTimeInterval(0.5))
guard NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else {fatalError("Review app must own the keyboard and mouse")}

guard let windows=attribute(app,kAXWindowsAttribute) as? [AXUIElement],let window=windows.first else {fatalError("No QA window")}
func tabButtons()->[(String,CGRect)] {
 var queue=[window],result:[(String,CGRect)]=[]
 while !queue.isEmpty {
  let e=queue.removeFirst(),role=text(e,kAXRoleAttribute)
  // The document's text nodes are irrelevant to the tab test.
  if role==kAXScrollAreaRole {continue}
  let label=[text(e,kAXTitleAttribute),text(e,kAXDescriptionAttribute),text(e,kAXHelpAttribute)].first{ $0.hasPrefix("01 ") || $0.hasPrefix("02 ") }
  // The toolbar title also names the active file; only tab-strip buttons count.
  if role==kAXButtonRole,text(e,kAXIdentifierAttribute) != "workspace.title",let label,let rect=frame(e),rect.width>20 {result.append((label,rect))}
  queue += children(e)
 }
 return result.sorted{$0.1.minX<$1.1.minX}
}
let before=tabButtons(); guard before.count==2,let source=before.first(where:{$0.0.hasPrefix("02 ")}),let target=before.first(where:{$0.0.hasPrefix("01 ")}) else{fatalError("Expected two QA tabs")}
let diagnostic=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/com.local.mopdf.tabs41.review/Data/Library/Caches/VioPDF-QA/external-open-\(pid).jsonl")
func events()->[[String:Any]] { ((try? String(contentsOf:diagnostic,encoding:.utf8)) ?? "").split(separator:"\n").compactMap{try? JSONSerialization.jsonObject(with:Data($0.utf8)) as? [String:Any]} }
let oldCount=events().count
let from=CGPoint(x:source.1.minX+source.1.width*0.25,y:source.1.midY),to=CGPoint(x:target.1.minX+target.1.width*0.2,y:target.1.midY)
func mouse(_ type:CGEventType,_ point:CGPoint) {
 let event=CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:.left)!
 event.setIntegerValueField(.mouseEventClickState,value:1);event.post(tap:.cghidEventTap);Thread.sleep(forTimeInterval:0.15)
}
mouse(.leftMouseDown,from)
for n in 1...8 {let f=CGFloat(n)/8;mouse(.leftMouseDragged,CGPoint(x:from.x+(to.x-from.x)*f,y:from.y+(to.y-from.y)*f))}
Thread.sleep(forTimeInterval:0.25)
for down in [true,false] {CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:down)!.post(tap:.cghidEventTap);Thread.sleep(forTimeInterval:0.15)}
mouse(.leftMouseUp,to);Thread.sleep(forTimeInterval:0.4)
let added=Array(events().dropFirst(oldCount)),after=tabButtons()
let passed=before.map{$0.0}==after.map{$0.0} && added.contains{$0["event"] as? String == "tab-drag-begin"} && added.contains{$0["event"] as? String == "tab-drag-cancel"} && !added.contains{$0["event"] as? String == "tab-drop"}
let result:[String:Any]=["passed":passed,"pid":pid,"before":before.map{$0.0},"after":after.map{$0.0},"newEvents":added]
let data=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]); print(String(decoding:data,as:UTF8.self));exit(passed ? 0:1)
