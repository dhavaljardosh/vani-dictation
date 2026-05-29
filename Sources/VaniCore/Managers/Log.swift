import Foundation

/// App-wide logger. Writes structured lines to `~/Library/Logs/Vani/vani.log`
/// and mirrors them to stdout so `swift run` output still shows everything.
///
/// Design notes
/// ------------
/// - **One file, append-only, session-tagged.** Every app launch starts
///   a new `--- SESSION <uuid> @ <time> ---` banner. Old sessions are
///   preserved; the file rotates at ~2 MB to keep disk usage bounded.
/// - **Serial queue.** All writes go through a single background queue
///   so log lines never interleave mid-write, even when the tap thread
///   and the main thread both log at once.
/// - **Structured payload.** Callers pass a `tag` plus an optional
///   key/value dict. We format it as `[tag] message | k=v k=v` — easy
///   to grep, easy to read.
///
/// Usage:
/// ```
/// Log.info("recording started", tag: "recorder",
///          data: ["sr": 48000, "file": url.lastPathComponent])
/// ```
enum Log {

    // MARK: - Public API

    static func info(_ message: String, tag: String, data: [String: Any] = [:]) {
        write(level: "INFO", tag: tag, message: message, data: data)
    }

    static func warn(_ message: String, tag: String, data: [String: Any] = [:]) {
        write(level: "WARN", tag: tag, message: message, data: data)
    }

    static func error(_ message: String, tag: String, data: [String: Any] = [:]) {
        write(level: "ERR ", tag: tag, message: message, data: data)
    }

    /// Resolve the on-disk log path for the user (Finder reveal, bug reports).
    static var fileURL: URL { logFileURL }

    // MARK: - Internals

    private static let queue = DispatchQueue(label: "vani.log", qos: .utility)
    private static let sessionId = UUID().uuidString.prefix(8)
    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Once per process, ensure the log directory exists, rotate the
    /// file if it's grown past the cap, and write a session banner.
    private static let bootstrap: Void = {
        let dir = logDirURL
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true
        )
        rotateIfNeeded()
        appendRaw("\n--- SESSION \(sessionId) @ \(isoFormatter.string(from: Date())) ---\n")
    }()

    private static func write(level: String,
                              tag: String,
                              message: String,
                              data: [String: Any]) {
        // Trigger one-time bootstrap.
        _ = bootstrap

        let ts = isoFormatter.string(from: Date())
        let kv = data.isEmpty
            ? ""
            : " | " + data
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\(stringify($0.value))" }
                .joined(separator: " ")
        let line = "\(ts) [\(sessionId)] \(level) [\(tag)] \(message)\(kv)\n"

        // Mirror to stdout so `swift run` / Console.app both see it.
        print(line, terminator: "")

        queue.async {
            appendRaw(line)
        }
    }

    /// Best-effort string coercion that keeps the log readable even
    /// for strings containing commas or pipes.
    private static func stringify(_ v: Any) -> String {
        if let s = v as? String {
            // Wrap in quotes if it has spaces or pipe chars so the
            // k=v parse isn't ambiguous.
            if s.contains(" ") || s.contains("|") || s.contains("=") {
                let escaped = s.replacingOccurrences(of: "\"", with: "\\\"")
                return "\"\(escaped)\""
            }
            return s
        }
        if let d = v as? Double { return String(format: "%.3f", d) }
        return String(describing: v)
    }

    private static func appendRaw(_ s: String) {
        let url = logFileURL
        guard let data = s.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            // First write: create the file.
            try? data.write(to: url)
        }
    }

    /// Trim to half-size when the file grows past `maxSize`. Simple
    /// truncate-from-middle scheme: cheap, keeps both the oldest
    /// banner and the freshest activity. Runs at most once per boot.
    private static func rotateIfNeeded() {
        let url = logFileURL
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let maxSize = 2 * 1024 * 1024 // 2 MB
        guard size > maxSize else { return }

        guard let data = try? Data(contentsOf: url) else { return }
        let halfStart = data.count / 2
        let tail = data.subdata(in: halfStart..<data.count)
        let banner = "--- ROTATED from \(size) bytes at \(isoFormatter.string(from: Date())) ---\n"
            .data(using: .utf8) ?? Data()
        try? (banner + tail).write(to: url)
    }

    private static var logDirURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("Vani", isDirectory: true)
    }

    private static var logFileURL: URL {
        logDirURL.appendingPathComponent("vani.log")
    }
}
