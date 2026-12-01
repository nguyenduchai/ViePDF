import SwiftUI
import UniformTypeIdentifiers

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, reading, annotations, ocr, files, about
    var id: Self { self }
    var title: String {
        switch self {
        case .general: L("Chung")
        case .reading: L("Đọc & tab")
        case .annotations: L("Chú thích")
        case .ocr: L("OCR & xuất")
        case .files: L("Tệp & dữ liệu")
        case .about: L("Giới thiệu")
        }
    }
    var subtitle: String {
        switch self {
        case .general: L("Ngôn ngữ, giao diện và cách mở tài liệu.")
        case .reading: L("Thiết lập cách đọc và sắp xếp tài liệu.")
        case .annotations: L("Giá trị mặc định cho chữ, hình và nét vẽ.")
        case .ocr: L("Nhận dạng văn bản và tạo tệp kết quả.")
        case .files: L("Lưu thay đổi, tìm kiếm và sao lưu dữ liệu.")
        case .about: L("Thông tin phiên bản và phím tắt.")
        }
    }
    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .reading: "book"
        case .annotations: "pencil.tip"
        case .ocr: "text.viewfinder"
        case .files: "folder"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @State private var category: SettingsCategory? = .general
    @AppStorage("rememberLastPage") private var rememberLastPage = true
    @AppStorage("autosave") private var autosave = true
    @AppStorage("defaultZoom") private var defaultZoom = 0
    @AppStorage("displayMode") private var displayMode = "single"
    @AppStorage("nightMode") private var nightMode = false
    @AppStorage("defaultQuality") private var quality = "medium"
    @AppStorage("defaultImageFormat") private var imageFormat = "png"
    @AppStorage("defaultOCRLanguage") private var ocrLanguage = "vietnameseEnglish"
    @AppStorage("appAppearance") private var appearance = "system"
    @AppStorage("restoreTabs") private var restoreTabs = true
    @AppStorage("sidebarOnOpen") private var sidebarOnOpen = "remember"
    @AppStorage("rememberAnnotationTool") private var rememberTool = true
    @AppStorage("defaultInkColor") private var inkColor = "#E64048"
    @AppStorage("defaultInkWidth") private var inkWidth = 3.0
    @AppStorage("defaultTextSize") private var textSize = 14.0
    @AppStorage("exportDirectoryPolicy") private var exportDirectoryPolicy = "ask"
    @State private var defaultPDF = DefaultPDFApplication()
    @State private var notice: String?
    @State private var showDefaultPDFPicker = false
    @State private var confirmReset = false
    private var current: SettingsCategory { category ?? .general }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Label("ViePDF", systemImage: "doc.richtext.fill").font(.title3.weight(.semibold))
                    .padding(.horizontal, 18).padding(.top, 22)
                List(SettingsCategory.allCases, selection: $category) { item in
                    Label(item.title, systemImage: item.symbol).padding(.vertical, 6).tag(item)
                        .accessibilityIdentifier("settings.category.\(item.rawValue)")
                }.listStyle(.sidebar).scrollDisabled(true)
                Text("ViePDF · \(version)").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.bottom, 16)
            }.frame(width: 185).background(.bar)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(current.title).font(.title2.weight(.semibold))
                    Text(current.subtitle).font(.callout).foregroundStyle(.secondary)
                }.padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 10)
                Form { settingsContent }.formStyle(.grouped).toggleStyle(.switch)
                Divider()
                Label(notice ?? L("Thay đổi được lưu tự động"), systemImage: "checkmark")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.vertical, 12)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 780, idealWidth: 840, maxWidth: 1100, minHeight: 620, idealHeight: 700)
        .navigationTitle(L("Cài đặt")).accessibilityIdentifier("settings.window")
        .onAppear { defaultPDF.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in defaultPDF.refresh() }
        .onChange(of: appearance) { _, _ in AppPreferences.applyAppearance() }
        .onChange(of: inkColor) { _, _ in NotificationCenter.default.post(name: .annotationDefaultsDidChange, object: nil) }
        .onChange(of: inkWidth) { _, _ in NotificationCenter.default.post(name: .annotationDefaultsDidChange, object: nil) }
        .onChange(of: restoreTabs) { _, enabled in if !enabled { WorkspaceResumeStore.clear() } }
        .confirmationDialog(L("Đặt lại tất cả cài đặt?"), isPresented: $confirmReset, titleVisibility: .visible) {
            Button(L("Đặt lại"), role: .destructive) {
                AppPreferences.reset(); AppLocalization.shared.language = "vi"; AppPreferences.applyAppearance()
                notice = L("Đã khôi phục tùy chọn. Tài liệu và chữ ký được giữ nguyên.")
            }
            Button(L("Hủy"), role: .cancel) { }
        } message: { Text(L("Chỉ khôi phục tùy chọn. Không xóa tài liệu, thư viện hoặc chữ ký.")) }
        .fileImporter(isPresented: $showDefaultPDFPicker, allowedContentTypes: [.pdf], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessing = url.startAccessingSecurityScopedResource()
                NSWorkspace.shared.activateFileViewerSelecting([url])
                if accessing { url.stopAccessingSecurityScopedResource() }
            }
        }
    }
    @ViewBuilder private var settingsContent: some View {
        switch current {
        case .general: generalSettings
        case .reading: readingSettings
        case .annotations: annotationSettings
        case .ocr: processingSettings
        case .files: fileSettings
        case .about: aboutSettings
        }
    }
    private var generalSettings: some View {
        Group {
            Section(L("Ngôn ngữ & giao diện")) {
                Picker(L("Ngôn ngữ ứng dụng"), selection: Binding(get: { AppLocalization.shared.language }, set: {
                    AppLocalization.shared.language = $0
                    notice = L("Giao diện đã cập nhật. Một số hộp thoại macOS cập nhật ở lần mở ứng dụng tiếp theo.")
                })) {
                    Text(L("Theo hệ thống")).tag("system"); Text(L("Tiếng Việt")).tag("vi"); Text("English").tag("en")
                }.accessibilityIdentifier("settings.language")
                Picker(L("Giao diện"), selection: $appearance) {
                    Text(L("Hệ thống")).tag("system"); Text(L("Sáng")).tag("light"); Text(L("Tối")).tag("dark")
                }.pickerStyle(.segmented).accessibilityIdentifier("settings.appearance")
            }
            Section(L("Mở tài liệu")) {
                Toggle(L("Khôi phục tab khi mở ứng dụng"), isOn: $restoreTabs).accessibilityIdentifier("settings.restore-tabs")
            }
            Section(L("Ứng dụng PDF mặc định")) {
                LabeledContent(L("Mở tệp PDF bằng"), value: defaultPDF.currentApplicationName).accessibilityIdentifier("pdf-default-app.status")
                if defaultPDF.isDefault {
                    Label(L("ViePDF đang là ứng dụng mặc định"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button(L("Đặt ViePDF làm mặc định")) { Task { await defaultPDF.makeDefault() } }
                        .disabled(defaultPDF.isChanging).accessibilityIdentifier("pdf-default-app.make-default")
                }
                if defaultPDF.isChanging { ProgressView(L("Đang chờ macOS xác nhận…")) }
                if let text = defaultPDF.notice { Text(text).font(.caption).foregroundStyle(.secondary) }
                Button(L("Kiểm tra lại")) { defaultPDF.refresh() }.disabled(defaultPDF.isChanging).accessibilityIdentifier("pdf-default-app.refresh")
                DisclosureGroup(L("Đặt ứng dụng mặc định trong Finder"), isExpanded: $defaultPDF.showFinderGuide) {
                    Text(L("Chọn một PDF trong Finder → ⌘I → Mở bằng ViePDF → Thay đổi tất cả…")).font(.caption).foregroundStyle(.secondary)
                    Button(L("Chọn PDF để hiện trong Finder…")) { showDefaultPDFPicker = true }
                }
            }
        }
    }
    private var readingSettings: some View {
        Group {
            Section(L("Trang & thu phóng")) {
                Picker(L("Hiển thị trang"), selection: $displayMode) {
                    Text(L("Một trang")).tag("single"); Text(L("Hai trang")).tag("twoUp")
                }.accessibilityIdentifier("settings.page-layout")
                Picker(L("Thu phóng mặc định"), selection: $defaultZoom) {
                    Text(L("Tự động")).tag(0); Text(L("Vừa chiều rộng")).tag(-1)
                    Text("100%").tag(100); Text("150%").tag(150); Text("200%").tag(200)
                }.accessibilityIdentifier("settings.zoom")
                Toggle(isOn: $nightMode) {
                    Text(L("Đảo màu trang PDF")); Text(L("Giúp đọc ban đêm; ảnh cũng bị đảo màu.")).font(.caption).foregroundStyle(.secondary)
                }.accessibilityIdentifier("settings.invert-page")
            }
            Section(L("Vị trí đọc & thanh bên")) {
                Toggle(L("Nhớ trang đang đọc"), isOn: $rememberLastPage).accessibilityIdentifier("settings.remember-page")
                Picker(L("Thanh bên khi mở tài liệu"), selection: $sidebarOnOpen) {
                    Text(L("Nhớ trạng thái trước")).tag("remember"); Text(L("Luôn hiện")).tag("show"); Text(L("Luôn ẩn")).tag("hide")
                }.accessibilityIdentifier("settings.sidebar-mode")
                LabeledContent(L("Hiển thị tab"), value: L("Ưu tiên tab đang đọc"))
            }
        }
    }
    private var annotationSettings: some View {
        Group {
            Section(L("Công cụ")) {
                Toggle(L("Nhớ công cụ vừa dùng"), isOn: $rememberTool).accessibilityIdentifier("settings.remember-tool")
            }
            Section(L("Nét vẽ mặc định")) {
                ColorPicker(L("Màu nét"), selection: Binding(get: { Color(nsColor: AppPreferences.inkColor()) }, set: { inkColor = AppPreferences.colorHex(NSColor($0)) }), supportsOpacity: false)
                    .accessibilityIdentifier("settings.ink-color")
                Picker(L("Độ dày nét"), selection: $inkWidth) {
                    if ![1.0, 2, 3, 4, 5, 6, 8, 10].contains(inkWidth) { Text("\(inkWidth, specifier: "%.1f") pt").tag(inkWidth) }
                    ForEach([1.0, 2, 3, 4, 5, 6, 8, 10], id: \.self) { Text("\(Int($0)) pt").tag($0) }
                }.accessibilityIdentifier("settings.ink-width")
                HStack(spacing: 14) {
                    Capsule().fill(Color(nsColor: AppPreferences.inkColor())).frame(width: 68, height: inkWidth)
                    Text(L("Áp dụng cho nét mới; nét cũ giữ nguyên.")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("Văn bản mặc định")) {
                Picker(L("Cỡ chữ"), selection: $textSize) {
                    if ![8.0, 10, 12, 14, 16, 18, 24, 36].contains(textSize) { Text("\(textSize, specifier: "%.1f") pt").tag(textSize) }
                    ForEach([8.0, 10, 12, 14, 16, 18, 24, 36], id: \.self) { Text("\(Int($0)) pt").tag($0) }
                }.accessibilityIdentifier("settings.text-size")
            }
        }
    }
    private var processingSettings: some View {
        Group {
            Section {
                Picker(L("Ngôn ngữ OCR"), selection: $ocrLanguage) {
                    ForEach(OCRLanguage.allCases) { Text($0.title).tag($0.rawValue) }
                }.accessibilityIdentifier("settings.ocr-language")
            } header: { Text(L("Nhận dạng văn bản")) } footer: { Text(L("Độc lập với ngôn ngữ giao diện.")) }
            Section(L("Tệp kết quả")) {
                Picker(L("Mức nén mặc định"), selection: $quality) {
                    ForEach(CompressQuality.allCases) { Text($0.title).tag($0.rawValue) }
                }.accessibilityIdentifier("settings.compression")
                Picker(L("Định dạng ảnh xuất"), selection: $imageFormat) {
                    Text("PNG").tag("png"); Text("JPEG").tag("jpeg")
                }.accessibilityIdentifier("settings.image-format")
                Picker(L("Thư mục xuất"), selection: $exportDirectoryPolicy) {
                    Text(L("Hỏi mỗi lần")).tag("ask"); Text(L("Thư mục dùng gần nhất")).tag("recent")
                }.accessibilityIdentifier("settings.export-directory")
            }
        }
    }
    private var fileSettings: some View {
        Group {
            Section(L("Lưu thay đổi")) {
                Toggle(isOn: $autosave) {
                    Text(L("Tự động lưu khi chỉnh sửa")); Text(L("Chỉ lưu bản làm việc, không ghi đè tệp nguồn.")).font(.caption).foregroundStyle(.secondary)
                }.accessibilityIdentifier("settings.autosave")
            }
            Section(L("Bảo trì")) {
                Button(L("Đặt lại cài đặt…"), role: .destructive) { confirmReset = true }.accessibilityIdentifier("settings.reset")
            }
        }
    }
    private var version: String {
        "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))"
    }
    private var aboutSettings: some View {
        Group {
            Section {
                Label("ViePDF", systemImage: "doc.richtext.fill").font(.title.weight(.semibold)).padding(.vertical, 8)
                LabeledContent(L("Phiên bản"), value: version)
                Text(L("Ứng dụng PDF cho macOS. Xử lý tài liệu ngay trên máy.")).foregroundStyle(.secondary)
            }
            Section(L("Phím tắt thường dùng")) {
                LabeledContent(L("Mở tệp"), value: "⌘O"); LabeledContent(L("Tìm trong tài liệu"), value: "⌘F")
                LabeledContent(L("Lưu"), value: "⌘S"); LabeledContent(L("Tab mới"), value: "⌘T")
                LabeledContent(L("Cài đặt"), value: "⌘,")
            }
        }
    }
}
