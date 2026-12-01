# ViePDF — Kế hoạch kiểm thử

Áp dụng cho **ViePDF 1.0 (58)**. Kết quả lượt cuối: [báo cáo QA build 58](docs/BAO_CAO_QA_BUILD_58.md).

## Kiểm thử chức năng

Mỗi bộ biên dịch mã nguồn app cùng một tệp `tests/*.swift` thành một chương trình riêng, chạy trên PDF mẫu tự sinh và dùng thư mục dữ liệu tạm (không chạm thư viện thật).

```bash
./scripts/test-all.sh
```

Cần `rg` (ripgrep) trên PATH. Chạy từng bộ: `scripts/test-<bộ>.sh`.

| Bộ | Tệp | Số ca | Trọng tâm |
|---|---|---:|---|
| workspace | `WorkspaceRegression.swift` | 321 | tab, bố cục, thanh công cụ, menu, khôi phục phiên, khẳng định các tính năng đã bỏ không quay lại |
| comprehensive | `ComprehensiveQA.swift` | 99 | mở/lưu, chú thích, cắt, hoàn tác, chữ ký vẽ, tự lưu |
| pages | `PageOperationsQA.swift` | 67 | xoay, xóa, chèn, gộp, tách, trích, watermark |
| pro | `ProPDFQA.swift` | 61 | ảnh trực tiếp, PDF tìm kiếm được, trường biểu mẫu lưu/mở lại |
| advanced | `AdvancedPDFQA.swift` | 18 | OCR trên tài liệu hỗn hợp, mã hóa, radio |
| next-stages | `NextStagesQA.swift` | 19 | làm sạch cho che đen, chuẩn bị ảnh OCR, giữ mục lục và cờ trường cũ |
| safety | `DocumentSafetyQA.swift` | 95 | bảo vệ nguồn, bản làm việc, mã băm |
| settings | `SettingsQA.swift` | 61 | cài đặt, ngôn ngữ, khôi phục phiên, mở từ Finder thành tab |
| **Tổng** | | **741** | |

`test-safety.sh` đòi đúng 95 ca (96 khi đặt `VIOPDF_SIGNED_FIXTURE`: thêm ca tạo bản làm việc giữ nguyên byte của PDF đã ký). `tests/WorkingCopyTestSupport.swift` chứa hàm dựng PDF mẫu dùng chung; `tests/OpenPerformanceBenchmark.swift` đo thời gian mở (`scripts/benchmark-open.sh`).

## Kiểm tra độc lập kết quả PDF

Đọc lại PDF do các bộ kiểm thử tạo bằng thư viện khác PDFKit (pypdf, Pillow, Poppler `pdftoppm`):

```bash
python3 scripts/verify-pro-pdfs.py FIXTURE OUT.json
python3 scripts/verify-advanced-pdfs.py FIXTURE OUTDIR
python3 scripts/verify-next-artifacts.py FIXTURE OUTDIR
python3 scripts/verify-safety-artifacts.py FIXTURE OUTDIR
```

`FIXTURE` là thư mục `Evidence:` mà từng bộ in ra. Lượt build 56: 58 PASS / 0 FAIL.

## Kiểm tra giao diện native (Accessibility)

Chạy trên một **bản thử** có bundle riêng (đuôi `.review`, dữ liệu ở `Application Support/VioPDF-QA`), chỉ với PDF mẫu trong `~/Library/VQA41/fixtures`. Không chạy trên bản cài khi có tài liệu thật đang mở.

| Kịch bản | Nội dung |
|---|---|
| `tests/NativeUI/run-settings-session-ax.py` | 16 bước: PDF thứ hai/thứ ba thành tab, thoát rồi mở lại khôi phục tab và trang 4, mở app bằng PDF từ Finder vẫn khôi phục tab cũ và chọn PDF mới, tắt khôi phục thì xóa phiên |
| `tests/NativeUI/run-restore-scenarios.py` | 4 tình huống khôi phục: ⌘Q rồi mở lại; đóng cửa sổ rồi thoát; đóng cửa sổ rồi bấm Dock; tắt đột ngột (`pkill -9`) |
| `drag-escape.swift`, `prepare-drag.swift` | kéo tab rồi Esc giữ nguyên thứ tự; kéo-thả đổi thứ tự |
| `ime-native.swift`, `telex-keys.swift` | gõ Telex trong ô tìm, đổi tab vẫn giữ chữ |
| `VioPDFNativeQA.xcodeproj` | XCTest UI: xuất và Esc, kéo tab, cài đặt, nén/xuất ảnh, OCR, in ra PDF, vòng đời mở từ Finder, Giới thiệu và ⌘Q |

Công cụ AX (`settings-ax.swift`, `prepare-page.swift`) chỉ nhận bundle có trong danh sách cho phép ở đầu tệp. Hướng dẫn chi tiết: [tests/NativeUI/README.md](tests/NativeUI/README.md). Kết quả ghi vào `docs/evidence/native/` (hoặc thư mục `docs/evidence/buildNN/` của lượt phát hành).

## Cổng phát hành

```bash
python3 scripts/verify-release.py APP BUILD
```

14 cổng, chạy trên bản Release, ứng dụng trong DMG và bản đã cài:

| Cổng | Kiểm tra |
|---|---|
| R01 | đúng số build |
| R02 | chữ ký `codesign --deep --strict` hợp lệ |
| R03–R06 | entitlements: sandbox, in, đọc/ghi tệp người dùng chọn, thư mục Tải về |
| R07 | không có `get-task-allow` |
| R08 | hardened runtime |
| R09 | chỉ Apple Silicon (arm64) |
| R10–R12 | tên hiển thị, bundle ID `com.local.mopdf`, tên bundle và tệp chạy ViePDF (bản dựng tạm đặt tên khác sẽ trượt R12) |
| R13 | không còn lệnh Shortcut |
| R14 | không đóng gói PDFium |
