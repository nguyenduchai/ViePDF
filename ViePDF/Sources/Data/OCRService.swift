import Foundation
import CoreGraphics
import Vision

/// A rendered page crossing into the OCR actor. CGImage is immutable.
struct OCRImage: @unchecked Sendable { let image: CGImage }

/// OCR bằng Vision. Ảnh trang (CGImage xám) đi thẳng vào Vision; đường Data
/// vẫn giữ cho ảnh đã qua tiền xử lý và tệp ảnh.
actor OCRService {
    static let shared = OCRService()

    /// Trả về text thô, mỗi dòng observation một dòng.
    func recognize(imageData: Data, languages: [String]) async throws -> String {
        try await recognizeLines(imageData: imageData, languages: languages).map(\.text).joined(separator: "\n")
    }
    func recognize(image: OCRImage, languages: [String]) async throws -> String {
        try await recognizeLines(image: image, languages: languages).map(\.text).joined(separator: "\n")
    }

    func recognizeLines(imageData: Data, languages: [String], wordBoxes: Bool = false) async throws -> [OCRTextLine] {
        try await perform(VNImageRequestHandler(data: imageData, options: [:]), languages: languages, wordBoxes: wordBoxes)
    }
    /// Measured on synthetic Vietnamese scans: 8-bit gray at 2400 px with no
    /// PNG round trip lowered CER and time versus the 2000 px PNG path.
    /// `wordBoxes`: needed only for the searchable text layer; asking Vision
    /// for every word box adds noticeable time per page.
    func recognizeLines(image: OCRImage, languages: [String], wordBoxes: Bool = false) async throws -> [OCRTextLine] {
        try await perform(VNImageRequestHandler(cgImage: image.image, options: [:]), languages: languages, wordBoxes: wordBoxes)
    }

    private func perform(_ handler: VNImageRequestHandler, languages: [String], wordBoxes: Bool) async throws -> [OCRTextLine] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = try request.supportedRecognitionLanguages()
        let available = languages.filter { language in supported.contains { $0 == language || $0.hasPrefix(language + "-") } }
        guard !available.isEmpty else { throw ProPDFError(L("Phiên bản macOS này chưa hỗ trợ ngôn ngữ OCR đã chọn.")) }
        request.recognitionLanguages = available
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        let cancellation = OCRRequestCancellation(request)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            do { try handler.perform([request]) }
            catch { try Task.checkCancellation(); throw error }
            try Task.checkCancellation()
            return (request.results ?? []).compactMap { observation in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                return OCRTextLine(text: candidate.string, bounds: observation.boundingBox, words: wordBoxes ? Self.words(candidate) : [])
            }
        } onCancel: { cancellation.cancel() }
    }

    /// Word boxes let the invisible text layer follow each word, so a search
    /// highlight or selection covers the word instead of the whole line.
    private static func words(_ candidate: VNRecognizedText) -> [OCRWord] {
        let text = candidate.string
        var words: [OCRWord] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard let start = text[index...].firstIndex(where: { !$0.isWhitespace }) else { break }
            let end = text[start...].firstIndex(where: \.isWhitespace) ?? text.endIndex
            guard let box = try? candidate.boundingBox(for: start..<end)?.boundingBox,
                  box.width > 0, box.height > 0, [box.minX, box.minY, box.width, box.height].allSatisfy(\.isFinite) else { return [] }
            words.append(OCRWord(text: String(text[start..<end]), bounds: box))
            index = end
        }
        return words
    }
}

/// Configuration and results stay on the OCR actor. Only Vision's cancellation
/// entry point crosses isolation while the synchronous request is in progress.
private final class OCRRequestCancellation: @unchecked Sendable {
    private let request: VNRecognizeTextRequest
    init(_ request: VNRecognizeTextRequest) { self.request = request }
    func cancel() { request.cancel() }
}
