# ViePDF — Phát hành

Bản hiện tại: **ViePDF 1.0 (58)**, cài ngày 01/12/2026 tại `/Applications/ViePDF.app`. Quy tắc giữ bản: [AGENTS.md](AGENTS.md).

## Quy trình một bản mới

1. **Tăng số build:** `CURRENT_PROJECT_VERSION` trong `ViePDF.xcodeproj/project.pbxproj` (Info.plist đọc từ `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`).
2. **Kiểm thử:** `./scripts/test-all.sh` (741 ca) và các kịch bản native liên quan ([TESTPLAN.md](TESTPLAN.md)).
3. **Build Release** vào thư mục tạm (không đặt trong thư mục đồng bộ iCloud, vì thuộc tính mở rộng làm hỏng chữ ký):
   ```bash
   xcodebuild -project ViePDF.xcodeproj -scheme ViePDF -configuration Release \
     -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/ViePDF-release \
     CODE_SIGN_IDENTITY=- build
   ```
4. **Ký và kiểm cổng:**
   ```bash
   scripts/sign-release.sh /tmp/ViePDF-release/Build/Products/Release/ViePDF.app
   python3 scripts/verify-release.py /tmp/ViePDF-release/Build/Products/Release/ViePDF.app NN
   ```
5. **Tạo DMG:** `scripts/export-workspace.sh APP` → `dist/ViePDF-1.0-buildNN.dmg`. Script chỉ xuất gói: không dừng app đang chạy, không cài đè.
6. **Cài có đường lui:** chép app từ DMG thành bản tạm trong `/Applications`, kiểm cổng, cất bản cũ sang chỗ khác, đổi tên bản mới thành `ViePDF.app`, kiểm lại 14/14 và mục Giới thiệu. Chỉ cài khi ViePDF không chạy; không buộc thoát khi còn tài liệu chưa lưu.
7. **Gói bàn giao:** `python3 scripts/make-source-zip.py NN`, rồi trong `dist/`:
   ```bash
   shasum -a 256 ViePDF-1.0-buildNN.dmg ViePDF-1.0-buildNN-source.zip > ViePDF-1.0-buildNN.sha256
   ```
8. **Tài liệu:** `docs/THAY_DOI_BUILD_NN.md`, `docs/BAO_CAO_QA_BUILD_NN.md`, bằng chứng trong `docs/evidence/buildNN/`, thêm một dòng vào bảng lịch sử bên dưới.
9. **Dọn:** khi bản mới chạy đúng, chuyển bản cũ, gói cũ, bản thử và cache build vào Thùng rác (không tự làm trống). `dist/` chỉ còn DMG, ZIP mã nguồn và SHA-256 của bản hiện tại.

`scripts/package.sh` gộp bước 3–5 trong một lệnh. **`scripts/release.sh` gộp bước 1 và 3–9 cùng phần phát hành GitHub** (bước 2 qua `RUN_TESTS=1`, tài liệu bước 8 vẫn viết tay trước khi chạy); xem trước bằng `DRY_RUN=1 scripts/release.sh`.

## Phát hành trên GitHub

Repo công khai: <https://github.com/nguyenduchai/ViePDF>. DMG trên trang Releases được **ký ad-hoc** (không gắn email hay mã đội Apple) từ đúng ứng dụng trong gói chính thức, kiểm lại 14/14 cổng; người tải phải bấm “Vẫn mở” trong Quyền riêng tư & Bảo mật ở lần đầu. Gói trong `dist/` giữ nguyên chữ ký Apple Development để dùng trên máy phát triển. Repo GitHub chỉ chứa trạng thái mã hiện tại; lịch sử đầy đủ giữ ở nhánh `local-history` trên máy.

```bash
codesign --force --deep --preserve-metadata=entitlements --options runtime --sign - ViePDF.app
gh release create v1.0-buildNN ViePDF-1.0-buildNN.dmg --title "ViePDF 1.0 (NN)" --notes-file NOTES.md
```

