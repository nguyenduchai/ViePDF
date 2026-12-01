import Foundation
import Observation
import AppKit

extension Notification.Name {
    static let appLanguageDidChange = Notification.Name("VioPDF.appLanguageDidChange")
    static let annotationDefaultsDidChange = Notification.Name("VioPDF.annotationDefaultsDidChange")
}

/// Language changes are observable without recreating document workspaces.
/// Reads also occur in background PDF errors, so storage is protected by a lock.
final class AppLocalization: Observable, @unchecked Sendable {
    static let shared = AppLocalization()
    private let registrar = ObservationRegistrar()
    private let lock = NSLock()
    private var storedLanguage: String
    private let store: UserDefaults
    private let english: [String: String]

    init(store: UserDefaults = .standard, translations: [String: String]? = nil) {
        self.store = store
        storedLanguage = Self.validLanguage(store.string(forKey: "appLanguage") ?? "vi")
        if let translations { english = translations }
        else {
            let bundled = Bundle.main.url(forResource: "en", withExtension: "json", subdirectory: "Localization")
            #if DEBUG
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/Localization/en.json")
            let url: URL? = bundled ?? source
            #else
            let url = bundled
            #endif
            if let url, let data = try? Data(contentsOf: url),
               let values = try? JSONDecoder().decode([String: String].self, from: data) { english = values }
            else { english = [:] }
        }
    }
    var language: String {
        get {
            registrar.access(self, keyPath: \.language)
            lock.lock(); defer { lock.unlock() }; return storedLanguage
        }
        set {
            let value = Self.validLanguage(newValue)
            registrar.withMutation(of: self, keyPath: \.language) {
                lock.lock(); storedLanguage = value; lock.unlock()
                store.set(value, forKey: "appLanguage")
                if value == "system" { store.removeObject(forKey: "AppleLanguages") }
                else { store.set([value], forKey: "AppleLanguages") }
            }
            NotificationCenter.default.post(name: .appLanguageDidChange, object: nil)
        }
    }
    var localeIdentifier: String {
        let selected = language
        if selected != "system" { return selected }
        return Self.supportedLanguage(in: Locale.preferredLanguages)
    }
    static func supportedLanguage(in preferences: [String]) -> String {
        preferences.compactMap { tag -> String? in
            let code = tag.split(separator: "-").first.map(String.init) ?? tag
            return ["vi", "en"].contains(code) ? code : nil
        }.first ?? "en"
    }
    func text(_ key: String) -> String { localeIdentifier == "en" ? (english[key] ?? key) : key }
    static func validLanguage(_ value: String) -> String { ["vi", "en", "system"].contains(value) ? value : "vi" }
    var translationCount: Int { english.count }
}

/// Only known application menu labels are changed. Document names, recent-file
/// paths, shortcuts, targets and selectors are never rewritten.
@MainActor
enum NativeMenuLocalization {
    private static let titles: [String: String] = [
        "File": "Tệp", "Edit": "Sửa", "View": "Xem", "Window": "Cửa sổ", "Help": "Trợ giúp",
        "About ViePDF": "Về ViePDF", "Settings…": "Cài đặt…",
        "Services": "Dịch vụ", "Hide ViePDF": "Ẩn ViePDF", "Hide Others": "Ẩn ứng dụng khác",
        "Show All": "Hiện tất cả", "Quit ViePDF": "Thoát ViePDF",
        "Undo": "Hoàn tác", "Redo": "Làm lại", "Cut": "Cắt", "Copy": "Sao chép",
        "Paste": "Dán", "Paste and Match Style": "Dán và khớp kiểu", "Delete": "Xóa",
        "Select All": "Chọn tất cả", "Close Window": "Đóng cửa sổ", "Close": "Đóng",
        "Minimize": "Thu nhỏ", "Zoom": "Thu phóng", "Bring All to Front": "Đưa tất cả ra trước",
        "Enter Full Screen": "Vào toàn màn hình", "Exit Full Screen": "Thoát toàn màn hình",
        "Show Toolbar": "Hiện thanh công cụ", "Hide Toolbar": "Ẩn thanh công cụ",
        "Show Sidebar": "Hiện thanh bên", "Hide Sidebar": "Ẩn thanh bên",
        "Spelling and Grammar": "Chính tả và ngữ pháp", "Substitutions": "Thay thế",
        "Transformations": "Biến đổi", "Speech": "Đọc văn bản", "Start Speaking": "Bắt đầu đọc",
        "Stop Speaking": "Dừng đọc", "Emoji & Symbols": "Emoji & ký hiệu",
    ]
    static func apply() {
        guard let menu = NSApp.mainMenu else { return }
        let isEnglish = AppLocalization.shared.localeIdentifier == "en"
        func update(_ menu: NSMenu) {
            for item in menu.items where !item.isSeparatorItem {
                if item.title == "Preferences…" { item.title = "Settings…" }
                if let pair = titles.first(where: { $0.key == item.title || $0.value == item.title }) {
                    item.title = isEnglish ? pair.key : pair.value
                }
                if let submenu = item.submenu { update(submenu) }
            }
        }
        update(menu)
        tidySeparators(menu)
    }

    /// SwiftUI leaves separators around empty system groups (e.g. File after
    /// “Thư viện…”). Hide a separator that follows another visible separator,
    /// opens a menu or ends it. Items are only hidden, never removed.
    static func tidySeparators(_ menu: NSMenu) {
        var previousWasSeparator = true
        var lastShown: NSMenuItem?
        for item in menu.items {
            if item.isSeparatorItem {
                item.isHidden = previousWasSeparator
                if !item.isHidden { previousWasSeparator = true; lastShown = item }
            } else {
                if let submenu = item.submenu { tidySeparators(submenu) }
                if !item.isHidden { previousWasSeparator = false; lastShown = item }
            }
        }
        if let lastShown, lastShown.isSeparatorItem { lastShown.isHidden = true }
    }
}

func L(_ key: String, _ arguments: CVarArg...) -> String {
    let language = AppLocalization.shared
    let format = language.text(key)
    guard !arguments.isEmpty else { return format }
    return String(format: format, locale: Locale(identifier: language.localeIdentifier), arguments: arguments)
}
