<div align="center">

# ViePDF

**Đọc, chú thích và xử lý PDF ngay trên máy Mac**

Phiên bản 1.0 (58) · macOS 14+ · Apple Silicon · SwiftUI + PDFKit · Tiếng Việt / English

</div>

---

ViePDF là ứng dụng PDF native cho macOS, gọn và nhanh, dành cho công việc đọc và xử lý hồ sơ hằng ngày. Mọi thứ chạy trên máy: không cần mạng, không cần tài khoản. Tệp gốc luôn được giữ nguyên.

## Tính năng

| | |
|---|---|
| 📖 **Đọc** | Tab cho nhiều tài liệu trong một cửa sổ · tìm kiếm · thu phóng · một trang, hai trang, lưới trang · thanh bên Trang / Mục lục / Chú thích · chế độ đêm · nhớ trang đang đọc |
| 🔁 **Mở lại phiên trước** | Mở app là có lại các tab lần trước, kể cả sau khi đóng cửa sổ hay app bị tắt đột ngột · Tệp › Mở gần đây · trang chủ “Tiếp tục đọc” |
| ✏️ **Chú thích** | Đánh dấu, ghi chú, chữ, vẽ tay, hình chữ nhật, hình tròn, chèn ảnh · chữ ký vẽ tay · chọn và di chuyển trực tiếp · hoàn tác / làm lại |
| ⬛ **Che thông tin** | Che đen vùng chọn hoặc mọi kết quả tìm, xuất bản chia sẻ đã che |
| 📄 **Trang** | Xoay, xóa, chèn trang trắng / trang từ PDF / ảnh · gộp, tách, trích trang · watermark · cắt phối cảnh ảnh chụp |
| 🔤 **Nhận dạng chữ (OCR)** | Nhận dạng một trang hoặc cả tài liệu, tạo PDF tìm kiếm được (Vision của Apple, chạy trên máy) |
| 📝 **Biểu mẫu** | Điền trường có sẵn; giữ nguyên trường, cờ bắt buộc/chỉ đọc và mục lục khi lưu |
| 📤 **Xuất** | Bản sao, nén, đặt mật khẩu, xuất ảnh, in |
| 🛡️ **An toàn** | Tệp gốc chỉ đọc · chỉnh sửa trên bản làm việc có mã băm đối chiếu · hỏi trước khi đóng tài liệu chưa lưu |

## Cài đặt

