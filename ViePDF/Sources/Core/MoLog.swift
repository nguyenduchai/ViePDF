import OSLog

/// Logger tập trung, dùng OSLog để xem trong Console.app.
enum MoLog: Sendable {
    static let library = Logger(subsystem: "com.local.mopdf", category: "library")
    static let viewer = Logger(subsystem: "com.local.mopdf", category: "viewer")
    static let processor = Logger(subsystem: "com.local.mopdf", category: "processor")
    static let perf = Logger(subsystem: "com.local.mopdf", category: "perf")
}
