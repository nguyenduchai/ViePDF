import AppKit
import SwiftUI

/// Sheet chữ ký điện tử: vẽ mẫu ký, lưu nhiều mẫu, đóng dấu vào trang hiện tại.
/// Không phải ký số mã hóa (PKCS#7) — xem ghi chú trong ARCHITECTURE.md.
struct SignaturePadView: View {
    @Bindable var model: ViewerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var padSize: CGSize = CGSize(width: 400, height: 160)
    @State private var newName: String = ""

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: L("Mẫu chữ ký"), icon: "signature", subtitle: L("Tạo mẫu vẽ và đặt vào tài liệu"))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GroupBox {
                        VStack(spacing: 8) {
                            GeometryReader { geo in
                                ZStack {
                                    Rectangle().fill(Color(nsColor: .textBackgroundColor))
                                    ForEach(strokes.indices, id: \.self) { i in
                                        strokePath(strokes[i], in: geo.size)
                                            .stroke(Color(nsColor: .labelColor), lineWidth: model.inkLineWidth)
                                    }
                                    strokePath(current, in: geo.size)
                                        .stroke(Color(nsColor: .labelColor), lineWidth: model.inkLineWidth)
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { v in
                                            current.append(v.location)
                                        }
                                        .onEnded { _ in
                                            if current.count >= 2 { strokes.append(current) }
                                            current = []
                                        }
                                )
                                .onAppear { padSize = geo.size }
                                .onChange(of: geo.size) { _, s in padSize = s }
                            }
                            .frame(height: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.4)))

                            HStack {
                                TextField(L("Tên mẫu ký"), text: $newName)
                                    .textFieldStyle(.roundedBorder)
                                Button(L("Xóa nét vẽ")) { strokes = []; current = [] }
                                    .disabled(strokes.isEmpty && current.isEmpty)
                                Button(L("Lưu mẫu")) {
                                    model.signatures.add(
                                        name: newName,
                                        strokes: normalized(strokes),
                                        lineWidth: model.inkLineWidth
                                    )
                                    strokes = []; current = []; newName = ""
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(strokes.isEmpty)
                            }
                        }
                    } label: {
                        Label(L("Vẽ mẫu mới"), systemImage: "pencil")
                    }

                    GroupBox {
                        VStack(spacing: 8) {
                            HStack {
                                Picker(L("Cỡ"), selection: $model.signatureSizePreset) {
                                    Text(L("Nhỏ")).tag(0)
                                    Text(L("Vừa")).tag(1)
                                    Text(L("Lớn")).tag(2)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 200)
                            }
                            if model.signatures.items.isEmpty {
                                Text(L("Chưa có mẫu nào — vẽ ở trên rồi bấm Lưu mẫu."))
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(model.signatures.items) { sig in
                                    HStack {
                                        signaturePreview(sig)
                                            .frame(width: 160, height: 60)
                                            .background(Color(nsColor: .textBackgroundColor))
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                        VStack(alignment: .leading) {
                                            Text(sig.name)
                                            Text(L("%@ nét" , String(describing: sig.strokes.count)))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button(L("Đặt lên trang")) { model.armSignature(id: sig.id); dismiss() }
                                            .buttonStyle(.borderedProminent)
                                            .disabled(model.pageCount == 0)
                                        Button(L("Xóa"), role: .destructive) {
                                            model.signatures.remove(id: sig.id)
                                        }
                                        .buttonStyle(.link)
                                    }
                                    Divider()
                                }
                            }
                        }
                    } label: {
                        Label(L("Đóng dấu (%@ mẫu)" , String(describing: model.signatures.items.count)), systemImage: "signature")
                    }

                    if let notice = model.annotateNotice {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
        }
        .frame(minWidth: 600)
    }

    // MARK: - Private

    private func strokePath(_ pts: [CGPoint], in size: CGSize) -> Path {
        var p = Path()
        guard let first = pts.first else { return p }
        // Điểm gesture đã ở tọa độ pad; chỉ vẽ lại.
        p.move(to: first)
        for q in pts.dropFirst() { p.addLine(to: q) }
        _ = size
        return p
    }

    private func normalized(_ all: [[CGPoint]]) -> [[UnitPoint]] {
        guard padSize.width > 0, padSize.height > 0 else { return [] }
        return all.map { stroke in
            stroke.map { pt in
                UnitPoint(
                    x: min(max(pt.x / padSize.width, 0), 1),
                    y: min(max(pt.y / padSize.height, 0), 1)
                )
            }
        }
    }

    private func signaturePreview(_ sig: SavedSignature) -> some View {
        ZStack {
            ForEach(sig.strokes.indices, id: \.self) { i in
                previewPath(sig.strokes[i])
                    .stroke(Color(nsColor: .labelColor), lineWidth: 2)
            }
        }
    }

    private func previewPath(_ pts: [UnitPoint]) -> Path {
        var p = Path()
        guard let first = pts.first else { return p }
        p.move(to: CGPoint(x: first.x * 160, y: first.y * 60))
        for u in pts.dropFirst() {
            p.addLine(to: CGPoint(x: u.x * 160, y: u.y * 60))
        }
        return p
    }
}
