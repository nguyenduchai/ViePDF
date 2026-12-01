import AppKit
import SwiftUI

/// Shared by the native menu and the small, contextual annotation palette.
enum WorkspaceAnnotationTool: String, CaseIterable, Identifiable {
    case select, lasso, highlight, note, text, image, draw, rectangle, ellipse, eraseStroke, eraseSegment
    var id: Self { self }
    var title: String {
        switch self {
        case .select: L("Chọn đối tượng")
        case .lasso: L("Chọn bằng lasso")
        case .highlight: L("Đánh dấu")
        case .note: L("Ghi chú")
        case .text: L("Thêm chữ")
        case .image: L("Chèn ảnh…")
        case .draw: L("Vẽ tự do")
        case .rectangle: L("Chữ nhật")
        case .ellipse: L("Hình tròn")
        case .eraseStroke: L("Tẩy cả nét")
        case .eraseSegment: L("Tẩy đoạn nét")
        }
    }
    /// Single-key shortcut, active only while the PDF page has keyboard focus
    /// in the Annotations task (never while typing in a text field).
    var shortcut: Character? {
        switch self {
        case .select: "v"; case .lasso: "l"; case .highlight: "h"; case .note: "n"; case .text: "t"
        case .draw: "d"; case .rectangle: "r"; case .ellipse: "o"; case .eraseSegment: "e"; case .eraseStroke: "E"
        case .image: nil
        }
    }
    var titleWithShortcut: String {
        guard let shortcut else { return title }
        return shortcut == "E" ? title + " (⇧E)" : title + " (" + String(shortcut).uppercased() + ")"
    }
    var icon: String {
        switch self {
        case .select: "cursorarrow"
        case .lasso: "lasso"
        case .highlight: "highlighter"
        case .note: "note.text"
        case .text: "textformat"
        case .image: "photo"
        case .draw: "scribble"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .eraseStroke: "eraser"
        case .eraseSegment: "eraser.line.dashed"
        }
    }
}

@MainActor
extension ViewerViewModel {
    func revealSearch() {
        guard canRead else { return }
        showSearch = true; sidebarTab = .search; searchFocusRequest += 1
    }

    func chooseAnnotationTool(_ tool: WorkspaceAnnotationTool) {
        guard canStartReadWork else { return }
        guard session.isWorkingCopy else {
            presentWorkingCopy { [weak self] in self?.chooseAnnotationTool(tool) }
            return
        }
        guard finishRealtimeEditing() else { return }
        if task != .annotate { activateTask(.annotate) }
        toolsExpanded = true
        switch tool {
        case .select: setSelectMode(true)
        case .lasso: commitObjectEdit(); interaction = .lasso
        case .highlight:
            if hasTextSelection { highlightSelection() }
            else { interaction = .text; annotationTool = .highlight }
        case .note: armPlace(.note)
        case .text: armPlace(.text)
        case .image: showImagePicker = true
        case .draw: setDrawMode(true); annotationTool = .ink
        case .rectangle: armPlace(.rectangle)
        case .ellipse: armPlace(.ellipse)
        case .eraseStroke: selectObjects([]); interaction = .erase(whole: true)
        case .eraseSegment: selectObjects([]); interaction = .erase(whole: false)
        }
        showInspector = true
        if UserDefaults.standard.object(forKey: "rememberAnnotationTool") as? Bool ?? true {
            UserDefaults.standard.set(tool.rawValue, forKey: "lastAnnotationTool")
        }
    }

    var activeAnnotationTool: WorkspaceAnnotationTool? {
        switch interaction {
        case .select: .select
        case .lasso: .lasso
        case .draw: .draw
        case .erase(let whole): whole ? .eraseStroke : .eraseSegment
        case .place(let tool):
            switch tool { case .note: .note; case .text: .text; case .rectangle: .rectangle; case .ellipse: .ellipse; case .image: .image; default: nil }
        case .text: task == .annotate && annotationTool == .highlight ? .highlight : nil
        case .crop: nil
        }
    }

    var activeAnnotationToolTitle: String {
        switch interaction {
        case .select: L("Chọn đối tượng")
        case .lasso: L("Chọn bằng lasso")
        case .draw: L("Vẽ tự do")
        case .erase(let whole): whole ? L("Tẩy cả nét") : L("Tẩy đoạn nét")
        case .place(let tool): tool.title
        default: L("Đánh dấu")
        }
    }

    /// Returns true when the key chose a tool.
    func handleToolShortcut(_ event: NSEvent) -> Bool {
        guard task == .annotate, canEdit,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let key = event.charactersIgnoringModifiers, key.count == 1 else { return false }
        let typed: Character = event.modifierFlags.contains(.shift) ? Character(key.uppercased()) : Character(key.lowercased())
        guard let tool = WorkspaceAnnotationTool.allCases.first(where: { $0.shortcut == typed }) else { return false }
        chooseAnnotationTool(tool)
        return true
    }

    func finishAnnotationTools() {
        guard finishRealtimeEditing() else { return }
        activateTask(.read)
        toolsExpanded = false
    }
}

/// Icon toggles in the contextual bar: the active tool is always visible and
/// switching is one click. Groups: select · mark · draw · erase · style.
struct AnnotationToolPalette: View {
    @Bindable var model: ViewerViewModel
    private static let groups: [[WorkspaceAnnotationTool]] = [
        [.select, .lasso], [.highlight, .note, .text, .image], [.draw, .rectangle, .ellipse], [.eraseStroke, .eraseSegment],
    ]
    var body: some View {
        HStack(spacing: Space.s) {
            ForEach(Array(Self.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider().frame(height: 18) }
                HStack(spacing: Space.xs) {
                    ForEach(group) { tool in
                        let active = model.activeAnnotationTool == tool
                        Button { model.chooseAnnotationTool(tool) } label: {
                            Image(systemName: tool.icon).frame(width: 28, height: 24)
                                .background(active ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Radius.s))
                                .foregroundStyle(active ? Color.accentColor : .primary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(tool.titleWithShortcut).accessibilityLabel(tool.title)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
            Divider().frame(height: 18)
            ColorPicker(L("Màu"), selection: model.inkDrawingEnabled ? $model.inkColor : $model.annotationColor, supportsOpacity: false)
                .labelsHidden().help(L("Màu công cụ"))
            if model.inkDrawingEnabled {
                Picker(L("Độ dày nét"), selection: $model.inkLineWidth) {
                    if ![1.0, 2, 3, 4, 6, 8, 10].contains(model.inkLineWidth) {
                        Text("\(model.inkLineWidth, specifier: "%.1f") pt").tag(model.inkLineWidth)
                    }
                    ForEach([1, 2, 3, 4, 6, 8, 10], id: \.self) { Text("\($0) pt").tag(Double($0)) }
                }.labelsHidden().fixedSize().help(L("Độ dày nét"))
            } else if model.erasing {
                Slider(value: $model.eraserRadius, in: 3...40, step: 1).frame(width: 90).help(L("Cỡ tẩy: %@ pt" , String(describing: Int(model.eraserRadius))))
            }
            Button(L("Thuộc tính"), systemImage: "slider.horizontal.3") { model.showInspector.toggle() }
                .labelStyle(.iconOnly).help(L("Bảng thuộc tính (⌥⌘I)"))
        }
    }
}
