import AppKit
import SwiftUI

/// Flat native tabs share the full width equally (like Finder and Safari).
/// Only whole tabs are shown; when they no longer fit at the minimum width,
/// the rest move into the overflow menu around the selected document.
struct DocumentTabLayout: Equatable {
    static let minimumTab: CGFloat = 110
    static let plusWidth: CGFloat = 30
    static let menuWidth: CGFloat = 44
    let spacing: CGFloat = 0
    let width: CGFloat
    let tabsWidth: CGFloat
    let activeWidth: CGFloat
    let inactiveWidth: CGFloat
    let activeIndex: Int
    let visibleRange: Range<Int>
    let hiddenCount: Int
    var overflows: Bool { hiddenCount > 0 }

    init(count: Int, activeIndex: Int = 0, availableWidth: CGFloat) {
        let count = max(0, count)
        let available = max(180, availableWidth.isFinite ? availableWidth : 700)
        width = count == 0 ? Self.plusWidth : available
        self.activeIndex = min(max(0, activeIndex), max(0, count - 1))
        var tabs = max(0, available - Self.plusWidth)
        var capacity = min(count, max(1, Int(tabs / Self.minimumTab)))
        if capacity < count {
            tabs = max(0, tabs - Self.menuWidth)
            capacity = min(count, max(1, Int(tabs / Self.minimumTab)))
        }
        tabsWidth = count == 0 ? 0 : tabs
        let start = max(0, min(self.activeIndex - capacity / 2, count - capacity))
        visibleRange = count == 0 ? 0..<0 : start..<(start + capacity)
        hiddenCount = count - (count == 0 ? 0 : capacity)
        let share = capacity > 0 ? (tabs / CGFloat(capacity)).rounded(.down) : 0
        activeWidth = share
        inactiveWidth = capacity > 1 ? share : 0
    }

    func tabWidth(at index: Int) -> CGFloat {
        index == activeIndex ? activeWidth : inactiveWidth
    }
}

@MainActor enum DocumentTabTitle {
    /// Preserve differentiating suffixes and complete Vietnamese graphemes.
    static func display(_ title: String, width: CGFloat, active: Bool) -> String {
        let font = NSFont.systemFont(ofSize: 12.5, weight: active ? .medium : .regular)
        let budget = max(0, width.isFinite ? width : 0)
        func fits(_ text: String) -> Bool { (text as NSString).size(withAttributes: [.font: font]).width <= budget }
        if fits(title) { return title }
        let base = title.lowercased().hasSuffix(".pdf") ? String(title.dropLast(4)) : title
        if fits(base) { return base }
        let characters = Array(base)
        guard !characters.isEmpty else { return "…" }
        let suffix: String
        if let range = base.range(of: #"(?:\([^)]{1,6}\)|[0-9]{1,4})$"#, options: .regularExpression) {
            suffix = String(base[range])
        } else { suffix = String(characters.suffix(min(4, characters.count))) }
        for length in stride(from: max(1, characters.count - suffix.count - 1), through: 1, by: -1) {
            let candidate = String(characters.prefix(length)).trimmingCharacters(in: .whitespaces) + "…" + suffix.trimmingCharacters(in: .whitespaces)
            if fits(candidate) { return candidate }
        }
        for length in stride(from: min(4, characters.count), through: 1, by: -1) {
            let candidate = String(characters.prefix(length)) + "…"
            if fits(candidate) { return candidate }
        }
        return "…"
    }
}

struct DocumentTabBar: View {
    let workspace: DocumentWorkspace
    let availableWidth: CGFloat
    let open: () -> Void
    let close: (UUID) -> Void

    private var layout: DocumentTabLayout {
        DocumentTabLayout(count: workspace.openTabs.count,
                          activeIndex: workspace.activeItemID.flatMap { workspace.openTabs.firstIndex(of: $0) } ?? 0,
                          availableWidth: availableWidth)
    }

