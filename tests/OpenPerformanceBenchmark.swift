import AppKit
import PDFKit
import Foundation

final class AppDelegate: NSObject {}

/// Measures production workspace open + first-page raster separately from UI paint.
/// Run the same optimized harness on before/after source, with identical files.
@main
struct OpenPerformanceBenchmark {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let arguments = CommandLine.arguments
        let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if arguments[2] == "fixtures" {
            for (name, count) in [("Text-10", 10), ("Text-300", 300), ("Text-1500", 1500)] {
                let url = folder.appendingPathComponent(name + ".pdf")
                var bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
                let context = CGContext(url as CFURL, mediaBox: &bounds, nil)!
                for page in 0..<count {
                    context.beginPDFPage(nil)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                    for line in 0..<20 {
                        "VioPDF performance fixture — page \(page + 1), line \(line + 1): Alpha beta gamma 0123456789".draw(at: CGPoint(x: 35, y: 790 - line * 30), withAttributes: [.font: NSFont.systemFont(ofSize: 11)])
                    }
                    NSGraphicsContext.restoreGraphicsState()
                    context.endPDFPage()
                }
                context.closePDF()
            }
            print("Fixtures prepared at \(folder.path)")
            return
        }
        var cases: [[String: Any]] = []
        for name in ["Text-10", "Text-300", "Text-1500"] {
            let url = folder.appendingPathComponent(name + ".pdf")
            var runs: [[String: Double]] = []
            for _ in 0..<5 {
                let workspace = DocumentWorkspace()
                let start = ProcessInfo.processInfo.systemUptime
                let id = workspace.open(url: url)
                let ready = ProcessInfo.processInfo.systemUptime
                guard let model = workspace.viewModels[id], let page = model.session.page(at: 0) else { fatalError("Cannot open fixture") }
                let image = DocumentProcessor.thumbnail(page, maxDimension: 900)
                guard image.size.width > 0, image.size.height > 0 else { fatalError("Empty render") }
                let rendered = ProcessInfo.processInfo.systemUptime
                runs.append(["openMs": (ready - start) * 1000, "openAndFirstRenderMs": (rendered - start) * 1000])
                workspace.close(id)
            }
            func median(_ key: String) -> Double { runs.compactMap { $0[key] }.sorted()[2] }
            cases.append(["file": name + ".pdf", "bytes": try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
                "pageCount": PDFDocument(url: url)?.pageCount ?? 0, "runs": runs,
                "medianOpenMs": median("openMs"), "medianOpenAndFirstRenderMs": median("openAndFirstRenderMs")])
        }
        let result: [String: Any] = ["label": arguments[2], "cases": cases, "runsPerCase": 5,
            "measurement": "Main-actor production DocumentWorkspace.open plus PDFKit first-page raster at 900px. Not Finder cold launch or native UI first-paint latency. File caches are not flushed."]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: arguments[3]))
        print(String(data: data, encoding: .utf8)!)
    }
}
