# Báo cáo tester — ViePDF 1.0 (58)

Ngày chốt: 2026-12-01. Bản **58** đã cài tại `/Applications/ViePDF.app`; mục Giới thiệu đọc qua AX: **“Phiên bản 1.0 (58)”**; mở và thoát bình thường. Thay đổi: [THAY_DOI_BUILD_58.md](THAY_DOI_BUILD_58.md).

## Kiểm thử chức năng trên mã cuối

| Nhóm | PASS | FAIL |
|---|---:|---:|
| workspace | 321 | 0 |
| comprehensive | 99 | 0 |
| pages | 67 | 0 |
| pro | 61 | 0 |
| advanced | 18 | 0 |
| next-stages | 19 | 0 |
| safety | 95 | 0 |
| settings | 61 | 0 |
| **Tổng** | **741** | **0** |

Thêm 5 ca: thoát khi không còn cửa sổ vẫn giữ tab của cửa sổ đã đóng; cửa sổ kế tiếp khôi phục tab sau khi cửa sổ trước đóng; trong lúc cửa sổ khôi phục còn mở thì không cửa sổ nào khôi phục lại lần nữa; thay đổi tab được lưu ngay, không đợi thoát; mã nguồn lưu phiên theo thay đổi và khi đóng cửa sổ. Log: `docs/evidence/build58/regression-*.log`.

## Kiểm thử giao diện (bản thử, tệp mẫu, macOS 27)

- Tái hiện lỗi trên mã build 57: đóng cửa sổ rồi thoát → mất tab; đóng cửa sổ rồi bấm Dock → cửa sổ trống; `pkill -9` → chỉ còn phiên cũ.
- Sau khi sửa, `tests/NativeUI/run-restore-scenarios.py`: ⌘Q, đóng cửa sổ rồi thoát, đóng cửa sổ rồi bấm Dock, tắt đột ngột — cả 4 đều mở lại đủ tab ([kết quả](evidence/build58/native-restore-scenarios.txt)). Thử thêm: chọn và đóng một tab rồi tắt đột ngột → còn đúng 2 tab; đóng cửa sổ rồi mở PDF từ Finder khi app vẫn chạy → tab cũ cùng PDF mới.
- AX native: phiên làm việc **16/16 PASS** (`docs/evidence/build58/native-ax-session.json`).

## Phát hành

- Release: 0 warning, 0 error; ký Apple Development; chưa notarize.
- **14/14 gate** ở bản Release, ứng dụng trong DMG và bản cài.
- DMG `dist/ViePDF-1.0-build58.dmg`, SHA-256 `e1618bfd30de47ee6acf26cdce0c7f248e7b3e99be36ef665ee3fd93ce9510a6`; `hdiutil verify` hợp lệ.
- Cài: ViePDF không chạy lúc cài; bản dựng tạm trượt R12 vì tên thư mục (đúng thiết kế); giữ build 57 để quay lui tới khi bản cài đạt 14/14; sau đó dọn build 57, gói build 57 và mọi bản thử/cache build.

## Giới hạn

Chưa thử khôi phục trên dữ liệu thật của người dùng (chỉ dùng tệp mẫu); chưa chạy trên macOS 14–15.
