import AppKit
import SwiftUI

enum AppPreferences {
    static let defaults: [String: any Sendable] = [
        "rememberLastPage": true, "autosave": true, "defaultZoom": 0,
        "nightMode": false, "displayMode": "single", "defaultQuality": "medium",
        "defaultImageFormat": "png", "defaultOCRLanguage": "vietnameseEnglish",
        "showDocSidebar": true, "appLanguage": "vi", "appAppearance": "system",
        "restoreTabs": true, "sidebarOnOpen": "remember",
        "rememberAnnotationTool": true, "defaultInkColor": "#E64048",
        "defaultInkWidth": 3.0, "defaultTextSize": 14.0, "exportDirectoryPolicy": "ask",
    ]
    static var keys: [String] { defaults.keys.sorted() }
    static func register(in store: UserDefaults = .standard) { store.register(defaults: defaults) }
    static func reset(in store: UserDefaults = .standard) {
        for key in keys { store.removeObject(forKey: key) }
        store.removeObject(forKey: "lastAnnotationTool")
        register(in: store)
    }
    static func number(_ key: String, range: ClosedRange<Double>, fallback: Double,
                       store: UserDefaults = .standard) -> Double {
        guard let value = store.object(forKey: key) as? NSNumber,
              value.doubleValue.isFinite, range.contains(value.doubleValue) else { return fallback }
        return value.doubleValue
    }
    static func inkColor(store: UserDefaults = .standard) -> NSColor {
        let hex = store.string(forKey: "defaultInkColor") ?? "#E64048"
        guard hex.count == 7, hex.first == "#", let value = UInt32(hex.dropFirst(), radix: 16) else { return .red }
        return NSColor(srgbRed: Double((value >> 16) & 255) / 255,
                       green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255, alpha: 1)
    }
    static func colorHex(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "#E64048" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
    @MainActor static func applyAppearance() {
        switch UserDefaults.standard.string(forKey: "appAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

/// Only a security-scoped bookmark is remembered. File panels still ask the
/// user to choose/approve the output URL, and source protection stays in force.
@MainActor
enum ExportDirectoryPreference {
    static func configure(_ panel: NSSavePanel) {
        guard UserDefaults.standard.string(forKey: "exportDirectoryPolicy") == "recent",
              let data = UserDefaults.standard.data(forKey: "lastExportDirectory") else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        panel.directoryURL = url
        if accessing { url.stopAccessingSecurityScopedResource() }
    }
    static func remember(_ file: URL) {
        guard UserDefaults.standard.string(forKey: "exportDirectoryPolicy") == "recent" else { return }
        let directory = file.deletingLastPathComponent()
        if let data = try? directory.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: "lastExportDirectory")
        }
    }
}
