// DiagnosticLog.swift
// Small append-only log in ~/Library/Logs/TrackpadMiddleDrag.log, used by the
// "Copy diagnostics" menu item. Thread-safe; writes happen on a serial queue.

import Foundation

enum DiagnosticLog {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("TrackpadMiddleDrag.log")
    }()

    private static let queue = DispatchQueue(label: "TrackpadMiddleDrag.log")
    private static let maxBytes = 512 * 1024
    private static var recent: [String] = []
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static func log(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)"
        NSLog("TrackpadMiddleDrag: %@", message)
        queue.async {
            recent.append(line)
            if recent.count > 200 { recent.removeFirst(recent.count - 200) }
            write(line + "\n")
        }
    }

    /// Last lines logged during this run.
    static func recentLines(_ count: Int) -> [String] {
        queue.sync { Array(recent.suffix(count)) }
    }

    private static func write(_ text: String) {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int, size > maxBytes {
            try? fm.removeItem(at: url)
        }
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
