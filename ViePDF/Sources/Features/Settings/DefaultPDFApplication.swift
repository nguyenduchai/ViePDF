import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// System preference: read from Launch Services, never from an app-local toggle.
@MainActor
@Observable
final class DefaultPDFApplication {
    private(set) var currentApplicationURL: URL?
    private(set) var isChanging = false
    private(set) var notice: String?
    var showFinderGuide = false

    private let applicationURL: URL
    private let bundleIdentifier: String?
    private let readHandler: @MainActor () -> URL?
    private let setHandler: @MainActor (URL) async throws -> Void

    init(
        applicationURL: URL = Bundle.main.bundleURL,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        readHandler: @escaping @MainActor () -> URL? = {
            NSWorkspace.shared.urlForApplication(toOpen: .pdf)
        },
        setHandler: @escaping @MainActor (URL) async throws -> Void = {
            try await NSWorkspace.shared.setDefaultApplication(at: $0, toOpen: .pdf)
        }
    ) {
        self.applicationURL = applicationURL
        self.bundleIdentifier = bundleIdentifier
        self.readHandler = readHandler
        self.setHandler = setHandler
        refresh()
    }

    var isDefault: Bool {
        guard let currentApplicationURL else { return false }
        if currentApplicationURL.resolvingSymlinksInPath().standardizedFileURL ==
            applicationURL.resolvingSymlinksInPath().standardizedFileURL { return true }
        // Launch Services may resolve another installed copy of the same app.
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
        return Bundle(url: currentApplicationURL)?.bundleIdentifier == bundleIdentifier
    }

    var currentApplicationName: String {
        guard let currentApplicationURL else { return L("Chưa xác định") }
        let bundle = Bundle(url: currentApplicationURL)
        return bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? currentApplicationURL.deletingPathExtension().lastPathComponent
    }

    func refresh() {
        currentApplicationURL = readHandler()
        if isDefault { notice = nil; showFinderGuide = false }
    }

    func makeDefault() async {
        guard !isChanging else { return }
        refresh()
        guard !isDefault else { return }
        isChanging = true
        notice = nil
        defer { isChanging = false }
        do {
            try await setHandler(applicationURL)
            refresh()
            if isDefault {
                notice = L("ViePDF đã là ứng dụng mặc định mở PDF.")
                showFinderGuide = false
            } else {
                notice = L("macOS chưa đổi ứng dụng mở PDF. Bạn có thể đặt trong Finder theo hướng dẫn bên dưới.")
                showFinderGuide = true
            }
        } catch {
            refresh()
            // A cancellation must remain a cancellation, without retrying or
            // presenting a success state based only on the button click.
            let error = error as NSError
            if (error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError) ||
                (error.domain == NSOSStatusErrorDomain && error.code == -128) {
                notice = L("Bạn đã hủy yêu cầu đổi ứng dụng mặc định.")
            } else {
                notice = L("macOS không cho phép đổi ứng dụng mặc định từ đây. Hãy đặt trong Finder theo hướng dẫn bên dưới.")
                showFinderGuide = true
                MoLog.library.error("Default PDF application request failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