    var body: some View {
        HStack(spacing: layout.spacing) {
            if !workspace.openTabs.isEmpty {
                HStack(spacing: layout.spacing) {
                    ForEach(layout.visibleRange.map { workspace.openTabs[$0] }, id: \.self) { id in
                        let index = workspace.openTabs.firstIndex(of: id) ?? 0
                        DocumentTab(
                            title: workspace.tabTitles[id] ?? "PDF",
                            active: workspace.activeItemID == id,
                            dirty: workspace.viewModels[id]?.isDirty == true,
                            width: layout.tabWidth(at: index),
                            select: { workspace.activeItemID = id }, close: { close(id) }
                        )
                        .frame(width: layout.tabWidth(at: index), height: 28)
                        .overlay {
                            DocumentTabDragSurface(workspace: workspace, tabID: id,
                                                   click: { workspace.activeItemID = id })
                                .accessibilityHidden(true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: layout.tabsWidth, height: 28, alignment: .leading).clipped()
            }
            Button(action: open) { Image(systemName: "plus").frame(width: DocumentTabLayout.plusWidth, height: 28) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(L("Mở PDF trong tab mới (⌘O). Kéo tab vào đây để đưa ra cuối hàng."))
                .accessibilityLabel(L("Tab mới"))
                .overlay {
                    DocumentTabDragSurface(workspace: workspace, tabID: nil, click: open)
                        .accessibilityHidden(true)
                }
            if layout.overflows {
                Menu {
                    ForEach(workspace.openTabs, id: \.self) { id in
                        Button { workspace.activeItemID = id } label: {
                            HStack {
                                Text(workspace.tabTitles[id] ?? "PDF")
                                if workspace.viewModels[id]?.isDirty == true { Text(L("• Chưa lưu")) }
                                if workspace.activeItemID == id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("+\(min(99, layout.hiddenCount))").font(.system(size: 11))
                        Image(systemName: "chevron.down").font(.system(size: 9))
                    }.frame(width: DocumentTabLayout.menuWidth, height: 28)
                }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L("%@ tài liệu đang mở" , String(describing: workspace.openTabs.count)) + (layout.overflows ? L(" · %@ tab trong danh sách" , String(describing: layout.hiddenCount)) : ""))
                    .accessibilityLabel(L("Danh sách tài liệu đang mở"))
            }
        }
        .frame(width: layout.width, height: 28, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Các tab PDF"))
    }

}

/// One flat tab: centred title, close button on the left of the selected tab,
/// a hairline between tabs, the selected tab lighter like the toolbar.
private struct DocumentTab: View {
    let title: String
    let active: Bool
    let dirty: Bool
    let width: CGFloat
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack {
            Button(action: select) {
                HStack(spacing: 4) {
                    if dirty {
                        Circle().fill(Color.orange).frame(width: 5, height: 5).accessibilityHidden(true)
                    }
                    Text(DocumentTabTitle.display(title, width: width - 56, active: active))
                        .font(.system(size: 12, weight: active ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.tail)
                }
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(active ? Color.primary : .secondary)
            .help(title + (dirty ? L(" · Chưa lưu") : ""))
            .accessibilityLabel(title + (dirty ? L(", chưa lưu") : ""))
            .accessibilityAddTraits(active ? .isSelected : [])
            HStack {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                        .frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .opacity(active || hovering ? 1 : 0)
                .accessibilityLabel(L("Đóng %@" , String(describing: title))).help(L("Đóng tab"))
                Spacer(minLength: 0)
            }.padding(.leading, 6)
        }
        .background(active ? Color(nsColor: .windowBackgroundColor) : Color.clear)
        .overlay(alignment: .trailing) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1) }
        .onHover { hovering = $0 }
    }
}

/// Reordering carries identity only and is scoped to one document workspace.
struct DocumentTabDragPayload: Codable, Equatable, Sendable {
    let workspaceID: UUID
    let tabID: UUID
}

struct DocumentTabDropProposal: Equatable {
    let sourceID: UUID
    let beforeID: UUID?

    static func make(payload: DocumentTabDragPayload, workspaceID: UUID, tabs: [UUID],
                     targetID: UUID?, after: Bool) -> Self? {
        guard payload.workspaceID == workspaceID, tabs.contains(payload.tabID) else { return nil }
        guard let targetID else { return Self(sourceID: payload.tabID, beforeID: nil) }
        guard targetID != payload.tabID, tabs.contains(targetID) else { return nil }
        if !after { return Self(sourceID: payload.tabID, beforeID: targetID) }
        let remaining = tabs.filter { $0 != payload.tabID }
        guard let index = remaining.firstIndex(of: targetID) else { return nil }
        return Self(sourceID: payload.tabID, beforeID: index + 1 < remaining.count ? remaining[index + 1] : nil)
    }
}

/// Native mouse handling stops NSToolbar's window-drag gesture from taking
/// the tab gesture. SwiftUI still renders the tab and exposes its two buttons.
struct DocumentTabDragSurface: NSViewRepresentable {
    let workspace: DocumentWorkspace
    let tabID: UUID?
    let click: () -> Void

    func makeNSView(context: Context) -> TabDragView { TabDragView() }
    func updateNSView(_ view: TabDragView, context: Context) {
        view.workspace = workspace
        view.tabID = tabID
        view.click = click
        view.toolTip = tabID.flatMap { workspace.tabTitles[$0] } ?? L("Mở tab mới · Thả tab vào đây để đưa ra cuối hàng")
    }

    final class TabDragView: NSView {
        private final class WeakSurface {
            weak var view: TabDragView?
            init(_ view: TabDragView) { self.view = view }
        }
        private static var surfaces: [WeakSurface] = []
        weak var workspace: DocumentWorkspace?
        var tabID: UUID?
        var click: (() -> Void)?
        private var downEvent: NSEvent?
        private var dragging = false
        private var cancelled = false
        private var dropAfter: Bool?
        private var escapeMonitor: Any?

        override var mouseDownCanMoveWindow: Bool { false }
        override var isFlipped: Bool { true }
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            Self.surfaces.removeAll { $0.view == nil || $0.view === self }
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            if let window {
                Self.surfaces.append(WeakSurface(self))
                let owner = workspace.flatMap { WorkspaceLifecycleRegistry.window(for: $0.instanceID) } ?? window
                NotificationCenter.default.addObserver(self, selector: #selector(windowResigned), name: NSWindow.didResignKeyNotification, object: owner)
            } else { cancelGesture() }
        }
        @objc private func windowResigned(_ notification: Notification) { cancelGesture() }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = convert(point, from: superview)
            // The close button remains a normal SwiftUI button, including for
            // physical mouse clicks, keyboard focus and accessibility actions.
            if tabID != nil && local.x >= bounds.maxX - 27 { return nil }
            return super.hitTest(point)
        }
        override func mouseDown(with event: NSEvent) {
            clearAllIndicators(); removeEscapeMonitor()
            downEvent = event; dragging = false; cancelled = false
        }
        override func mouseDragged(with event: NSEvent) {
            guard !cancelled, let downEvent, let workspace, let tabID,
                  workspace.openTabs.contains(tabID),
                  hypot(event.locationInWindow.x - downEvent.locationInWindow.x,
                        event.locationInWindow.y - downEvent.locationInWindow.y) >= 4 else { return }
            if !dragging {
                dragging = true
                escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] key in
                    guard key.keyCode == 53 else { return key }
                    let consumed = MainActor.assumeIsolated {
                        guard self?.dragging == true else { return false }
                        self?.cancelGesture(); return true
                    }
                    return consumed ? nil : key
                }
                #if DEBUG
                ExternalOpenDiagnostics.record(["event": "tab-drag-begin", "index": workspace.openTabs.firstIndex(of: tabID) ?? -1, "tabs": workspace.openTabs.count])
                #endif
            }
            clearAllIndicators()
            if let (target, _) = target(at: event.locationInWindow) {
                target.dropAfter = target.tabID == nil || target.convert(event.locationInWindow, from: nil).x >= target.bounds.midX
                target.needsDisplay = true
            }
        }
        override func mouseUp(with event: NSEvent) {
            defer { downEvent = nil; dragging = false; clearAllIndicators(); removeEscapeMonitor() }
            guard !cancelled, downEvent != nil else { return }
            if dragging {
                guard let workspace, let (_, proposal) = target(at: event.locationInWindow) else { return }
                let old = workspace.openTabs
                workspace.move(proposal.sourceID, before: proposal.beforeID)
                #if DEBUG
                ExternalOpenDiagnostics.record(["event": "tab-drop", "changed": old != workspace.openTabs,
                    "from": old.firstIndex(of: proposal.sourceID) ?? -1, "to": workspace.openTabs.firstIndex(of: proposal.sourceID) ?? -1,
                    "tabs": workspace.openTabs.count])
                #endif
            } else if bounds.contains(convert(event.locationInWindow, from: nil)) { click?() }
        }
        private func target(at point: NSPoint) -> (TabDragView, DocumentTabDropProposal)? {
            guard let workspace, let window, let tabID,
                  window.isKeyWindow || WorkspaceLifecycleRegistry.window(for: workspace.instanceID)?.isKeyWindow == true else { return nil }
            let payload = DocumentTabDragPayload(workspaceID: workspace.instanceID, tabID: tabID)
            Self.surfaces.removeAll { $0.view == nil }
            for surface in Self.surfaces {
                guard let view = surface.view, view.window === window, view.workspace === workspace,
                      view.bounds.contains(view.convert(point, from: nil)) else { continue }
                if let proposal = DocumentTabDropProposal.make(payload: payload, workspaceID: workspace.instanceID,
                        tabs: workspace.openTabs, targetID: view.tabID, after: view.convert(point, from: nil).x >= view.bounds.midX) {
                    return (view, proposal)
                }
            }
            return nil
        }
        private func clearAllIndicators() {
            for surface in Self.surfaces {
                guard let view = surface.view, view.window === window else { continue }
                view.dropAfter = nil; view.needsDisplay = true
            }
        }
        private func removeEscapeMonitor() {
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
            escapeMonitor = nil
        }
        private func cancelGesture() {
            if dragging {
                #if DEBUG
                ExternalOpenDiagnostics.record(["event": "tab-drag-cancel"])
                #endif
            }
            cancelled = true; dragging = false; downEvent = nil
            clearAllIndicators(); removeEscapeMonitor()
        }
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard let dropAfter else { return }
            NSColor.controlAccentColor.setFill()
            NSRect(x: dropAfter ? bounds.maxX - 2 : 0, y: 1, width: 2, height: max(0, bounds.height - 2)).fill()
        }
    }
}
