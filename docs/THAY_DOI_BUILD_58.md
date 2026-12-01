# ViePDF 1.0 (58) — Sửa khôi phục tab khi mở ứng dụng

Theo phản hồi ngày 01/12/2026: “chức năng khôi phục tab khi mở ứng dụng hình như hoạt động chưa chính xác”.

**Nguyên nhân:** ở build 57, danh sách tab chỉ được ghi khi thoát bằng ⌘Q.

| Cách dùng | Build 57 | Build 58 |
|---|---|---|
| ⌘Q rồi mở lại | Đúng | Đúng |
| Đóng cửa sổ bằng nút đỏ, rồi thoát, mở lại | Mất hết tab (ghi phiên rỗng) | Đủ tab |
| Đóng cửa sổ, rồi bấm biểu tượng Dock | Cửa sổ trống | Đủ tab |
| App treo, buộc thoát hoặc mất điện | Chỉ còn tab của lần thoát trước | Đủ tab mới nhất |

**Thay đổi:**
- Lưu danh sách tab, tab đang chọn và trang đang đọc ngay khi thay đổi (gom lại sau 0,5 giây), khi đóng cửa sổ và khi thoát.
- Đóng cửa sổ thì vẫn giữ danh sách tab; cửa sổ mở kế tiếp (Dock, Tệp › Mở, PDF từ Finder) mở lại các tab đó.
- Thoát khi không còn cửa sổ nào thì không ghi đè phiên.
- Lưu ý: tài liệu cuối cùng chỉ đóng được bằng cách đóng cửa sổ, nên nó sẽ được mở lại ở lần sau. Muốn mở app không kèm tab, tắt “Khôi phục tab khi mở ứng dụng” trong Cài đặt.

Kết quả kiểm thử: [báo cáo QA build 58](BAO_CAO_QA_BUILD_58.md).
