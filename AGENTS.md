# ViePDF — quy ước build và phát hành

Từ 13/11/2026 ứng dụng mang tên **ViePDF** (trước: VioPDF, MoPDF); mã nguồn ở `ViePDF/`, dự án `ViePDF.xcodeproj`, scheme `ViePDF`. Bundle `com.local.mopdf`, module Swift `MoPDF`, thư mục dữ liệu `MoPDF` và các khóa đã ghi trong PDF (`/MoPDF…`, `/VioPDFFormRule`) giữ nguyên để giữ thư viện, chữ ký, tùy chọn, Shortcut và tài liệu cũ. Khi cài bản ViePDF đầu tiên, `/Applications/VioPDF.app` là bản cũ cần dọn sau khi xác minh.

## Chỉ giữ một bản chính thức

Theo yêu cầu trực tiếp của chủ dự án ngày 06/11/2026, sau mỗi lần build/phát hành thành công:

1. Chỉ giữ **một bản ứng dụng chính thức mới nhất** tại `/Applications/ViePDF.app`.
2. Trong `dist/`, chỉ giữ bộ bàn giao của cùng bản chính thức: **DMG, ZIP mã nguồn và SHA-256**. Xóa/dọn các bản cũ, `candidate`, `before-*`, `review` và bản thử trùng sau khi bản mới đã được xác minh.
3. Giữ bản cũ tạm thời trong lúc cài để rollback. Sau khi bản mới vượt kiểm tra phù hợp, bản cài chạy đúng và dữ liệu được bảo toàn, dọn bản cũ; không tích lũy thư mục `Install Backups` hoặc app thử qua các lần phát hành.
4. Không dọn bản đang chạy hoặc bản mới còn lỗi. Không force-quit tài liệu chưa lưu. Khi chưa xác nhận được bản thay thế, tiếp tục sửa và giữ bản chính thức đang dùng.
5. Việc dọn chỉ áp dụng cho app/gói phát hành/cache build của ViePDF/VioPDF. Giữ mã nguồn đang làm, `.git`, test, báo cáo/chứng cứ, PDF, thư viện, chữ ký, bản làm việc, tùy chọn và các dự án khác.
6. Ưu tiên đưa bản cũ vào Thùng rác để có thể khôi phục; không tự làm trống Thùng rác. Báo rõ đây là dọn khỏi thư mục sử dụng, không gọi dung lượng trong Thùng rác là dung lượng đĩa đã giải phóng.
7. Xác minh lại bản giữ: phiên bản/build, chữ ký, kiểm tra phát hành, checksum gói và số bản `.app` còn lại trong các nơi build/cài đã kiểm tra. Không ghi đè hay sửa lại âm thầm gói phát hành đã chốt.

Quy tắc giữ một bản chính thức này thay cho việc giữ nhiều bản dự phòng lâu dài trong các hướng dẫn phát hành cũ. Chỉ giữ thêm phiên bản khi chủ dự án yêu cầu rõ.
