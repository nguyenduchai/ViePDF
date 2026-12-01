import SwiftUI

@main
struct MoPDFApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.openWindow) private var openWindow
    @State private var library = LibraryStore()

    init() {
        // Giá trị mặc định cho các cài đặt (bool phải đăng ký để mặc định là bật).
        AppPreferences.register()
    }

    var body: some Scene {
        let _ = ExternalPDFOpenRouter.shared.configurePresentation(
            requestWorkspace: {
                if !WorkspaceLifecycleRegistry.presentExistingWindow() {
                    openWindow(id: "workspace", value: "main")
                }
            },
            activateApplication: { NSApp.activate(ignoringOtherApps: true) })
        // A stable scene value lets SwiftUI reuse the initial/restored scene
        // if Finder requests a window while that scene is still attaching.
        WindowGroup(id: "workspace", for: String.self) { key in
            LibraryView(sceneKey: key.wrappedValue)
                .environment(library)
                .environment(\.locale, Locale(identifier: AppLocalization.shared.localeIdentifier))
                .frame(minWidth: 900, minHeight: 600)
                // Reuse an existing workspace for file events. Its own tab bar
                // opens each document, rather than creating a window per PDF.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { url in
                    ExternalPDFOpenRouter.shared.submit([url])
                }
        } defaultValue: { "main" }
        .handlesExternalEvents(matching: ["*"])
        .commands {
            AppCommands(language: AppLocalization.shared.localeIdentifier)
        }

        Settings {
            SettingsView()
                .environment(\.locale, Locale(identifier: AppLocalization.shared.localeIdentifier))
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    nonisolated(unsafe) private var languageObserver: NSObjectProtocol?
    nonisolated(unsafe) private var menuObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Tắt gom cửa sổ thành tab hệ thống: app đã có tab riêng, để macOS tự
        // gom sẽ thành 2 hàng tab trùng nhau.
        NSWindow.allowsAutomaticWindowTabbing = false
        AppPreferences.applyAppearance()
        languageObserver = NotificationCenter.default.addObserver(forName: .appLanguageDidChange, object: nil, queue: .main) { _ in
            Task { @MainActor in
                NativeMenuLocalization.apply()
                try? await Task.sleep(for: .milliseconds(300))
                NativeMenuLocalization.apply()
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300)); NativeMenuLocalization.apply()
        }
        // SwiftUI rebuilds command groups when focus moves; tidy just before
        // the user sees the menu bar.
        menuObserver = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if let menu = NSApp.mainMenu { NativeMenuLocalization.tidySeparators(menu) } }
        }
        // Local-first: không cần đăng nhập, không network.
    }

    deinit {
        if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) }
        if let menuObserver { NotificationCenter.default.removeObserver(menuObserver) }
    }

    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        WorkspaceLifecycleRegistry.requestTermination(for:sender)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        let accepted = ExternalPDFOpenRouter.shared.submit(urls)
        sender.reply(toOpenOrPrint: accepted > 0 ? .success : .failure)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        ExternalPDFOpenRouter.shared.submit(urls)
    }
}
