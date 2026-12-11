import AppKit

/// "Report a problem" in Settings: a short form in the panel (what went wrong, an email for a
/// reply if they want one, and a report of what the app did lately), sent when they press Send
/// (Sean, 2026-12-10: "There definitely should be a bug report button somewhere", and of a first
/// version that started an email instead: "Send / report button def best option here").
///
/// This is the one time Speech Key sends anything a person wrote, so it is all in plain sight:
/// nothing goes until Send is pressed, the form shows the report word for word before it goes,
/// and the report can be left out. The report is the end of the diagnostics log: what the app
/// did and when, with the names of the apps and meeting folders involved. Lines that quote what
/// was said (voice commands, glossary changes) are left out.
enum ProblemReport {
    static let address = "hello@seanblundin.com"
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

    /// The report for this Mac, right now.
    static func current(facts: [String]) -> String {
        text(log: (try? String(contentsOf: UtterLog.url, encoding: .utf8)) ?? "", facts: facts)
    }

    static let endpoint = URL(string: "https://speechkeyapp.com/api/report")!

    /// What goes over the wire, and nothing else.
    struct Payload: Codable, Equatable {
        var message: String
        var email: String
        var version: String
        var system: String
        /// Empty when the person unticked it.
        var report: String
    }

    /// Sends one report. True once the server has said it has it.
    static func send(_ payload: Payload) async -> Bool {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let body = try? JSONEncoder().encode(payload) else { return false }
        request.httpBody = body
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }
}
