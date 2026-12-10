import AppKit

/// "Report a problem" in Settings: writes a short plain-text report, shows it in Finder, and
/// opens an email to attach it to (Sean, 2026-12-10: "There definitely should be a bug report
/// button somewhere").
///
/// Nothing is sent by the app. The report is a file on the Mac; it only goes anywhere if the
/// person attaches it and presses Send, and being plain text, they can read it first. It holds
/// the end of the diagnostics log: what the app did and when, with the names of the apps and
/// meeting folders involved. Lines that quote what was said (voice commands, glossary changes)
/// are left out.
enum ProblemReport {
    static let address = "hello@seanblundin.com"
    static let fileName = "Speech Key report.txt"
    /// How much of the log goes in: enough for the last day or so of ordinary use.
    static let linesKept = 400

    static var shortVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    static var version: String { "\(shortVersion) (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))" }

    static var system: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion), \(model)"
    }

    private static var model: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var chars = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &chars, &size, nil, 0)
        return String(cString: chars)
    }

    /// The report: a few facts about the setup, then the end of the log.
    static func text(log: String, facts: [String]) -> String {
        var out = ["Speech Key \(version)", system]
        out += facts
        out += ["", "The last things Speech Key did (times are this Mac's clock; what you said is left out):", ""]
        out += kept(log)
        return out.joined(separator: "\n") + "\n"
    }

    /// The end of the log, without the lines that quote speech: a voice command and its answer,
    /// and glossary changes, which are words and names the person taught it.
    static func kept(_ log: String) -> [String] {
        let lines = log.split(separator: "\n", omittingEmptySubsequences: true).filter { line in
            let message = line.drop { $0 != " " }.dropFirst()   // after the time
            return !message.hasPrefix("command ") && !message.hasPrefix("glossary")
        }
        // A meeting writes two lines of sound levels every ten seconds, which would push everything
        // else out. Each run of them is cut down to its first two and last two.
        var out: [String] = []
        var run: [String] = []
        func endRun() {
            if run.count <= 4 { out += run } else { out += run.prefix(2) + ["   (\(run.count - 4) more like these)"] + run.suffix(2) }
            run = []
        }
        for line in lines.suffix(linesKept * 20) {
            if line.contains("s audio, rms ") { run.append(String(line)) } else { endRun(); out.append(String(line)) }
        }
        endRun()
        return Array(out.suffix(linesKept))
    }

    /// Writes the report beside the log and returns where it is.
    static func write(facts: [String]) -> URL? {
        let log = (try? String(contentsOf: UtterLog.url, encoding: .utf8)) ?? ""
        let url = UtterLog.url.deletingLastPathComponent().appendingPathComponent(fileName)
        do { try text(log: log, facts: facts).write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url
    }

    /// An email to us, started for them: what to write, and what to attach.
    static var email: URL? {
        let body = """
        What went wrong, and what were you doing when it happened?



        ---
        Please attach “\(fileName)”. Finder is showing it now. It is a short list of what the app did lately, without what you said, and you can read it before you send it.
        Speech Key \(version), \(system)
        """
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = address
        parts.queryItems = [URLQueryItem(name: "subject", value: "Speech Key \(shortVersion) problem"), URLQueryItem(name: "body", value: body)]
        // Some mail clients read a bare "+" in a mailto as a space, so it is spelled out.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }
}
