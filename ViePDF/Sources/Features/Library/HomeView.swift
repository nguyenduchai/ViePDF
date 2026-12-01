import AppKit
@preconcurrency import QuickLookThumbnailing
import SwiftUI

/// Home screen: “continue reading” cards with the page each document was
/// left on. Dropping PDFs anywhere opens them; Open PDF is in the toolbar.
struct HomeView: View {
    @Environment(LibraryStore.self) private var library
    var items: [LibraryItem]
    var open: () -> Void
    var openItem: (UUID) -> Void
    var relink: (UUID) -> Void
    var openURLs: ([URL]) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if library.items.isEmpty { emptyState } else { recent }
                Text(L("⌘O mở PDF · ⇧⌘/ xem phím tắt · kéo thả PDF vào cửa sổ để mở"))
                    .font(.caption).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 1120)
            .padding(.horizontal, 40).padding(.top, 26).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .dropDestination(for: URL.self) { urls, _ in
            let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            guard !pdfs.isEmpty else { return false }
            openURLs(pdfs)
            return true
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Tiếp tục đọc")).font(.title2.bold())
            if items.isEmpty {
                Text(L("Không có tài liệu khớp với từ tìm."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 20)], alignment: .leading, spacing: 22) {
                    ForEach(items) { item in
                        RecentDocumentCard(item: item, open: { openItem(item.id) }, relink: { relink(item.id) })
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.badge.arrow.up").font(.system(size: 38, weight: .light)).foregroundStyle(Color.accentColor)
                .frame(width: 84, height: 84)
                .liquidGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            Text(L("Kéo thả PDF vào đây")).font(.title2.bold())
            Text(L("Tài liệu bạn mở sẽ hiện ở trang này để đọc tiếp đúng trang đang dở. Bản gốc luôn được giữ nguyên; chú thích nằm trong bản làm việc."))
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 440)
            Button(L("Chọn tệp PDF…"), action: open).prominentGlassButton().controlSize(.large)
        }
        .frame(maxWidth: .infinity, minHeight: 430)
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
    }
}

/// A recent document: first-page thumbnail, name, page reached and progress.
struct RecentDocumentCard: View {
    @Environment(LibraryStore.self) private var library
    let item: LibraryItem
    var open: () -> Void
    var relink: () -> Void
    @State private var missing = false

    var body: some View {
        Button { missing ? relink() : open() } label: {
            VStack(alignment: .leading, spacing: 9) {
                RecentThumbnail(item: item, missing: $missing)
                    .frame(maxWidth: .infinity).frame(height: 150)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.fileName).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(meta).font(.system(size: 11)).foregroundStyle(missing ? Color.orange : Color.secondary).lineLimit(1)
                    ProgressView(value: progress).progressViewStyle(.linear).controlSize(.mini).tint(.accentColor)
                }.padding(.horizontal, 2)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.fileName)
        .accessibilityHint(meta)
        .help(missing ? L("Không tìm thấy tệp · bấm để chọn lại") : item.fileName)
        .contextMenu {
            Button(missing ? L("Chọn lại file…") : L("Mở"), action: missing ? relink : open)
            Divider()
            Button(L("Xóa khỏi danh sách gần đây"), role: .destructive) { library.remove(itemID: item.id) }
        }
    }

    private var progress: Double {
        item.pageCount > 0 ? min(1, Double(item.lastPageIndex + 1) / Double(item.pageCount)) : 0
    }

    private var meta: String {
        if missing { return L("Không tìm thấy tệp") }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: AppLocalization.shared.localeIdentifier)
        formatter.unitsStyle = .full
        let when = formatter.localizedString(for: item.lastOpenedAt, relativeTo: Date())
        guard item.pageCount > 0 else { return when }
        return L("Trang %@ / %@", String(describing: item.lastPageIndex + 1), String(describing: item.pageCount)) + " · " + when
    }
}

/// First-page preview from Quick Look; a document symbol until it arrives.
struct RecentThumbnail: View {
    @Environment(LibraryStore.self) private var library
    let item: LibraryItem
    @Binding var missing: Bool
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .shadow(color: .black.opacity(0.14), radius: 4, y: 1)
                    .padding(.horizontal, 22).padding(.top, 16)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            } else {
                Image(systemName: missing ? "exclamationmark.triangle" : "doc.richtext")
                    .font(.system(size: 34, weight: .light)).foregroundStyle(.tertiary)
            }
        }
        .task(id: item.id) { await load() }
    }

    private func load() async {
        guard let url = library.resolveURL(for: item) else { missing = true; return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else { missing = true; return }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 140, height: 180),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
              !Task.isCancelled else { return }
        image = NSImage(cgImage: representation.cgImage, size: .zero)
    }
}
