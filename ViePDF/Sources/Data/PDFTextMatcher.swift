import Foundation
import PDFKit

/// Finds every occurrence on a page's text layer and builds the selection and
/// excerpt from that occurrence's own range (not the page's first match).
@MainActor
struct PDFTextMatcher {
    let needle: String
    let options: NSString.CompareOptions
    let mapsStroke: Bool

    init(query: String, ignoreDiacritics: Bool) {
        mapsStroke = ignoreDiacritics
        needle = ignoreDiacritics ? Self.foldStroke(query) : query
        options = ignoreDiacritics ? [.caseInsensitive, .diacriticInsensitive] : [.caseInsensitive]
    }

    /// đ/Đ → d/D keeps UTF-16 length, so ranges stay valid in the original text.
    static func foldStroke(_ text: String) -> String {
        text.replacingOccurrences(of: "đ", with: "d").replacingOccurrences(of: "Đ", with: "D")
    }

    func ranges(in text: String) -> [NSRange] {
        let original = text as NSString
        let haystack = (mapsStroke ? Self.foldStroke(text) : text) as NSString
        guard haystack.length == original.length, !needle.isEmpty else { return [] }
        var found: [NSRange] = [], start = 0
        while start < haystack.length {
            let range = haystack.range(of: needle, options: options, range: NSRange(location: start, length: haystack.length - start))
            guard range.location != NSNotFound, range.length > 0 else { break }
            found.append(range); start = range.location + range.length
        }
        return found
    }

    static func excerpt(_ text: NSString, around range: NSRange, before: Int = 35, after: Int = 65) -> String {
        let lower = max(0, range.location - before), upper = min(text.length, range.location + range.length + after)
        let window = text.rangeOfComposedCharacterSequences(for: NSRange(location: lower, length: upper - lower))
        return text.substring(with: window).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }

    func collect(_ document: PDFDocument, pageIndex: Int, offset: Int? = nil,
                 selections: inout [PDFSelection], hits: inout [PDFSearchHit]) {
        guard let page = document.page(at: pageIndex), let text = page.string, !text.isEmpty else { return }
        // matchIndex indexes the model's searchSelections: `offset` is the
        // number already published when collecting into a fresh slice.
        for range in ranges(in: text) {
            guard let selection = page.selection(for: range) else { continue }
            hits.append(PDFSearchHit(pageIndex: pageIndex, matchIndex: (offset ?? 0) + selections.count,
                                     excerpt: Self.excerpt(text as NSString, around: range)))
            selections.append(selection)
        }
    }
}
