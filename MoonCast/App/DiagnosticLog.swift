import Foundation
import os

/// In-memory ring buffer for diagnostics ("复制诊断日志" in the client settings sheet).
final class DiagnosticLog {
    static let shared = DiagnosticLog()

    private let lock = NSLock()
    private var lines: [String] = []
    private let maxLines = 500
    private let logger = Logger(subsystem: "com.mooncast.ios.client", category: "MoonCast")
    private let formatter: DateFormatter

    private init() {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        formatter = df
    }

    func info(_ tag: String, _ message: String) {
        append("I", tag, message)
    }

    func warn(_ tag: String, _ message: String) {
        append("W", tag, message)
    }

    func error(_ tag: String, _ message: String) {
        append("E", tag, message)
    }

    private func append(_ level: String, _ tag: String, _ message: String) {
        let stamp = formatter.string(from: Date())
        let line = "[\(stamp)] \(level)/\(tag): \(message)"
        lock.lock()
        lines.append(line)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        lock.unlock()
        logger.debug("\(line, privacy: .public)")
    }

    func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        if lines.isEmpty {
            return "(暂无日志)"
        }
        let header = "MoonCast iOS \(Bundle.main.appVersionText) 诊断日志\n"
        return header + lines.joined(separator: "\n")
    }
}

extension Bundle {
    var appVersionText: String {
        let short = infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "v\(short) (\(build))"
    }
}
