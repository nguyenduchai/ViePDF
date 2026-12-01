import AppKit
import PDFKit
import SwiftUI

/// Một thanh bên duy nhất cho trang, mục lục, tìm kiếm và chú thích.
struct PageListView: View {
    @Bindable var model: ViewerViewModel
    @FocusState private var searchFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            // Three icon tabs; search results replace them while a search is open.
            if model.sidebarTab == .search {
                Text(L("Kết quả tìm")).font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.m).padding(.top, Space.s)
            } else {
                // Icon segments (like Preview's sidebar menu) fit any sidebar
                // width; names stay available to VoiceOver and as tooltips.
                Picker(L("Nội dung thanh bên"), selection: $model.sidebarTab) {
                    ForEach(SidebarTab.browsing) { tab in
                        Label(tab.title, systemImage: tab.icon).labelStyle(.iconOnly).help(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .frame(maxWidth: .infinity).padding(.vertical, Space.s)
            }
            Divider()
            switch model.sidebarTab {
            case .pages: thumbnails
            case .outline: outlines
            case .search:
                searchControls
                Divider()
                searchResults
            case .annotations: annotations
            }
        }
            .onChange(of: model.searchFocusRequest) { _, _ in searchFocused = true }

    }

    private var searchControls: some View {
        VStack(spacing: 8) {
            TextField(L("Tìm trong PDF"), text: $model.searchText).textFieldStyle(.roundedBorder)
                .focused($searchFocused).onSubmit { model.search() }
                .task {
                    await Task.yield()
                    if !Task.isCancelled { searchFocused = true }
                }
            Toggle(L("Không phân biệt dấu"), isOn: Binding(get: { model.searchIgnoresDiacritics }, set: {
                model.searchIgnoresDiacritics = $0
                if !model.searchText.isEmpty { model.search() }
            })).toggleStyle(.checkbox).controlSize(.small).font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(L("Ví dụ: “ho so” tìm được “hồ sơ”; “d” khớp cả “đ”."))
            HStack {
                if model.searchRunning { ProgressView().controlSize(.small) }
                Text(model.searchHits.isEmpty ? (model.searchRunning ? L("Đang tìm…") : L("0 kết quả")) : "\(model.searchHitIndex + 1) / \(model.searchHits.count)")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: 2)
                Button(L("Kết quả trước"), systemImage: "chevron.up") { model.stepSearchHit(-1) }.labelStyle(.iconOnly).disabled(model.searchHits.isEmpty)
                Button(L("Kết quả sau"), systemImage: "chevron.down") { model.stepSearchHit(1) }.labelStyle(.iconOnly).disabled(model.searchHits.isEmpty)
                Button(L("Đóng tìm kiếm"), systemImage: "xmark") {
                    model.showSearch = false; model.visibleSearchSelection = nil; model.sidebarTab = .pages
                }.labelStyle(.iconOnly)
            }.buttonStyle(.plain)
        }.padding(10)
    }

    private var thumbnails: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(0..<model.pageCount, id: \.self) { index in
                        Button { model.goToPage(index) } label: {
                            PageThumbnailView(model: model, index: index, selected: index == model.currentPageIndex)
                        }.buttonStyle(.plain).accessibilityLabel(L("Trang %@" , String(describing: index + 1))).id(index)
                    }
                }.padding(12)
            }.onChange(of: model.currentPageIndex) { _, index in
                withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }

    @ViewBuilder private var outlines: some View {
        if model.outlineNodes.isEmpty {
            empty(L("Không có mục lục"), icon: "list.bullet", detail: L("PDF này không lưu mục lục."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(model.outlineNodes) { node in
                        Button { model.goToPage(node.pageIndex) } label: {
                            HStack {
                                Text(node.title).lineLimit(3)
                                Spacer(minLength: 2)
                                if node.pageIndex >= 0 { Text("\(node.pageIndex + 1)").font(.caption).foregroundStyle(.secondary) }
                            }.padding(.leading, CGFloat(node.depth) * 10).padding(8)
                                .background(node.pageIndex == model.currentPageIndex ? Color.accentColor.opacity(0.1) : .clear)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain).disabled(node.pageIndex < 0)
                    }
                }.padding(8)
            }
        }
    }

    @ViewBuilder private var searchResults: some View {
        if model.searchHits.isEmpty {
            empty(L("Không có kết quả"), icon: "magnifyingglass", detail: model.searchText.isEmpty ? L("Bấm ⌘F để tìm trong PDF.") : L("Không tìm thấy chữ này. PDF scan cần nhận dạng chữ trước."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(model.searchHits.enumerated()), id: \.element.id) { index, hit in
                        Button { model.goToSearchHit(index) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("Trang %@" , String(describing: hit.pageIndex + 1))).font(.caption).foregroundStyle(.secondary)
                                Text(hit.excerpt).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(8)
                                .background(index == model.searchHitIndex ? Color.accentColor.opacity(0.12) : .clear)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }.padding(8)
            }
        }
    }

    @ViewBuilder private var annotations: some View {
        if model.allAnnotations.isEmpty {
            empty(L("Chưa có chú thích"), icon: "text.bubble", detail: L("Dùng menu Chú thích để ghi chú trên tài liệu."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(model.allAnnotations, id: \.key) { annotation in
                        Button { model.selectAnnotation(annotation) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("Trang %@ · %@" , String(describing: annotation.pageIndex + 1), String(describing: annotation.typeName))).font(.caption).foregroundStyle(.secondary)
                                Text(annotation.contents.isEmpty ? L("Chú thích trên trang") : annotation.contents).lineLimit(3)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                .background(Color(nsColor: .textBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }.padding(8)
            }
        }
    }

    private func empty(_ title: String, icon: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.title2).foregroundStyle(.secondary)
            Text(title).fontWeight(.medium)
            Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PageThumbnailView: View {
    @Bindable var model: ViewerViewModel
    let index: Int
    let selected: Bool
    /// The last rendered image stays visible while a newer stamp renders, so
    /// an edit does not flash the placeholder.
    @State private var image: NSImage?
    var body: some View {
        let page = model.session.page(at: index)
        let stamp = page.map { model.session.thumbnailStamp(for: $0) }
        let key = page.flatMap { page in stamp.map { ThumbnailCache.key(page: page, stamp: $0) } }
        let shown = key.flatMap { ThumbnailCache.shared.cached($0) } ?? image
        VStack(spacing: 6) {
            Group {
                if let shown {
                    Image(nsImage: shown).resizable().aspectRatio(contentMode: .fit)
                } else if let page {
                    // Same proportions as the page: the list does not jump when images arrive.
                    Color(nsColor: .textBackgroundColor).aspectRatio(Self.aspect(page), contentMode: .fit)
                } else { Image(systemName: "doc").font(.largeTitle).frame(height: 100) }
            }.frame(maxWidth: .infinity).background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? Color.accentColor : .secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
            Text("\(index + 1)").monospacedDigit().foregroundStyle(selected ? Color.accentColor : .primary)
        }.padding(4)
        .task(id: key) {
            guard let page, let stamp, let key else { image = nil; return }
            if let hit = ThumbnailCache.shared.cached(key) { image = hit; return }
            // Render one thumbnail per main-actor turn instead of all visible
            // thumbnails inside a single view update.
            await Task.yield()
            guard !Task.isCancelled, model.session.page(at: index) === page else { return }
            image = ThumbnailCache.shared.thumbnail(page: page, stamp: stamp)
        }
    }
    static func aspect(_ page: PDFPage) -> CGFloat {
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return 0.707 }
        return page.rotation % 180 == 0 ? box.width / box.height : box.height / box.width
    }
}