1. Tải `ViePDF-1.0-build58.dmg` ở trang **[Releases](https://github.com/nguyenduchai/ViePDF/releases/latest)**.
2. Mở DMG, kéo **ViePDF** vào **Applications**.
3. **Lần mở đầu tiên:** ViePDF chưa được Apple notarize nên macOS sẽ chặn với thông báo không xác minh được nhà phát triển. Bấm **Xong**, rồi vào **Cài đặt hệ thống › Quyền riêng tư & Bảo mật**, kéo xuống và bấm **Vẫn mở** cạnh dòng nhắc ViePDF, xác nhận bằng mật khẩu máy. Từ lần sau ứng dụng mở bình thường.
4. Tùy chọn: Cài đặt › Chung › đặt ViePDF làm ứng dụng mặc định mở PDF.

Kiểm tra tệp tải về (so với mã SHA-256 ghi trong trang release):

```bash
shasum -a 256 ~/Downloads/ViePDF-1.0-build58.dmg
```

> Yêu cầu máy Mac Apple Silicon (M1 trở lên), macOS 14 trở lên. Bản trên GitHub được ký ad-hoc; cách ký Developer ID và notarize để mở được ngay: xem [RELEASE.md](RELEASE.md#chia-sẻ-cho-máy-khác).

## Phím tắt thường dùng

| Phím | Lệnh | Phím | Lệnh |
|---|---|---|---|
| ⌘O | Mở PDF | ⌘F | Tìm |
| ⌘S | Lưu | ⌘+ / ⌘− / ⌘0 | Phóng to / thu nhỏ / kích thước thật |
| ⇧⌘E | Xuất bản sao | ⌃⌘S | Hiện thanh bên |
| ⌘P | In | ⌥⌘I | Bảng thuộc tính |
| ⌘Z / ⇧⌘Z | Hoàn tác / làm lại | ⇧⌘N | Chế độ đêm |
| ⇧⌘D | Vẽ tay | ⌘R | Xoay trang sang phải |

Danh sách đầy đủ: **Trợ giúp › Phím tắt ViePDF** (⇧⌘/).

## Dữ liệu và quyền riêng tư

- ViePDF chạy trong sandbox của macOS và chỉ mở tệp do bạn chọn.
- PDF giữ nguyên chỗ. App chỉ lưu dấu trỏ tới tệp (bookmark), trang đang đọc và mẫu chữ ký, tại `~/Library/Containers/com.local.mopdf/Data/Library/Application Support/MoPDF/`.
- Không gửi dữ liệu ra ngoài.

## Build từ mã nguồn

Cần Xcode 26 trở lên (đang dùng Xcode 27.2) trên máy Apple Silicon.

```bash
open ViePDF.xcodeproj          # chọn scheme ViePDF, nhấn ⌘R
```

hoặc dòng lệnh:

```bash
xcodebuild -project ViePDF.xcodeproj -scheme ViePDF -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/ViePDF-release \
  CODE_SIGN_IDENTITY=- build
```

Đóng gói một bản phát hành (ký, kiểm 14 cổng, DMG, ZIP mã nguồn): xem [RELEASE.md](RELEASE.md).

## Kiểm thử

```bash
./scripts/test-all.sh          # 741 ca trong 8 bộ; cần ripgrep (rg) trên PATH
```

Kiểm tra giao diện native qua Accessibility và kiểm tra độc lập PDF đầu ra: xem [TESTPLAN.md](TESTPLAN.md).

## Cấu trúc thư mục

```
ViePDF/
├── ViePDF/                 Mã nguồn app
│   ├── Sources/
│   │   ├── App/            Điểm vào, thanh menu, nhận PDF từ Finder
│   │   ├── Core/           Tùy chọn, ngôn ngữ, cầu nối PDFKit
│   │   ├── Domain/         Mô hình dữ liệu
│   │   ├── Data/           Lưu trữ, chú thích, trang, OCR, biểu mẫu, che đen, an toàn
│   │   └── Features/       Cửa sổ và tab, trình xem, cài đặt
│   └── Resources/          Bản dịch tiếng Anh, chuỗi hệ thống vi/en
├── ViePDF.xcodeproj/       Dự án Xcode (scheme ViePDF)
├── tests/                  8 bộ kiểm thử chức năng + NativeUI (Accessibility)
├── scripts/                Kiểm thử, ký, kiểm cổng, đóng gói, đồng bộ bản dịch
├── docs/                   Ghi chú và báo cáo QA của bản hiện tại, bằng chứng kiểm thử
└── dist/                   Gói phát hành: DMG, ZIP mã nguồn, SHA-256 (không đưa vào git)
```

## Tài liệu

| Tệp | Nội dung |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | Kiến trúc, cửa sổ và tab, khôi phục phiên, lưu và an toàn, thanh menu |
| [TESTPLAN.md](TESTPLAN.md) | Các bộ kiểm thử, kiểm tra native, cổng phát hành |
| [RELEASE.md](RELEASE.md) | Quy trình phát hành, chia sẻ cho máy khác, lịch sử các build |
| [AGENTS.md](AGENTS.md) | Quy ước build và giữ một bản chính thức |
| [docs/THAY_DOI_BUILD_58.md](docs/THAY_DOI_BUILD_58.md) | Thay đổi của bản hiện tại |
| [docs/BAO_CAO_QA_BUILD_58.md](docs/BAO_CAO_QA_BUILD_58.md) | Báo cáo kiểm thử bản hiện tại |

## Về tên gọi

Ứng dụng từng mang tên MoPDF rồi VioPDF trước khi thành **ViePDF** (13/11/2026). Bundle ID `com.local.mopdf`, module `MoPDF` và các khóa đã ghi trong PDF được giữ nguyên để không mất thư viện, chữ ký, tùy chọn và tài liệu cũ.

---

<div align="center">
Copyright © 2026 ViePDF — dùng cá nhân.
</div>
