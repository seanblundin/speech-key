import Foundation

/// When Speech Key quit unexpectedly, macOS wrote down why. This finds that file at the next
/// launch so the person can send the useful part with Report a problem, instead of being asked
/// to dig a file out of the Library. Nothing here sends anything: it only reads, and the words
/// go into the report form, which sends when Send is pressed.
enum CrashReports {
    static let seenKey = "lastCrashSeen"
    static var folder: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports")
    }

    /// The newest crash file of ours written after `since`.
    static func newest(after since: Date, in folder: URL = folder) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("SpeechKey") && $0.pathExtension == "ips" }
            .compactMap { url in (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { (url, $0) } }
            .filter { $0.1 > since }
            .max { $0.1 < $1.1 }?.0
    }

    /// The part of a crash file that says what happened: the kind of crash, where the app ran
    /// from, and the calls that led to it. Not the whole file, which runs to hundreds of
    /// thousands of characters. The home folder's name is cut from any path.
    static func summary(of file: URL) -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8), let split = text.firstIndex(of: "\n"),
              let head = try? JSONSerialization.jsonObject(with: Data(text[..<split].utf8)) as? [String: Any],
              let body = try? JSONSerialization.jsonObject(with: Data(text[split...].utf8)) as? [String: Any] else { return nil }
        func tidy(_ path: String) -> String { path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
        var lines: [String] = []
        lines.append("Quit unexpectedly: \(head["timestamp"] as? String ?? "time unknown")")
        lines.append("Speech Key \(head["app_version"] as? String ?? "?") (\(head["build_version"] as? String ?? "?")), \(head["os_version"] as? String ?? "?"), \(body["modelCode"] as? String ?? "?")")
        if let path = body["procPath"] as? String { lines.append("Ran from: \(tidy(path))") }
        if let launched = body["procLaunch"] as? String { lines.append("Launched: \(launched)") }
        let exception = body["exception"] as? [String: Any]
        let termination = body["termination"] as? [String: Any]
        lines.append("Kind: \(exception?["type"] as? String ?? "?") \(exception?["signal"] as? String ?? ""), \(termination?["indicator"] as? String ?? "")")
        if let said = body["asi"] as? [String: Any] {
            for (library, notes) in said { lines.append("\(library): \((notes as? [String] ?? []).joined(separator: "; "))") }
        }
        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "?" }
        func calls(_ frames: [[String: Any]]) -> [String] {
            frames.prefix(40).enumerated().map { i, frame in
                let image = (frame["imageIndex"] as? Int).flatMap { $0 < images.count ? images[$0] : nil } ?? "?"
                let symbol = frame["symbol"] as? String ?? "at \(frame["imageOffset"] as? Int ?? 0)"
                return "\(i)  \(image)  \(symbol) + \(frame["symbolLocation"] as? Int ?? 0)"
            }
        }
        let threads = body["threads"] as? [[String: Any]] ?? []
        if let which = body["faultingThread"] as? Int, which < threads.count {
            let thread = threads[which]
            lines.append("Crashed on thread \(which)\((thread["queue"] as? String).map { ", queue \($0)" } ?? "")")
            // The exception's own trail when there is one: it shows where the trouble began.
            let frames = body["lastExceptionBacktrace"] as? [[String: Any]] ?? thread["frames"] as? [[String: Any]] ?? []
            lines.append(contentsOf: calls(frames))
        }
        return lines.joined(separator: "\n")
    }

    /// At launch: the summary of a crash that happened since the last launch, once. The first
    /// launch with this code only notes the time, so old crashes are never dug up.
    static func sinceLastLaunch(defaults: UserDefaults = .standard, in folder: URL = folder, now: Date = Date()) -> String? {
        let seen = defaults.object(forKey: seenKey) as? Date
        defaults.set(now, forKey: seenKey)
        guard let seen, let file = newest(after: seen, in: folder) else { return nil }
        return summary(of: file)
    }
}
