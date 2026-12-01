# ViePDF — Kiến trúc

Trạng thái: **ViePDF 1.0 (58)**, 01/12/2026. Lịch sử thiết kế các build trước nằm trong lịch sử git trên máy phát triển (nhánh `local-history`, commit `3a547dc`).

## Nguyên tắc

- **Native:** SwiftUI cho giao diện, PDFKit (`PDFView`, `PDFDocument`) để hiển thị và ghi PDF, AppKit qua `NSViewRepresentable` khi SwiftUI chưa đủ.
- **Swift 6, kiểm tra concurrency chặt:** `PDFDocument` không `Sendable`, nên mọi truy cập đi qua `@MainActor PDFDocumentSession`.
- **Một target:** thư mục `App / Core / Domain / Data / Features` chia rõ ranh giới mà không cần nhiều module.
- **Chạy trên máy:** không mạng, không đăng nhập. PDF giữ nguyên chỗ; app chỉ lưu bookmark security-scoped và JSON metadata.
- **Bảo vệ bản gốc:** tệp nguồn chỉ đọc; chỉnh sửa diễn ra trên bản làm việc.

## Tên và định danh

Tên hiển thị **ViePDF** (trước: VioPDF, MoPDF). Các định danh sau **giữ nguyên** để không mất thư viện, chữ ký, tùy chọn và tài liệu cũ:

| Thành phần | Giá trị |
|---|---|
| Bundle ID | `com.local.mopdf` |
| Module Swift | `MoPDF` |
| Thư mục dữ liệu | `~/Library/Containers/com.local.mopdf/Data/Library/Application Support/MoPDF/` |
| Khóa ghi trong PDF | `/MoPDF…`, `/VioPDFFormRule` |

Dữ liệu trong thư mục trên: `library.json` (tài liệu gần đây, trang đang đọc), `signatures.json` (mẫu chữ ký vẽ), `reading-session.json` (tab để khôi phục; chỉ bookmark và số trang, không chứa nội dung tài liệu).

## Cây mã nguồn

```
ViePDF/Sources/
  App/       MoPDFApp, AppCommands (thanh menu), ExternalPDFOpenRouter (PDF từ Finder), Notifications
  Core/      AppPreferences, AppLocalization (vi/en), MoLog, PDFError
             Bridge/ PDFDocumentSession, PDFViewWrapper, InkOverlayView, CropOverlayView
  Domain/    Models (LibraryItem), AnnotationTool, ObjectEditing, Reading, UseCases (bookmark)
  Data/      LibraryStore, ThumbnailCache, AnnotationService, EditableObjects, PageOperations,
             CropService, OCRService, OCRImagePreparation, SearchableOCR, FormService, FormPDFWriter,
             OutlineService, RedactionService, PDFCleanup, PDFTextMatcher, SecurityService,
             SignatureStore, DocumentProcessor, DocumentSafety
  Features/
    Library/   LibraryView (cửa sổ chính), DocumentWorkspace, DocumentTabBar, HomeView, WorkspaceResumeStore
    Viewer/    ViewerView/ViewModel, thanh bên (PageListView), lưới trang, công cụ chú thích,
               PageEditor/PageOperations, OCRPanel, FormPanel, SignaturePad, ExportView, Inspector,
               WorkspaceToolbarA (thanh công cụ)
    Settings/  SettingsView, DefaultPDFApplication
ViePDF/Resources/  Localization/en.json (nguồn bản dịch), en.lproj, vi.lproj
```

## Cửa sổ, tab và khôi phục phiên

- **Một cửa sổ, nhiều tab.** `DocumentWorkspace` giữ các `ViewerViewModel` theo thứ tự tab; `DocumentTabBar` hiện khi có từ hai tài liệu. Không có lệnh Cửa sổ mới.
- **Mở từ Finder:** `AppDelegate` nhận tệp, `ExternalPDFOpenRouter` xếp hàng rồi đưa vào cửa sổ hiện có. Tệp đã mở thì chỉ chuyển tới tab đó.
- **Khôi phục tab** (`WorkspaceResumeStore`, `WorkspaceOpeningPlan`):
  - Phiên được ghi mỗi khi danh sách tab, tab đang chọn hoặc trang thay đổi (gom 0,5 giây), khi đóng cửa sổ và khi thoát. App bị tắt đột ngột vẫn giữ tab mới nhất.
  - Chỉ cửa sổ đã hiện trên màn hình mới nhận phiên: khi macOS mở app bằng một tệp, SwiftUI có thể tạo trước rồi hủy một cửa sổ ẩn.
  - Cửa sổ nhận phiên là “chủ” (`owns`). Khi nó đóng, phiên được giữ và `release`; cửa sổ mở kế tiếp (Dock, Tệp › Mở, PDF từ Finder) khôi phục lại.
  - Mở app bằng PDF từ Finder: tab cũ giữ thứ tự, PDF mới xếp cuối và được chọn.
  - Thoát khi không còn cửa sổ thì không ghi đè phiên. Tắt “Khôi phục tab khi mở ứng dụng” thì phiên bị xóa.
