<div align="center">

<img src="docs/images/app-icon.png" width="128" alt="Biểu tượng ViePDF">

# ViePDF

**Ứng dụng PDF native cho macOS — đọc, chú thích, che thông tin, sắp xếp trang và nhận dạng chữ, không bao giờ sửa tệp gốc.**

![Phiên bản](https://img.shields.io/badge/phi%C3%AAn%20b%E1%BA%A3n-1.0%20(build%2058)-blue)
![macOS](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555?logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20PDFKit-orange?logo=swift)
![Kiểm thử](https://img.shields.io/badge/ki%E1%BB%83m%20th%E1%BB%AD-741%20PASS-brightgreen)
![Ngôn ngữ](https://img.shields.io/badge/giao%20di%E1%BB%87n-Ti%E1%BA%BFng%20Vi%E1%BB%87t%20%7C%20English-lightgrey)

[**⬇️ Tải ViePDF cho macOS**](https://github.com/nguyenduchai/ViePDF/releases/latest)

<img src="docs/images/document-view.png" width="820" alt="ViePDF đang mở tài liệu theo tab, thanh bên ảnh thu nhỏ trang">

</div>

---

## Tải về và cài đặt

1. Tải tệp `ViePDF-<phiên bản>.dmg` tại [Releases](https://github.com/nguyenduchai/ViePDF/releases/latest).
2. Mở DMG, kéo **ViePDF** vào thư mục **Applications**.
3. Mở ViePDF lần đầu. Vì ứng dụng được ký ad-hoc và chưa notarize với Apple, macOS sẽ báo không xác minh được nhà phát triển. Bấm **Xong**, rồi vào **Cài đặt hệ thống → Quyền riêng tư & Bảo mật**, cuộn xuống và bấm **Vẫn mở** cạnh dòng ViePDF. Từ lần sau ứng dụng mở bình thường.

   Hoặc gỡ cờ cách ly bằng Terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/ViePDF.app
   ```

4. Đặt làm ứng dụng mặc định mở PDF (tùy chọn): **ViePDF → Cài đặt → Chung**.

> [!NOTE]
> Bản phát hành chạy trên **macOS 14 trở lên, máy Mac Apple Silicon** (M1 trở lên). Trang release ghi mã SHA-256 để đối chiếu: `shasum -a 256 ~/Downloads/ViePDF-*.dmg`.

## Giới thiệu

ViePDF mở nhiều tài liệu trong một cửa sổ theo tab, giống trình duyệt: đọc, tìm, ghi chú, ký, che thông tin rồi xuất bản sao để chia sẻ. Ứng dụng phục vụ công việc đọc và xử lý hồ sơ hằng ngày, nên **tệp gốc luôn chỉ đọc** — mọi thay đổi nằm trong bản làm việc riêng, có mã băm để đối chiếu.

Mọi thứ chạy trên máy: không mạng, không tài khoản, không gửi dữ liệu ra ngoài. Nhận dạng chữ dùng Vision của Apple ngay trên máy.

<div align="center">
<img src="docs/images/home-screen.png" width="640" alt="Trang chủ ViePDF với danh sách Tiếp tục đọc">
</div>

## Tính năng chính

| | Tính năng | Mô tả |
|---|---|---|
| 📑 | **Nhiều tab** | Mỗi tài liệu một tab trong một cửa sổ; kéo-thả đổi thứ tự; mở từ Finder vào tab mới, chống mở trùng |
| ↩️ | **Mở lại phiên trước** | Mở app là có lại các tab và trang đang đọc, kể cả sau khi đóng cửa sổ hay app bị tắt đột ngột; trang chủ “Tiếp tục đọc”; Tệp › Mở gần đây |
| 📖 | **Đọc thoải mái** | Một trang, hai trang, lưới trang; thanh bên Trang / Mục lục / Chú thích; thu phóng; chế độ đêm |
| 🔎 | **Tìm kiếm** | Danh sách kết quả theo trang; chuyển qua từng kết quả, kết quả đang chọn được tô ngay trên trang |
| ✏️ | **Chú thích** | Đánh dấu đoạn văn, ghi chú, chữ, vẽ tay, hình chữ nhật, hình tròn, chèn ảnh; chọn, di chuyển, hoàn tác/làm lại |
| ✍️ | **Chữ ký** | Lưu mẫu chữ ký vẽ tay và đặt lên trang |
| ⬛ | **Che thông tin** | Che đen vùng chọn hoặc mọi kết quả tìm; bản chia sẻ được raster hóa để không còn chữ bên dưới |
| 📄 | **Sắp xếp trang** | Xoay, xóa, chèn trang trắng / trang từ PDF / ảnh; gộp, tách, trích trang; watermark; cắt phối cảnh ảnh chụp |
| 🔤 | **Nhận dạng chữ (OCR)** | Một trang hoặc cả tài liệu; tạo PDF tìm kiếm được |
| 📝 | **Biểu mẫu** | Điền trường có sẵn; giữ nguyên trường, cờ bắt buộc/chỉ đọc và mục lục khi lưu |
| 📤 | **Xuất** | Bản sao, nén dung lượng, đặt mật khẩu, xuất ảnh, in |
| 🛡️ | **An toàn** | Nguồn chỉ đọc, bản làm việc có mã băm, tự lưu, hỏi trước khi đóng tài liệu chưa lưu; chạy trong sandbox |
| 🌐 | **Song ngữ** | Tiếng Việt / English / Theo hệ thống cho giao diện và menu |

## Phím tắt thường dùng

| Phím | Lệnh | Phím | Lệnh |
|---|---|---|---|
| <kbd>⌘</kbd> <kbd>O</kbd> | Mở PDF | <kbd>⌘</kbd> <kbd>F</kbd> | Tìm |
| <kbd>⌘</kbd> <kbd>S</kbd> | Lưu | <kbd>⌘</kbd> <kbd>+</kbd> / <kbd>−</kbd> / <kbd>0</kbd> | Phóng to / thu nhỏ / kích thước thật |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>E</kbd> | Xuất bản sao | <kbd>⌃</kbd> <kbd>⌘</kbd> <kbd>S</kbd> | Hiện thanh bên |
| <kbd>⌘</kbd> <kbd>P</kbd> | In | <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>I</kbd> | Bảng thuộc tính |
| <kbd>⌘</kbd> <kbd>Z</kbd> / <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>Z</kbd> | Hoàn tác / làm lại | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>N</kbd> | Chế độ đêm |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>D</kbd> | Vẽ tay | <kbd>⌘</kbd> <kbd>R</kbd> | Xoay trang sang phải |
| <kbd>⌘</kbd> <kbd>1</kbd> … <kbd>9</kbd> | Chuyển tới tab 1–9 | <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>1</kbd> … <kbd>5</kbd> | Đổi tác vụ (Đọc, Chú thích, Trang…) |

Danh sách đầy đủ: **Trợ giúp → Phím tắt ViePDF** (<kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>/</kbd>).

## Dữ liệu và quyền riêng tư

- PDF giữ nguyên chỗ. ViePDF chỉ lưu dấu trỏ tới tệp (bookmark), trang đang đọc, mẫu chữ ký và danh sách tab để khôi phục — không lưu nội dung tài liệu hay mật khẩu.
- Dữ liệu nằm trong `~/Library/Containers/com.local.mopdf/Data/Library/Application Support/MoPDF/`.
- Không kết nối mạng, không đăng nhập, không thu thập số liệu sử dụng.

## Build từ mã nguồn

### Yêu cầu

- macOS 14 trở lên, máy Mac Apple Silicon
- Xcode có macOS 26 SDK (đang dùng Xcode 27.2)
- Tùy chọn cho kiểm thử: [ripgrep](https://github.com/BurntSushi/ripgrep) (`rg`); Python 3 với `pypdf`, `Pillow` và Poppler cho kiểm tra độc lập

```bash
brew install ripgrep poppler
```

### Build

Mở `ViePDF.xcodeproj` và chọn scheme **ViePDF**, hoặc build Release bằng dòng lệnh:

```bash
xcodebuild -project ViePDF.xcodeproj -scheme ViePDF -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/ViePDF-release \
  CODE_SIGN_IDENTITY=- build
```

Bản build nằm ở `/tmp/ViePDF-release/Build/Products/Release/ViePDF.app`. Bản phát hành trên GitHub dùng chữ ký ad-hoc; dự án chưa dùng Developer ID/notarization.

## Kiểm thử

Bản build 58 đạt **741/741 ca tự động**, **16/16 bước kiểm tra giao diện native** và **14/14 cổng phát hành**:

| Bộ kiểm thử | Số ca | Lệnh |
|---|---:|---|
| Cửa sổ, tab, menu, khôi phục phiên | 321 | `./scripts/test-workspace.sh` |
| Toàn diện: mở/lưu, chú thích, cắt, tự lưu | 99 | `./scripts/test-comprehensive.sh` |
| Bảo vệ nguồn và bản làm việc | 95 | `./scripts/test-safety.sh` |
| Thao tác trang | 67 | `./scripts/test-pages.sh` |
| Ảnh, PDF tìm kiếm được, biểu mẫu | 61 | `./scripts/test-pro.sh` |
| Cài đặt và ngôn ngữ | 61 | `./scripts/test-settings.sh` |
| Che đen, OCR, mục lục | 19 | `./scripts/test-next-stages.sh` |
| OCR tài liệu hỗn hợp, mã hóa | 18 | `./scripts/test-advanced.sh` |
| **Tất cả** | **741** | `./scripts/test-all.sh` |

Các script biên dịch mã nguồn ứng dụng cùng bộ kiểm thử, tự tạo PDF mẫu (không dùng hồ sơ thật) và dùng thư mục dữ liệu tạm. Kiểm tra giao diện qua Accessibility, kiểm tra độc lập PDF đầu ra và cổng phát hành: xem [TESTPLAN.md](TESTPLAN.md).

## Cấu trúc dự án

```text
ViePDF/
├── ViePDF/                        Mã nguồn ứng dụng (Swift 6, SwiftUI, PDFKit)
│   ├── Sources/
│   │   ├── App/                   Điểm vào, thanh menu, nhận PDF từ Finder
│   │   ├── Core/                  Tùy chọn, ngôn ngữ, nhật ký; Bridge/ cầu nối PDFKit
│   │   ├── Domain/                Mô hình tài liệu, công cụ chú thích, vị trí đọc
│   │   ├── Data/                  Thư viện, chú thích, trang, OCR, biểu mẫu, che đen, bản làm việc
│   │   └── Features/
│   │       ├── Library/           Cửa sổ chính, tab, trang chủ, khôi phục phiên
│   │       ├── Viewer/            Trình xem, thanh bên, thanh công cụ, các bảng thao tác
│   │       └── Settings/          Cài đặt, ứng dụng mặc định mở PDF
│   └── Resources/                 Bản dịch tiếng Anh, chuỗi hệ thống vi/en
├── ViePDF.xcodeproj               Dự án Xcode (scheme ViePDF)
├── tests/                         8 bộ kiểm thử chức năng
│   └── NativeUI/                  Kiểm tra giao diện qua Accessibility và XCTest UI
├── scripts/                       Kiểm thử, ký, kiểm cổng, tạo DMG, ZIP mã nguồn, bản dịch
├── docs/
│   ├── THAY_DOI_BUILD_58.md       Thay đổi của bản hiện tại
│   ├── BAO_CAO_QA_BUILD_58.md     Báo cáo kiểm thử bản hiện tại
│   ├── evidence/                  Bằng chứng kiểm thử
│   └── images/                    Hình minh họa
├── ARCHITECTURE.md                Kiến trúc
├── TESTPLAN.md                    Kế hoạch kiểm thử
├── RELEASE.md                     Quy trình phát hành
└── AGENTS.md                      Quy ước build và giữ một bản chính thức
```

## Phát hành

Quy ước chốt ngày 06/11/2026 (chi tiết trong [AGENTS.md](AGENTS.md)):

1. Chỉ có **một bản chính thức** tại `/Applications/ViePDF.app`, cùng bộ bàn giao của phiên bản đó: DMG, ZIP mã nguồn và SHA-256.
2. Build, ký và kiểm 14 cổng trước khi thay bản đang dùng; giữ bản cũ để quay lui tới khi bản mới chạy đúng.
3. Sau khi cài và kiểm tra, chuyển bản cũ, gói cũ và cache build vào Thùng rác.
4. Ký ad-hoc DMG và tạo GitHub Release với tag `v<phiên bản>-build<số>`, kèm SHA-256 và hướng dẫn mở lần đầu.

Lệnh cụ thể từng bước: [RELEASE.md](RELEASE.md).

## Tài liệu

- 🏗️ [Kiến trúc](ARCHITECTURE.md) — cửa sổ và tab, khôi phục phiên, lưu và an toàn, thanh menu
- 🧪 [Kế hoạch kiểm thử](TESTPLAN.md) — các bộ kiểm thử, kiểm tra native, cổng phát hành
- 🚀 [Phát hành](RELEASE.md) — quy trình, chia sẻ cho máy khác, lịch sử các build
- 🆕 [Thay đổi build 58](docs/THAY_DOI_BUILD_58.md) · 📊 [Báo cáo QA build 58](docs/BAO_CAO_QA_BUILD_58.md)

## Lịch sử phiên bản

| Build | Ngày | Nội dung chính |
|---|---|---|
| **58** | 01/12/2026 | Khôi phục tab chính xác: lưu phiên ngay khi thay đổi, giữ tab khi đóng cửa sổ, chịu được tắt đột ngột |
| 57 | 01/12/2026 | Mở lại tab trước đó cả khi mở app bằng PDF từ Finder; menu Tệp › Mở gần đây |
| 56 | 30/11/2026 | Gọn lại: bỏ 18 tính năng ít dùng |
| 47–55 | 11/2026 | Thanh menu gọn, giao diện tối giản, Liquid Glass, trang chủ mới, thanh công cụ theo VieFinder |
| 45 | 13/11/2026 | Đổi tên **VioPDF → ViePDF**; giữ nguyên dữ liệu, chữ ký và tùy chọn |
| 38–44 | 10–11/2026 | Tab một hàng, kéo tab native, cài đặt theo danh mục, song ngữ, hiệu năng |
| 25–37 | 10/2026 | Bản DMG đầu tiên, chỉnh sửa trực tiếp, OCR, thao tác trang, bảo vệ bản gốc, mở từ Finder |

> Ứng dụng từng mang tên MoPDF rồi VioPDF. Bundle ID `com.local.mopdf` và các khóa đã ghi trong PDF được giữ nguyên để không mất dữ liệu cũ.

---

<div align="center">
Copyright © 2026 ViePDF — dùng cá nhân.
</div>
