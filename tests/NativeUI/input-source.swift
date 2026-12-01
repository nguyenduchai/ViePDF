import Carbon
import Foundation
func string(_ source:TISInputSource,_ key:CFString)->String {
 guard let p=TISGetInputSourceProperty(source,key) else{return ""}
 return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
}
let args=CommandLine.arguments
if args.count>1 && args[1]=="--list" {
 guard let listing=TISCreateInputSourceList(nil,true)?.takeRetainedValue() as? [TISInputSource] else { print("UNAVAILABLE"); exit(2) }
 for source in listing {
  let id=string(source,kTISPropertyInputSourceID)
  if id.lowercased().contains("viet") || id.contains("ABC") || id.lowercased().contains("telex") {print(id+" | "+string(source,kTISPropertyLocalizedName))}
 }
} else if args.count==1 {
 let source=TISCopyCurrentKeyboardInputSource().takeRetainedValue()
 print(string(source,kTISPropertyInputSourceID))
} else {
 let all=TISCreateInputSourceList(nil,true)?.takeRetainedValue() as? [TISInputSource] ?? []
 guard let source=all.first(where:{string($0,kTISPropertyInputSourceID)==args[1]}) else{exit(2)}
 print("Selecting: "+string(source,kTISPropertyInputSourceID))
 let result=TISSelectInputSource(source); print(result); exit(result==0 ? 0:3)
}
