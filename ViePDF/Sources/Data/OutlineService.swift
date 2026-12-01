import PDFKit

/// Đọc mục lục (outline) của PDF thành danh sách phẳng.
@MainActor
enum OutlineService {
    static func outline(_ session: PDFDocumentSession) -> [OutlineNode] {
        guard let doc = session.document, let root = doc.outlineRoot else { return [] }
        var out: [OutlineNode] = []
        var nextID = 0
        walk(root, doc: doc, depth: 0, nextID: &nextID, out: &out)
        return out
    }

    private static func walk(
        _ item: PDFOutline,
        doc: PDFDocument,
        depth: Int,
        nextID: inout Int,
        out: inout [OutlineNode]
    ) {
        for i in 0..<item.numberOfChildren {
            guard let child = item.child(at: i) else { continue }
            var pageIndex = -1
            if let page = child.destination?.page {
                pageIndex = doc.index(for: page)
            } else if let goTo = child.action as? PDFActionGoTo,
                      let page = goTo.destination.page
            {
                pageIndex = doc.index(for: page)
            }
            let id = nextID
            nextID += 1
            out.append(OutlineNode(
                id: id,
                title: child.label ?? L("(không tên)"),
                pageIndex: pageIndex,
                depth: depth
            ))
            walk(child, doc: doc, depth: depth + 1, nextID: &nextID, out: &out)
        }
    }
}