- **Trang chủ** (`HomeView`): “Tiếp tục đọc” với mọi tài liệu từng mở; Tệp › Mở gần đây liệt kê 10 tài liệu. Tệp đã dời hoặc xóa thì app hỏi chọn lại.
- **Thanh công cụ:** kiểu `.unified`, tiêu đề và phụ đề hệ thống, mỗi điều khiển một `ToolbarItem` (dựng theo VieFinder).

## Đọc và chỉnh sửa

- **Đọc:** tìm, thu phóng, một trang / hai trang / lưới trang, thanh bên Trang · Mục lục · Chú thích, chế độ đêm, nhớ trang đang đọc. `SourceProtectedPDFView.pendingInitialPageIndex` giữ trang khôi phục cho tới khi bố cục đầu tiên sẵn sàng.
- **Chú thích:** đánh dấu đoạn chọn, ghi chú, chữ, vẽ tay, chữ nhật, hình tròn, ảnh, chữ ký vẽ; chọn và di chuyển đối tượng trực tiếp; hoàn tác/làm lại.
- **Che đen:** `RedactionService` cùng `PDFCleanupService` và `PageRasterizer` tạo bản chia sẻ đã che (raster hóa trang bị che).
- **Trang:** xoay, xóa, chèn (trang trắng, trang từ PDF, ảnh), gộp, tách, trích, watermark, cắt phối cảnh.
- **OCR** (Vision): nhận dạng trang này hoặc cả tài liệu, tạo PDF tìm kiếm được.
- **Biểu mẫu:** điền trường có sẵn. `FormPDFWriter` giữ trường do bản cũ tạo, khóa `/VioPDFFormRule`, cờ bắt buộc/chỉ đọc (`FormFieldFlags`) và mục lục (`PDFIncrementalEditor.writeOutlines`).
- **Xuất:** bản sao, nén, đặt mật khẩu, ảnh, in.

## Lưu và an toàn

`PDFDocumentSession` mở nguồn chỉ đọc. `DocumentSafety` tạo bản làm việc và `DocumentWorkingRecord` (đường dẫn, mã băm nguồn và bản làm việc); tự lưu chỉ ghi vào bản làm việc. Trường `events` còn trong định dạng để đọc hồ sơ cũ nhưng không ghi thêm. Thoát hoặc đóng cửa sổ khi còn thay đổi chưa lưu luôn hỏi Lưu tất cả / Đóng không lưu / Hủy.

## Thanh menu

| Menu | Lệnh |
|---|---|
| Tệp | Mở… ⌘O · Mở gần đây ▸ — Tạo bản làm việc… · Lưu ⌘S — Xuất bản sao… ⇧⌘E — In… ⌘P |
| Sửa | Hoàn tác ⌘Z · Làm lại ⇧⌘Z — Tìm… ⌘F · Che đen mọi kết quả tìm |
| Xem | Tác vụ ▸ · Thanh bên ▸ · Hiện thanh bên ⌃⌘S · Bảng thuộc tính ⌥⌘I — Phóng to ⌘+ · Thu nhỏ ⌘− · Kích thước thật ⌘0 · Vừa chiều rộng — Chế độ đêm ⇧⌘N |
| Chú thích | Các công cụ chú thích |
| Trang | Xoay phải ⌘R · Xóa trang đã chọn — Chèn ▸ · Gộp PDF… · Tách PDF… · Trích trang đã chọn… · Watermark… · Cắt phối cảnh — Nhận dạng trang này · Nhận dạng toàn tài liệu · Tạo PDF tìm kiếm được… |
| Công cụ | Điền biểu mẫu · Mẫu chữ ký vẽ… |
| Cửa sổ | Chuyển tới tab ▸ |
| Trợ giúp | Phím tắt ViePDF ⇧⌘/ |

## Ngôn ngữ

`AppLocalization` cung cấp `vi` / `en` / theo hệ thống và hàm `L(...)`. Chuỗi gốc là tiếng Việt; `Resources/Localization/en.json` là bảng dịch tiếng Anh. `scripts/sync-localizations.py` sinh `Localizable.strings` và `InfoPlist.strings` cho cả hai ngôn ngữ. Đổi ngôn ngữ dựng lại nhãn mà không làm mất tài liệu đang mở.

## Phát hành

Xem [RELEASE.md](RELEASE.md). Tóm tắt: build Release → `scripts/sign-release.sh` → `scripts/verify-release.py APP BUILD` (14 cổng; R12 tên bundle, R13 không còn lệnh Shortcut, R14 không đóng gói PDFium) → `scripts/export-workspace.sh` (DMG) → `scripts/make-source-zip.py BUILD`.
