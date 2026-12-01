import Foundation
import os

/// Owner request 2026-12-01: a record of what the app did, kept on the phone,
/// that the owner can copy from Settings › Diagnostics and send for review.
///
/// One line per event worth knowing about when something goes wrong: each
/// refresh (summed up), each page the offline queue tried, each saved copy
/// opened or dropped, background runs, launches. The newest `maxLines` are
/// kept in `diagnostics.log` in Application Support.
///
/// What it never holds: article text, API keys (source errors never contain
/// a URL), cookies, or a URL's query string. Story links appear as host and
/// path only.
final class Diagnostics: @unchecked Sendable {
    static let shared = Diagnostics()

    enum Area: String {
        case app, refresh, offline, page, reader, background
    }

    static let maxLines = 2000

    private let lock = NSLock()
    private var lines: [String] = []
    private var writeScheduled = false
    private let fileURL: URL?
    private let io = DispatchQueue(label: "com.miquelmir.quiosc.diagnostics")
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// `fileURL: nil` keeps the log in memory only (tests).
    init(fileURL: URL? = Diagnostics.defaultFileURL) {
        self.fileURL = fileURL
        if let fileURL, let text = try? String(contentsOf: fileURL, encoding: .utf8) {
            lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        }
    }

    static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("diagnostics.log")
    }

    func log(_ area: Area, _ message: String, at date: Date = Date()) {
        lock.lock()
        let line = "\(formatter.string(from: date)) [\(area.rawValue)] \(message.replacingOccurrences(of: "\n", with: " "))"
        lines.append(line)
        if lines.count > Self.maxLines { lines.removeFirst(lines.count - Self.maxLines) }
        let schedule = !writeScheduled && fileURL != nil
        if schedule { writeScheduled = true }
        lock.unlock()
        if schedule {
            io.asyncAfter(deadline: .now() + 2) { [weak self] in self?.write() }
        }
    }

    var allLines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }

    func clear() {
        lock.lock()
        lines = []
        lock.unlock()
        io.async { [weak self] in self?.write() }
    }

    /// Before the app is suspended, or a background task ends.
    func flush() {
        io.sync { write() }
    }

    private func write() {
        lock.lock()
        writeScheduled = false
        let text = lines.joined(separator: "\n") + "\n"
        lock.unlock()
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: fileURL, options: .atomic)
        } catch {
            Logger.reading.error("diagnostics not saved: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    /// "economist.com/britain/2026/11/30/a-story": no scheme, no "www.", no
    /// query or fragment, so no key or token can end up in the log.
    static func short(_ url: URL?) -> String {
        guard let url else { return "?" }
        var host = url.host ?? "?"
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host + url.path
    }

    static func seconds(since start: ContinuousClock.Instant) -> String {
        let d = ContinuousClock.now - start
        let s = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        return String(format: "%.1fs", s)
    }
}
