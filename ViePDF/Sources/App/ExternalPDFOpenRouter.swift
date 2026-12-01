import Foundation

/// Finder/Launch Services and SwiftUI may deliver an open event before a
/// workspace exists. Retain it until a native document window is ready, then
/// send it to one workspace instead of broadcasting it to every window.
@MainActor
final class ExternalPDFOpenRouter {
    static let shared = ExternalPDFOpenRouter()

    private struct Receiver {
        let contains: (URL) -> Bool
        let open: ([URL]) -> Void
        let focus: () -> Void
        let isAvailable: () -> Bool
    }
    private var receivers: [UUID: Receiver] = [:]
    private var registrationOrder: [UUID] = []
    private var activeReceiver: UUID?
    private var pending: [URL] = []
    private var delivering = false
    private var requestWorkspace: (() -> Void)?
    private var activateApplication: (() -> Void)?
    private var requestingWorkspace = false
    private let windowAttachmentGrace: Duration
    var pendingCount: Int { pending.count }

    init(windowAttachmentGrace: Duration = .milliseconds(250)) {
        self.windowAttachmentGrace = windowAttachmentGrace
    }

    /// The scene action must be installed at app scope, where it remains
    /// available after the last workspace closes. A view's onAppear is too
    /// late for a Finder launch that has no window yet.
    func configurePresentation(requestWorkspace: @escaping () -> Void,
                               activateApplication: @escaping () -> Void) {
        self.requestWorkspace = requestWorkspace
        self.activateApplication = activateApplication
        if !pending.isEmpty { schedulePresentation() }
    }

    @discardableResult
    func submit(_ urls: [URL]) -> Int {
        let localPDFs = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" }
        // A native window can be detached by SwiftUI before its delegate's
        // close callback reaches us. Never deliver into that obsolete view.
        for id in registrationOrder where receivers[id]?.isAvailable() != true { unregister(id) }
        for url in localPDFs where !pending.contains(where: { FileIntegrity.sameFile($0, url) }) {
            pending.append(url)
        }
        deliverPending()
        if !localPDFs.isEmpty { schedulePresentation() }
        #if DEBUG
        ExternalOpenDiagnostics.record(["event":"submit","pending":pending.count,"receivers":receivers.count])
        #endif
        return localPDFs.count
    }

    func register(id: UUID, isActive: Bool, contains: @escaping (URL) -> Bool,
                  open: @escaping ([URL]) -> Void, focus: @escaping () -> Void,
                  isAvailable: @escaping () -> Bool = { true }) {
        if receivers[id] == nil { registrationOrder.append(id) }
        receivers[id] = Receiver(contains: contains, open: open, focus: focus, isAvailable:isAvailable)
        #if DEBUG
        ExternalOpenDiagnostics.record(["event":"register","pending":pending.count,"receivers":receivers.count])
        #endif
        requestingWorkspace = false
        if isActive || activeReceiver == nil { activeReceiver = id }
        deliverPending()
    }

    private func schedulePresentation() {
        // Do not open a scene or mutate SwiftUI state while App.body or a
        // representable update is being evaluated. Coalesce early file events
        // while SwiftUI attaches the initial window.
        guard !requestingWorkspace, let requestWorkspace, let activateApplication else { return }
        requestingWorkspace = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            activateApplication()
            // SwiftUI may create a scene for this external event, both during
            // cold launch and after the last window closes. Let it attach and
            // drain pending URLs before explicitly requesting another scene.
            // Registration opens files immediately; only fallback creation
            // waits, so a ready workspace never delays document delivery.
            if self.receivers.isEmpty && !self.pending.isEmpty {
                try? await Task.sleep(for: self.windowAttachmentGrace)
            }
            if self.receivers.isEmpty && !self.pending.isEmpty {
                #if DEBUG
                ExternalOpenDiagnostics.record(["event":"requestWindow","pending":self.pending.count])
                #endif
                requestWorkspace()
                // Keep the latch until the new workspace registers, so a
                // second Finder event cannot create another empty window.
            } else {
                self.requestingWorkspace = false
            }
        }
    }

    func activate(_ id: UUID) {
        guard receivers[id] != nil else { return }
        activeReceiver = id
    }

    func unregister(_ id: UUID) {
        receivers.removeValue(forKey: id)
        #if DEBUG
        ExternalOpenDiagnostics.record(["event":"unregister","receivers":receivers.count])
        #endif
        registrationOrder.removeAll { $0 == id }
        if activeReceiver == id { activeReceiver = registrationOrder.last }
        deliverPending()
    }

    private func deliverPending() {
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }
        while !pending.isEmpty {
            let url = pending[0]
            // Reopening a document selects its existing tab; a new file opens
            // as a tab of the window.
            let existing = registrationOrder.first { receivers[$0]?.contains(url) == true }
            guard let id = existing ?? activeReceiver ?? registrationOrder.last,
                  let receiver = receivers[id] else { return }
            pending.removeFirst()
            activeReceiver = id
            receiver.open([url])
            receiver.focus()
        }
    }
}

#if DEBUG
/// Local QA witness; no URLs, text, document names or production telemetry.
@MainActor
enum ExternalOpenDiagnostics {
    static func record(_ values:[String:Any]) {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".review") == true else { return }
        var record=values
        record["time"]=Date().timeIntervalSince1970
        record["pid"]=ProcessInfo.processInfo.processIdentifier
        guard let data=try? JSONSerialization.data(withJSONObject:record,options:.sortedKeys) else { return }
        let folder=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first!
            .appendingPathComponent("VioPDF-QA",isDirectory:true)
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let path=folder.appendingPathComponent("external-open-\(ProcessInfo.processInfo.processIdentifier).jsonl").path
        if !FileManager.default.fileExists(atPath:path) { FileManager.default.createFile(atPath:path,contents:nil) }
        if let handle=FileHandle(forWritingAtPath:path) {
            handle.seekToEndOfFile();handle.write(data);handle.write(Data("\n".utf8));try? handle.close()
        }
    }
}
#endif
