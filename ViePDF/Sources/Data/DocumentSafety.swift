import Foundation
import CryptoKit

enum DocumentSafetyError: LocalizedError {
    case protectedSource, existingCopy, notWorkingCopy, changedSource, changedWorking, invalidRecord
    var errorDescription: String? {
        switch self {
        case .protectedSource: L("Đường dẫn này trỏ tới bản gốc hoặc tài liệu đang mở. Chọn tên hoặc vị trí khác.")
        case .existingCopy: L("Tạo bản làm việc cần một tên file mới. Chọn tên khác để giữ các file hiện có.")
        case .notWorkingCopy: L("Bản gốc đang ở chế độ chỉ đọc. Tạo bản làm việc trước khi chỉnh sửa hoặc lưu.")
        case .changedSource: L("File nguồn đã thay đổi kể từ lúc mở. Mở lại file và kiểm tra trước khi tạo bản làm việc.")
        case .changedWorking: L("Bản làm việc trên ổ đĩa đã thay đổi bên ngoài ViePDF. Mở lại hoặc xuất sang tên mới để giữ cả hai phiên bản.")
        case .invalidRecord: L("Không đọc được thông tin bản làm việc. File được mở ở chế độ chỉ đọc.")
        }
    }
}

enum FileIntegrity {
    static func canonical(_ url: URL) -> URL { url.resolvingSymlinksInPath().standardizedFileURL }
    static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    /// Size, modification time and file identity. Equal fingerprints let a
    /// writer skip re-reading bytes it already hashed; any change falls back
    /// to a full SHA-256 comparison.
    struct Fingerprint: Equatable, Sendable {
        let size: Int64
        let modified: Double
        let fileID: String
    }
    static func fingerprint(_ url: URL) -> Fingerprint? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: canonical(url).path),
              let size = attributes[.size] as? NSNumber, let date = attributes[.modificationDate] as? Date,
              let id = fileID(url) else { return nil }
        return Fingerprint(size: size.int64Value, modified: date.timeIntervalSinceReferenceDate, fileID: id)
    }
    /// Atomic write and SHA-256 of the same in-memory bytes run concurrently.
    /// The returned hash is the hash of the written file, without reading it back.
    static func writeAndHash(_ data: Data, to url: URL) throws -> String {
        try SourceFileProtection.shared.validate(url)
        final class Outcome: @unchecked Sendable { var error: Error?; var hash = "" }
        let outcome = Outcome()
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            if index == 0 {
                do { try data.write(to: url, options: .atomic) } catch { outcome.error = error }
            } else { outcome.hash = sha256(data) }
        }
        if let error = outcome.error { throw error }
        return outcome.hash
    }
    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        if canonical(a) == canonical(b) { return true }
        guard let aa = try? FileManager.default.attributesOfItem(atPath: canonical(a).path),
              let bb = try? FileManager.default.attributesOfItem(atPath: canonical(b).path),
              let ai = aa[.systemFileNumber] as? NSNumber, let bi = bb[.systemFileNumber] as? NSNumber,
              let av = aa[.systemNumber] as? NSNumber, let bv = bb[.systemNumber] as? NSNumber else { return false }
        return ai == bi && av == bv
    }
    static func fileID(_ url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: canonical(url).path),
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let volume = attributes[.systemNumber] as? NSNumber else { return nil }
        return "\(volume):\(inode)"
    }
}

/// Sources encountered in this process stay protected even after their tab closes.
/// The lock also covers writes from workers. No file contents or hashes are retained here.
final class SourceFileProtection: @unchecked Sendable {
    static let shared = SourceFileProtection()
    private let lock = NSLock()
    private var paths = Set<URL>()
    private var fileIDs = Set<String>()
    func protect(_ url: URL, savedFileID: String? = nil) {
        let path = FileIntegrity.canonical(url), id = FileIntegrity.fileID(url) ?? savedFileID
        lock.lock(); defer { lock.unlock() }; paths.insert(path)
        if let id { fileIDs.insert(id) }
        if let savedFileID { fileIDs.insert(savedFileID) }
    }
    func validate(_ destination: URL) throws {
        let path = FileIntegrity.canonical(destination), id = FileIntegrity.fileID(destination)
        lock.lock(); let pathMatches = paths.contains(path), idMatches = id.map { fileIDs.contains($0) } ?? false; lock.unlock()
        if pathMatches || idMatches { throw DocumentSafetyError.protectedSource }
    }
    func write(_ data: Data, to url: URL) throws {
        try validate(url)
        try data.write(to: url, options: .atomic)
    }
}

/// Processing history written by builds before 56. Kept only so their
/// records still decode (and stay readable by older builds); nothing is added.
struct DocumentProcessingEvent: Codable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    var operation: String
    var outputPath: String?
    var outputSHA256: String?
    var appVersion: String = "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "QA") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "QA"))"
}

struct DocumentWorkingRecord: Codable, Sendable {
    var version = 1
    var id = UUID()
    var sourcePath: String
    var sourceSHA256: String
    var sourceFileID: String?
    var workingPath: String
    var workingSHA256: String
    var createdAt = Date()
    var events: [DocumentProcessingEvent]
}

enum DocumentRecordStore {
    static var directory: URL { LibraryStore.supportDirectory.appendingPathComponent("DocumentWorkflows", isDirectory: true) }
    static func recordURL(for workingURL: URL) -> URL {
        let key = SHA256.hash(data: Data(FileIntegrity.canonical(workingURL).path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(key + ".json")
    }
    static func load(for url: URL) throws -> DocumentWorkingRecord? {
        let path = recordURL(for: url)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let record = try JSONDecoder().decode(DocumentWorkingRecord.self, from: Data(contentsOf: path))
        guard record.version == 1, record.workingPath == FileIntegrity.canonical(url).path,
              record.sourceSHA256.count == 64, record.workingSHA256.count == 64,
              !FileIntegrity.sameFile(URL(fileURLWithPath: record.sourcePath), url) else { throw DocumentSafetyError.invalidRecord }
        return record
    }
    static func save(_ record: DocumentWorkingRecord) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: recordURL(for: URL(fileURLWithPath: record.workingPath)), options: .atomic)
    }
}

/// Captured before opening an export panel, so switching documents cannot change its source.
@MainActor
final class DocumentOutputContext {
    let sourceURL: URL
    let sourceSHA256: String
    let workingURL: URL?
    var record: DocumentWorkingRecord?
    init(sourceURL: URL, sourceSHA256: String, workingURL: URL?, record: DocumentWorkingRecord?) {
        self.sourceURL = sourceURL; self.sourceSHA256 = sourceSHA256; self.workingURL = workingURL; self.record = record
    }
    func validate(_ url: URL) throws {
        try SourceFileProtection.shared.validate(url)
        if FileIntegrity.sameFile(sourceURL, url) || workingURL.map({ FileIntegrity.sameFile($0, url) }) == true { throw DocumentSafetyError.protectedSource }
    }
    func write(_ data: Data, to url: URL, operation: String) throws {
        try validate(url); try SourceFileProtection.shared.write(data, to: url)
    }
}
