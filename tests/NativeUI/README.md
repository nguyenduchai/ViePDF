# Kiểm tra giao diện native

Các kịch bản ở đây điều khiển ViePDF thật qua Accessibility (AX) và sự kiện bàn phím/chuột của macOS. Chúng chạy trên một **bản thử** có bundle riêng, không đụng bản cài hay dữ liệu thật.

## Chuẩn bị

1. **Build bản thử** với bundle riêng (dữ liệu tự tách sang `Application Support/VioPDF-QA`):
   ```bash
   xcodebuild -project ViePDF.xcodeproj -target ViePDF -configuration Debug \
     PRODUCT_BUNDLE_IDENTIFIER=com.local.mopdf.settings43.review \
     CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
     SYMROOT=/tmp/viepdf-review build
   ```
2. **Biên dịch công cụ AX:** `swiftc -O settings-ax.swift -o /tmp/viopdf-settings-ax` và `swiftc -O prepare-page.swift -o /tmp/viopdf-settings-page`. Mỗi công cụ chỉ nhận bundle có trong danh sách cho phép ở đầu tệp; dùng bundle khác thì sửa danh sách đó trong bản sao.
3. **Cấp quyền Accessibility** cho Terminal hoặc chương trình chạy kịch bản.
4. **Tệp mẫu:** PDF tên tiếng Việt trong `~/Library/VQA41/fixtures/tabs` (`01 Hồ sơ A.pdf`, `02 Hồ sơ B.pdf`, `03 Biên bản làm việc.pdf`…). Kịch bản chỉ đọc chúng.

Đường dẫn app, bundle và công cụ được ghi ở đầu mỗi kịch bản; sửa trong một bản sao khi dùng bản thử khác.

## Kịch bản

| Tệp | Kiểm tra |
|---|---|
| `run-settings-session-ax.py` | 16 bước: PDF thứ hai/thứ ba thành tab, thoát rồi mở lại khôi phục tab và trang 4, mở app bằng PDF từ Finder vẫn khôi phục tab cũ và chọn PDF mới, tắt khôi phục thì xóa phiên |
| `run-restore-scenarios.py THƯ_MỤC` | 4 tình huống khôi phục tab: ⌘Q; đóng cửa sổ rồi thoát; đóng cửa sổ rồi bấm Dock; tắt đột ngột. `THƯ_MỤC` chứa `review.app` và `viopdf-settings-ax` |
| `run-settings-ax.py`, `run-installed-settings-smoke.py` | Cài đặt và ngôn ngữ; kiểm tra nhanh bản cài (chỉ khi phiên đang mở toàn tệp mẫu) |
| `drag-escape.swift`, `prepare-drag.swift` | Kéo tab rồi Esc giữ nguyên thứ tự; kéo-thả đổi thứ tự |
| `ime-native.swift`, `telex-keys.swift`, `input-source.swift` | Gõ Telex trong ô tìm, đổi tab vẫn giữ chữ, trả lại bộ gõ ban đầu |
| `cold-launch.swift`, `focus-qa.swift`, `window-layout.swift` | Khởi động lạnh, mở lại sau khi đóng cửa sổ, tiêu điểm, bố cục cửa sổ |
| `set-field.swift` | Đặt và đọc lại ô đường dẫn/tên trong hộp thoại tệp qua AX |
| `VioPDFNativeQA.xcodeproj` + `run-native-tests.py` | XCTest UI: xuất và Esc, kéo tab, hình học thanh tab, cài đặt, xuất PDF/nén/ảnh, OCR, in ra PDF, vòng đời mở từ Finder, Giới thiệu và ⌘Q. `--installed` chạy trên `/Applications/ViePDF.app` |

Kết quả ghi vào `docs/evidence/native/` (tự tạo khi chạy).

## Nguyên tắc

- Chỉ thoát bản thử hoặc phiên chỉ có tệp mẫu; giữ nguyên tài liệu và tùy chọn thật.
- Không bấm In thật trong hộp thoại in, chỉ dùng “Save as PDF”.
- Ghi lại cả lần chạy lỗi; tách lỗi do công cụ/thiết lập khỏi lỗi của app.
- Kết quả của build này không dùng làm bằng chứng cho build khác.
