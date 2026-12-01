import AppKit
import ApplicationServices
import Foundation
let allowed=["com.local.mopdf.tabs41.review","com.local.mopdf"]
guard CGPreflightPostEventAccess(),let app=NSWorkspace.shared.frontmostApplication,allowed.contains(app.bundleIdentifier ?? "") else {exit(2)}
let map:[Character:CGKeyCode]=["t":17,"i":34,"e":14,"n":45,"g":5,"s":1," ":49,"v":9,"j":38]
for letter in "tieengs Vieetj" {
 let key=map[Character(String(letter).lowercased())]!
 for down in [true,false] {
  let event=CGEvent(keyboardEventSource:nil,virtualKey:key,keyDown:down)!
  event.flags=letter.isUppercase ? .maskShift:[]
  event.post(tap:.cghidEventTap);Thread.sleep(forTimeInterval:0.10)
 }
}
Thread.sleep(forTimeInterval:0.35)
print("Native virtual key sequence completed")
