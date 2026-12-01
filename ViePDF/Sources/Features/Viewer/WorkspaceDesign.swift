import AppKit
import SwiftUI

// MARK: - Design tokens

/// One spacing scale for the workspace: 4 / 8 / 12 / 16 / 24 pt.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

enum Radius {
    static let s: CGFloat = 6
    static let m: CGFloat = 10
}

/// Three sheet sizes. Minimum sizes keep English labels and larger text
/// readable; the sheet can grow instead of clipping its content.
enum SheetSize {
    case small, medium, large
    var minWidth: CGFloat { switch self { case .small: 480; case .medium: 640; case .large: 860 } }
    var minHeight: CGFloat { switch self { case .small: 240; case .medium: 480; case .large: 600 } }
}

extension View {
    func sheetFrame(_ size: SheetSize) -> some View {
        frame(minWidth: size.minWidth, idealWidth: size.minWidth, maxWidth: .infinity,
              minHeight: size.minHeight, idealHeight: size.minHeight, maxHeight: .infinity)
    }
}

// MARK: - Contextual bar

/// Tools for the active task in a flat strip under the tabs (none while
/// reading). Frequent commands stay one click away; rare ones live in menus.
struct TaskContextBar: View {
    @Bindable var model: ViewerViewModel
    var onCrop: () -> Void

    var body: some View {
        // Icons with labels when the page area is wide enough, icons only
        // (labels stay in tooltips and accessibility) when it is not.
        ViewThatFits(in: .horizontal) {
            tools.labelStyle(.titleAndIcon)
            tools.labelStyle(.iconOnly)
        }
        .lineLimit(1)
        .flatToolStripStyle()
        .disabled(!model.canRead)
    }

    private var tools: some View {
        HStack(spacing: Space.s) {
            if model.cropMode { crop } else {
                switch model.task {
                case .read: EmptyView()
                case .annotate: annotate
                case .pages: pages
                case .ocr: ocr
                case .protect: export
                case .forms: forms
                }
            }
        }
    }

    @ViewBuilder private var annotate: some View {
        if model.canEdit {
            AnnotationToolPalette(model: model)
        } else {
            Label(L("Bản gốc chỉ đọc. Tạo bản làm việc để chú thích; bản gốc được giữ nguyên."), systemImage: "lock.doc")
                .foregroundStyle(.secondary).lineLimit(1)
            Button(L("Tạo bản làm việc…")) { model.presentWorkingCopy() }
                .buttonStyle(.borderedProminent).disabled(!model.canStartReadWork)
        }
    }

    private var pages: some View {
        Group {
            Text(L("%@ / %@ trang đã chọn", String(describing: model.selectedPageIndices.count), String(describing: model.pageCount)))
                .foregroundStyle(.secondary).monospacedDigit()
            Button(L("Chọn tất cả")) { model.selectedPageIndices = Set(0..<model.pageCount) }
            Button(L("Bỏ chọn")) { model.selectedPageIndices = [] }.disabled(model.selectedPageIndices.isEmpty)
            Divider().frame(height: 18)
            Button(L("Xoay phải"), systemImage: "rotate.right") { model.rotateSelectedPages() }.disabled(!model.canEdit)
            Button(L("Xóa"), systemImage: "trash") { model.deleteSelectedPages() }.disabled(!model.canEdit)
            Button(L("Trích trang đã chọn…"), systemImage: "square.and.arrow.down.on.square") { model.extractSelectedPages() }
                .disabled(!model.canStartReadWork || model.selectedPageIndices.isEmpty)
            Divider().frame(height: 18)
            Button(L("Tách PDF…"), systemImage: "scissors") { model.showSplitPDFSheet = true }.disabled(!model.canStartReadWork)
        }
    }

    private var ocr: some View {
        Group {
            Picker(L("Ngôn ngữ"), selection: $model.ocrLanguage) {
                ForEach(OCRLanguage.allCases) { Text($0.title).tag($0) }
            }.labelsHidden().fixedSize().help(L("Ngôn ngữ nhận dạng"))
            Button(L("Nhận dạng trang này"), systemImage: "text.viewfinder") { model.recognizeCurrentPage() }.disabled(!model.canStartReadWork)
            Button(L("Toàn tài liệu")) { model.recognizeAllPages() }.disabled(!model.canStartReadWork)
            Divider().frame(height: 18)
            Button(L("Tạo PDF tìm kiếm được…"), systemImage: "doc.text.magnifyingglass") { model.showSearchableOCRSheet = true }.disabled(!model.canStartReadWork)
        }
    }

    private var export: some View {
        Group {
            if model.session.isWorkingCopy {
                Button(L("Lưu"), systemImage: "square.and.arrow.down") { model.save() }.disabled(!model.canEdit).help(L("Lưu bản làm việc (⌘S)"))
            } else {
                Button(L("Tạo bản làm việc…"), systemImage: "doc.badge.plus") { model.presentWorkingCopy() }.disabled(!model.canStartReadWork)
            }
            Button(L("Xuất bản sao…"), systemImage: "square.and.arrow.up") { model.showExportSheet = true }.disabled(!model.canStartReadWork)
            Button(L("In…"), systemImage: "printer") { model.requestPrint() }.disabled(!model.canStartReadWork).help(L("In tài liệu (⌘P)"))
            Divider().frame(height: 18)
            Button(L("Che nội dung"), systemImage: "eye.slash") { model.showInspector = true }
        }
    }

    private var forms: some View {
        Group {
            Button(L("Mẫu chữ ký vẽ…"), systemImage: "signature") { model.showSignatureSheet = true }
        }
    }

    private var crop: some View {
        Group {
            Label(L("Kéo 4 góc để nắn tài liệu; trang kết quả là ảnh"), systemImage: "crop").lineLimit(1)
            Spacer(minLength: Space.s)
            Button(L("Cắt")) { onCrop() }.buttonStyle(.borderedProminent)
            Button(L("Kết thúc"), systemImage: "xmark") { model.interaction = .text; model.selectedAnnotation = nil; model.pendingSignatureID = nil }
        }
    }
}

// MARK: - Notices

/// A single notice row. Warnings (source safety) stay until resolved; an
/// information notice hides itself after a few seconds.
struct WorkspaceNoticeBar: View {
    @Bindable var model: ViewerViewModel
    var body: some View {
        if let warning = model.session.safetyNotice {
            row(warning, icon: "exclamationmark.triangle.fill", tint: .orange, dismiss: nil)
        } else if let notice = model.annotateNotice {
            row(notice, icon: "info.circle", tint: .accentColor) { model.annotateNotice = nil }
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled, model.annotateNotice == notice { model.annotateNotice = nil }
                }
        }
    }
    private func row(_ text: String, icon: String, tint: Color, dismiss: (() -> Void)?) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.callout).lineLimit(2).textSelection(.enabled)
            Spacer(minLength: Space.s)
            if let dismiss {
                Button(L("Ẩn thông báo"), systemImage: "xmark", action: dismiss).labelStyle(.iconOnly).buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.xs + 2)
        .background(tint.opacity(0.08))
        .accessibilityElement(children: .combine)
    }
}
