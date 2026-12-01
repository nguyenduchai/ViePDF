import AppKit
import ApplicationServices
import Foundation
let args=CommandLine.arguments,bundle=args[1],action=args[2]
guard ["com.local.mopdf","com.local.mopdf.settings43.review","com.local.mopdf.tabs41.review","com.local.mopdf.tabs42.review"].contains(bundle),AXIsProcessTrusted(),let target=NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first else{fatalError("Expected QA app")}
let app=AXUIElementCreateApplication(target.processIdentifier)
AXUIElementSetMessagingTimeout(app,2)
func attr(_ e:AXUIElement,_ key:String)->CFTypeRef?{var v:CFTypeRef?;guard AXUIElementCopyAttributeValue(e,key as CFString,&v) == .success else{return nil};return v}
guard let windows=attr(app,kAXWindowsAttribute) as? [AXUIElement],windows.count==1 else{fatalError("Expected one fixture window")}
let window=windows[0]
target.activate(options:[.activateAllWindows]);AXUIElementSetAttributeValue(app,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
RunLoop.current.run(until:Date().addingTimeInterval(0.3))
guard NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier else{fatalError("QA must own focus")}
var passed=false
if action=="resize" {
 var size=CGSize(width:Double(args[3])!,height:Double(args[4])!),point=CGPoint(x:30,y:70)
 guard size.width>=900 && size.width<=1800 && size.height>=600 && size.height<=1000 else{fatalError("Fixture size outside bounds")}
 let position=AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,AXValueCreate(.cgPoint,&point)!)
 let changed=AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,AXValueCreate(.cgSize,&size)!)
 RunLoop.current.run(until:Date().addingTimeInterval(0.8));passed=position == .success && changed == .success
} else if action=="fullscreen" {
 let previous=attr(window,"AXFullScreen") as? Bool ?? false
 let changed=AXUIElementSetAttributeValue(window,"AXFullScreen" as CFString,(!previous ? kCFBooleanTrue : kCFBooleanFalse))
 if changed != .success,let raw=attr(window,kAXFullScreenButtonAttribute),CFGetTypeID(raw)==AXUIElementGetTypeID() {AXUIElementPerformAction(raw as! AXUIElement,kAXPressAction as CFString)}
 func fullscreen()->Bool {
  if let current=attr(app,kAXMainWindowAttribute),CFGetTypeID(current)==AXUIElementGetTypeID(){return attr(current as! AXUIElement,"AXFullScreen") as? Bool ?? previous}
  let current=(attr(app,kAXWindowsAttribute) as? [AXUIElement])?.first ?? window;return attr(current,"AXFullScreen") as? Bool ?? previous
 }
 let deadline=Date().addingTimeInterval(8)
 var stableSince:Date?
 while Date()<deadline {
  if fullscreen() != previous {if let since=stableSince,Date().timeIntervalSince(since)>=0.6{break};if stableSince==nil{stableSince=Date()}}
  else{stableSince=nil}
  RunLoop.current.run(until:Date().addingTimeInterval(0.1))
 }
 passed=fullscreen() != previous && stableSince != nil
 RunLoop.current.run(until:Date().addingTimeInterval(0.5))
}
print(String(data:try JSONSerialization.data(withJSONObject:["passed":passed,"action":action,"pid":target.processIdentifier,"fullscreen":attr(window,"AXFullScreen") as? Bool ?? false]),encoding:.utf8)!);exit(passed ? 0:1)
