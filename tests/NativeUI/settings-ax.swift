import AppKit
import ApplicationServices
import Foundation
let args = Array(CommandLine.arguments.dropFirst())
let bundle = args.first ?? ""
guard ["com.local.mopdf.settings43.review", "com.local.mopdf"].contains(bundle), AXIsProcessTrusted(), let target = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { fatalError("Expected authorized, running VioPDF QA app") }
let root = AXUIElementCreateApplication(target.processIdentifier)
func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e,k as CFString,&v) == .success ? v:nil }
func str(_ e: AXUIElement,_ k:String) -> String { guard let v=attr(e,k) else{return ""}; return String(describing:v) }
func children(_ e:AXUIElement)->[AXUIElement] { attr(e,kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func visible(_ e:AXUIElement)->Bool {guard let raw=attr(e,kAXSizeAttribute) else{return false};var size=CGSize.zero;AXValueGetValue(raw as! AXValue,.cgSize,&size);return size.width>0}
var flat:[AXUIElement]=[]
func dump(_ e:AXUIElement,_ depth:Int)->[String:Any] { let i=flat.count;flat.append(e);var d:[String:Any] = ["index":i,"role":str(e,kAXRoleAttribute)];for k in [kAXTitleAttribute,kAXDescriptionAttribute,kAXIdentifierAttribute,kAXValueAttribute,kAXEnabledAttribute,kAXPositionAttribute,kAXSizeAttribute] {let s=str(e,k);if !s.isEmpty {d[k]=s}};if depth<20 && str(e,kAXRoleAttribute) != "AXPage" {let c=children(e);if !c.isEmpty{d["children"]=c.map{dump($0,depth+1)}}};return d }
func output(_ object:Any){print(String(data:try! JSONSerialization.data(withJSONObject:object,options:[.prettyPrinted,.sortedKeys]),encoding:.utf8)!)}
func focus() {
 target.activate(options:[.activateAllWindows]);AXUIElementSetAttributeValue(root,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
 let deadline=Date().addingTimeInterval(4)
 while NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier && Date()<deadline {RunLoop.current.run(until:Date().addingTimeInterval(0.1))}
 guard NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier else{fatalError("VioPDF must own focus")}
}
if args.count>1 && args[1] != "dump" {focus()}
let tree=dump(root,0)
let command=args.count>1 ? args[1]:"dump"
if command == "dump" {output(tree);exit(0)}
if command == "focus" {target.activate(options:[.activateAllWindows]); AXUIElementSetAttributeValue(root,kAXFrontmostAttribute as CFString,kCFBooleanTrue);exit(0)}
if command == "quit" {target.terminate();exit(0)}
if command == "key" {
 target.activate(options:[.activateAllWindows]);let key=CGKeyCode(args[2])!;let f=CGEventFlags(rawValue:UInt64(args.count>3 ? args[3]:"0")!);for down in [true,false]{let event=CGEvent(keyboardEventSource:nil,virtualKey:key,keyDown:down)!;event.flags=f;event.post(tap:.cghidEventTap)};exit(0)
}
if command == "click" { let x=Double(args[2])!,y=Double(args[3])!;for type in [CGEventType.leftMouseDown,.leftMouseUp]{CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:CGPoint(x:x,y:y),mouseButton:.left)!.post(tap:.cghidEventTap)};exit(0) }
let selector=args[2]
let selected:AXUIElement? = selector.hasPrefix("#") ? flat.indices.contains(Int(selector.dropFirst()) ?? -1) ? flat[Int(selector.dropFirst())!]:nil : flat.first{str($0,kAXIdentifierAttribute)==selector || str($0,kAXTitleAttribute)==selector || str($0,kAXDescriptionAttribute)==selector}
guard let e=selected else {output(["error":"No matching element", "selector":selector]);exit(2)}
var owner=e
for _ in 0..<25 {
 if str(owner,kAXRoleAttribute)=="AXWindow" {break}
 guard let p=attr(owner,kAXParentAttribute),CFGetTypeID(p)==AXUIElementGetTypeID() else{break};owner=p as! AXUIElement
}
if str(owner,kAXRoleAttribute)=="AXWindow" {AXUIElementPerformAction(owner,kAXRaiseAction as CFString);AXUIElementSetAttributeValue(owner,kAXMainAttribute as CFString,kCFBooleanTrue);RunLoop.current.run(until:Date().addingTimeInterval(0.2))}
var code:AXError = .failure
switch command {case "choose":
 code=AXUIElementPerformAction(e,kAXPressAction as CFString)
 var option:AXUIElement?
 for attempt in 0..<40 {
  if attempt == 20 {code=AXUIElementPerformAction(e,kAXPressAction as CFString)}
  RunLoop.current.run(until:Date().addingTimeInterval(0.1));flat=[];_ = dump(e,0)
  option=flat.first(where:{str($0,kAXRoleAttribute)=="AXMenuItem" && str($0,kAXTitleAttribute)==args[3]})
  if option != nil {break}
 }
 guard let option else{output(["error":"Option missing","option":args[3],"popup":dump(e,0)]);exit(3)}
 code=AXUIElementPerformAction(option,kAXPressAction as CFString)
case "click-element":
 guard let p=attr(e,kAXPositionAttribute),let s=attr(e,kAXSizeAttribute) else{exit(3)}
 var point=CGPoint.zero,size=CGSize.zero;AXValueGetValue(p as! AXValue,.cgPoint,&point);AXValueGetValue(s as! AXValue,.cgSize,&size)
 for type in [CGEventType.leftMouseDown,.leftMouseUp]{CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:CGPoint(x:point.x+size.width/2,y:point.y+size.height/2),mouseButton:.left)!.post(tap:.cghidEventTap)};code = .success
case "resize":
 let width=Double(args[3])!,height=Double(args[4])!
 guard str(e,kAXRoleAttribute)=="AXWindow",(780...1100).contains(width),(652...900).contains(height) else{exit(3)}
 var size=CGSize(width:width,height:height);code=AXUIElementSetAttributeValue(e,kAXSizeAttribute as CFString,AXValueCreate(.cgSize,&size)!)
case "close-window":
 guard str(e,kAXRoleAttribute)=="AXWindow",let button=attr(e,kAXCloseButtonAttribute),CFGetTypeID(button)==AXUIElementGetTypeID() else{exit(3)}
 code=AXUIElementPerformAction(button as! AXUIElement,kAXPressAction as CFString)
case "press":code=AXUIElementPerformAction(e,kAXPressAction as CFString)
case "select-row":
 var row=e
 for _ in 0..<8 {
  if str(row,kAXRoleAttribute)=="AXRow" {break}
  guard let parent=attr(row,kAXParentAttribute),CFGetTypeID(parent)==AXUIElementGetTypeID() else{break};row=parent as! AXUIElement
 }
 code=AXUIElementSetAttributeValue(row,kAXSelectedAttribute as CFString,kCFBooleanTrue)
case "select":code=AXUIElementSetAttributeValue(e,kAXSelectedAttribute as CFString,kCFBooleanTrue)
case "set":code=AXUIElementSetAttributeValue(e,kAXValueAttribute as CFString,args[3] as CFString)
case "raise":code=AXUIElementPerformAction(e,kAXRaiseAction as CFString)
default:break}
output(["action":command,"selector":selector,"code":code.rawValue]);exit(code == .success ? 0:1)