## Chia sẻ cho máy khác

Để máy khác mở được mà Gatekeeper không chặn:

1. Tham gia Apple Developer Program, tạo chứng chỉ **Developer ID Application**.
2. Ký và đóng DMG:
   ```bash
   DEVELOPER_ID="Developer ID Application: Tên (TEAMID)" ./scripts/package.sh
   ```
3. Notarize (cần mật khẩu riêng cho ứng dụng từ appleid.apple.com):
   ```bash
   NOTARIZE=1 APPLE_ID="..." TEAM_ID="TEAMID" APP_PASSWORD="..." ./scripts/package.sh
   ```
   Script chạy `notarytool submit --wait` rồi `stapler staple`.
4. Kiểm tra: `spctl -a -vvv -t install ViePDF.app` báo `accepted`; `stapler validate` trên DMG đạt.

## Ghi chú kỹ thuật

- Sandbox bật; entitlements: tệp người dùng chọn (đọc/ghi), thư mục Tải về (đọc/ghi), in.
- Hardened runtime bật; Release không có `get-task-allow`.
- Chỉ Apple Silicon (arm64), macOS 14 trở lên.
- Không phát hành qua Mac App Store.

## Lịch sử

Chi tiết từng build trước 58 nằm trong lịch sử git trên máy phát triển (nhánh `local-history`, commit `3a547dc`).

| Build | Thay đổi chính |
|---:|---|
| 58 | Sửa khôi phục tab: lưu phiên ngay khi thay đổi, giữ tab khi đóng cửa sổ, chịu được tắt đột ngột |
| 57 | Mở lại tab trước đó cả khi mở app bằng PDF từ Finder; menu Tệp › Mở gần đây |
| 56 | Bỏ 18 tính năng ít dùng (đọc to, PDFium, ký số, biểu mẫu nâng cao, Office, Shortcut, Spotlight, sao lưu, so sánh, hàng loạt, đánh số, nhiều cửa sổ, thư viện/yêu thích, lịch sử xử lý…) |
| 55 | Thanh công cụ dựng theo VieFinder |
| 54 | Cửa sổ kiểu trình xem PDF của macOS |
| 53 | Bố cục chia cột native |
| 52 | Thanh công cụ và tiêu đề cân đối |
| 51 | Thanh công cụ rộng rãi, tiêu đề hai dòng |
| 50 | Trang chủ mới, số trang theo khi cuộn |
| 49 | Liquid Glass native |
| 48 | Giao diện tối giản |
| 47 | Thanh menu gọn, mỗi lệnh một chỗ |
| 46 | Hoàn thiện các đợt A–D |
| 45 | Đổi tên thành ViePDF |
| 44 | Hiệu năng, giao diện theo tác vụ |
| 43 | Cài đặt theo danh mục, giao diện Việt/Anh, khôi phục phiên |
| 42 | Sửa tab lấn nút cửa sổ và toàn màn hình |
| 41 | Kéo tab native |
| 40 | Ưu tiên tab đang đọc |
| 39 | Thanh tab một hàng phẳng |
| 38 | Menu gọn |
| 37 | Sửa mở tệp từ Finder phải bấm Dock |
| 36 | Tối ưu tốc độ mở PDF |
| 35 | Mở trực tiếp tệp, tab độc lập |
| 34 | Tinh gọn theo tác vụ, bảo vệ bản gốc |
| 33 | Biểu mẫu, chứng thư, làm sạch |
| 32 | OCR hàng loạt, so sánh scan |
| 31 | Ảnh trực tiếp, PDF tìm kiếm được, tạo biểu mẫu |
| 30 | Tách PDF, chèn PDF và ảnh thành trang |
| 29 | Đổi tên MoPDF thành VioPDF |
| 28 | Đặt làm ứng dụng mặc định mở PDF |
| 27 | Kiểm thử toàn diện và sửa lỗi |
| 26 | Chỉnh sửa đối tượng trực tiếp |
| 25 | Gói DMG đầu tiên |
