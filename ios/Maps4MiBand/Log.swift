import Foundation
import Observation
import UIKit

/// The diagnostic log behind the Nhật ký tab: app, band, navigation, GPS and Vietmap in one timeline. `Log.shared`
/// also writes every line as JSON to Documents/logs/<launch>.jsonl, so an agent can pull a ride off the phone even
/// after iOS killed the app (commands in CLAUDE.md, "Ride logs"). `Log()` stays in memory, for tests and previews.
@Observable
final class Log {
    enum Source: String, CaseIterable, Identifiable {
        case app = "App", band = "Vòng", nav = "Dẫn đường", gps = "GPS", vietmap = "Vietmap"
        var id: Self { self }
    }

    enum Level: String { case info, warn, error }

    struct Line: Identifiable {
        let id: Int
        let time: Date
        let source: Source
        let text: String
        let level: Level
        /// The line as written to the file: what an agent reads.
        let json: String
        var error: Bool { level == .error }
        var formatted: String { "\(Log.clock.string(from: time)) [\(source.rawValue)] \(text)" }
    }

    static let limit = 5000
    static let clock = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
    private static let stamp = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f
    }()

    /// Local time as 20261129-081203: log file names and ride ids.
    static let compact = {
        let f = DateFormatter()
        (f.locale, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyyMMdd-HHmmss")
        return f
    }()

    static let shared = Log(folder: URL.documentsDirectory.appending(path: "logs"))

    private(set) var lines: [Line] = []
    /// Errors since the Nhật ký tab was last looked at.
    private(set) var unseenErrors = 0
    /// Stamped on every line while a ride runs, so one ride greps out of a file holding several.
    @ObservationIgnored var ride: String?
    /// The file this launch writes, nil for an in-memory log.
    @ObservationIgnored let file: URL?
    @ObservationIgnored private let handle: FileHandle?
    @ObservationIgnored private var next = 0

    /// Keeps the newest `keep` files in `folder` and starts a new one; with no folder, memory only.
    init(folder: URL? = nil, keep: Int = 30) {
        guard let folder else { (file, handle) = (nil, nil); return }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in old.filter({ $0.pathExtension == "jsonl" }).sorted(by: { $0.lastPathComponent > $1.lastPathComponent })
            .dropFirst(keep - 1) {
            try? fm.removeItem(at: url)
        }
        let url = folder.appending(path: "\(Self.compact.string(from: Date())).jsonl")
        // Rides run with the phone locked: the default protection would refuse writes then.
        fm.createFile(atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        file = url
        handle = try? FileHandle(forWritingTo: url)
    }

    /// `text` is the Vietnamese line the tab shows; `fields` the raw values (SI units) and `event` a stable English
    /// name, both for whoever reads the file. Level defaults to error for text starting "Lỗi", else info.
    func add(_ source: Source, _ text: String, _ fields: [String: Any] = [:], event: String? = nil, level: Level? = nil) {
        let time = Date()
        let level = level ?? (text.hasPrefix("Lỗi") ? .error : .info)
        var record: [String: Any] = ["t": Self.stamp.string(from: time), "seq": next, "src": "\(source)",
                                     "lvl": level.rawValue, "msg": text]
        if let event { record["ev"] = event }
        if let ride { record["ride"] = ride }
        if !fields.isEmpty { record["f"] = fields }
        let data = (try? JSONSerialization.data(withJSONObject: Self.jsonSafe(record), options: [.sortedKeys, .withoutEscapingSlashes]))
            ?? Data(#"{"msg":"unencodable log line"}"#.utf8)
        // Written now, one write per line: what made it to disk survives iOS killing the app.
        try? handle?.write(contentsOf: data + Data("\n".utf8))
        let line = Line(id: next, time: time, source: source, text: text, level: level, json: String(decoding: data, as: UTF8.self))
        next += 1
        lines.append(line)
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        if line.error { unseenErrors += 1 }
    }

    /// JSONSerialization throws on NaN and infinity, and on types it doesn't know: null and text instead.
    static func jsonSafe(_ value: Any) -> Any {
        switch value {
        case let d as Double: d.isFinite ? d : NSNull()
        case let f as Float: f.isFinite ? Double(f) : NSNull()
        case is Int, is Bool, is String, is NSNull: value
        case let a as [Any]: a.map(jsonSafe)
        case let o as [String: Any]: o.mapValues(jsonSafe)
        default: String(describing: value)
        }
    }

    func recent(source: Source?, errorsOnly: Bool, matching query: String) -> [Line] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return lines.reversed().filter { line in
            guard source == nil || source == line.source, !errorsOnly || line.error else { return false }
            return term.isEmpty || line.text.localizedStandardContains(term) || line.source.rawValue.localizedStandardContains(term)
        }
    }

    func seen() {
        unseenErrors = 0
    }

    /// Clears the tab; the file keeps everything.
    func clear() {
        (lines, unseenErrors) = ([], 0)
    }

    /// Everything, whatever the filter, as the file's JSON lines under a header saying which app and phone it came from.
    func report() -> String {
        let info = Bundle.main.infoDictionary
        let header = [
            "\(appName) \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))",
            "iOS \(UIDevice.current.systemVersion), \(Self.model)",
            "Sao chép lúc \(Date().formatted(date: .numeric, time: .standard))",
        ]
        return (header + [""] + lines.map(\.json)).joined(separator: "\n")
    }

    /// Hardware model, e.g. iPhone11,6.
    static let model = {
        var machine = utsname()
        uname(&machine)
        return withUnsafeBytes(of: machine.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()
}
