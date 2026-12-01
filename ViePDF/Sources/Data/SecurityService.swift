import PDFKit

/// Mật khẩu + xuất tối ưu (dùng write options native của PDFKit).
@MainActor
enum SecurityService {
    /// Ghi bản mã hóa. userPassword bắt buộc, ownerPassword tùy chọn.
    static func writeEncrypted(
        _ doc: PDFDocument,
        to url: URL,
        userPassword: String,
        ownerPassword: String
    ) -> Bool {
        guard !userPassword.isEmpty else { return false }
        let options: [PDFDocumentWriteOption: Any] = [
            .userPasswordOption: userPassword,
            .ownerPasswordOption: ownerPassword.isEmpty ? userPassword : ownerPassword,
        ]
        do { try FormPDFWriter.write(doc, to: url, options: options); return true } catch { return false }
    }

    /// Xuất tối ưu ảnh cho màn hình (tốt với PDF text, ngược với nén render cho scan).
    static func writeOptimized(_ doc: PDFDocument, to url: URL) -> Bool {
        do { try FormPDFWriter.write(doc, to: url, options: [
            .saveImagesAsJPEGOption: true,
            .optimizeImagesForScreenOption: true,
        ]); return true } catch { return false }
    }
}
