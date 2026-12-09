import AppKit

/// The menu under the menu-bar icon: an ordinary macOS menu, drawn by the system.
///
/// It is the plain kind on purpose. A menu is the one thing macOS shows from a menu-bar icon
/// over every app, another app's full screen included, with nothing for Speech Key to get wrong.
/// The panel used to hang here instead: as a popover it showed nothing over a full screen, and
/// as its own panel (0.2.6, never released) it opened over most full-screen apps but not over
/// Claude's (Sean, 2026-12-09: "should we go back to traditional top menu bar design?"). So the
/// menu holds what is wanted in the moment, at one click each, and the panel is one item away
/// ("Open Speech Key"), opened the way a click on the Dock icon opens it.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    /// One line of the menu, before it becomes an `NSMenuItem`. Kept plain so it can be checked
    /// without putting a menu on screen (`--render-pill` writes them to menu.txt).
    enum Row {
        case status(String, NSColor)
        case header(String)
        case action(String, detail: String? = nil, hint: String? = nil, run: () -> Void)
        case separator

        var line: String {
            switch self {
            case .status(let text, _): "(\(text))"
            case .header(let text): "[\(text)]"
            case .action(let title, let detail, _, _): detail.map { "\(title)  |  \($0)" } ?? title
            case .separator: "----"
            }
        }
    }

    let menu = NSMenu()
    private let model: PanelModel
    /// Brings the model up to date just before the menu shows.
    var refresh: () -> Void = {}
    /// Opens the panel, on the given page if any.
    var openPanel: (PanelModel.Page?) -> Void = { _ in }
    /// Something was copied from the menu, which closes without a word of its own.
    var copied: () -> Void = {}

    static let dictationsShown = 5
    static let meetingsShown = 3
    static let titleLength = 58

    init(model: PanelModel) {
        self.model = model
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()
        for row in rows() { menu.addItem(item(row)) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        UtterLog.write("menu opened over \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
    }

    /// What the menu holds right now, top to bottom.
    func rows() -> [Row] {
        var rows: [Row] = []
        let live = model.meetingStartedAt != nil
        // Anything that needs fixing, each one a click from its fix. (A hidden icon can't be told
        // about here: this menu is under it.)
        let problems = model.problems.filter { $0.id != "icon" }
        // The status line, unless the first fix below already says the same thing.
        if live || model.isReady || !problems.contains(where: { $0.id == "ax" }) {
            rows.append(.status(live ? "Recording a meeting" : model.status, live ? .systemRed : model.statusColor))
        }
        for p in problems {
            rows.append(.action(p.text, hint: p.button, run: p.fix))
        }
        rows.append(.separator)
        if live {
            rows.append(.action("Take a Snapshot", run: model.actions.snapshot))
            rows.append(.action("End Meeting", run: model.actions.endMeeting))
        } else {
            rows.append(.action("Start a Meeting", run: model.actions.startMeeting))
        }

        let dictations = model.history.items.lazy.filter { $0.isDictation && !$0.text.isEmpty }.prefix(Self.dictationsShown)
        if !dictations.isEmpty {
            rows.append(.separator)
            rows.append(.header("Copy a dictation"))
            for d in dictations {
                rows.append(.action(Self.oneLine(d.text), hint: Self.hint(d.text)) { [weak self] in
                    self?.model.copy(d.text)
                    self?.copied()
                })
            }
        }
        let meetings = model.meetings.prefix(Self.meetingsShown)
        if !meetings.isEmpty {
            rows.append(.separator)
            rows.append(.header("Copy a meeting’s file path"))
            for m in meetings {
                let when = PanelFormat.time(m.started) + (m.length.map { " · " + PanelFormat.duration($0) } ?? "")
                rows.append(.action(Self.oneLine(m.title ?? "Meeting"), detail: when, hint: m.mainFile.path) { [weak self] in
                    self?.model.copy(m.mainFile.path)
                    self?.copied()
                })
            }
        }

        rows.append(.separator)
        rows.append(.action("Open Speech Key") { [weak self] in self?.openPanel(nil) })
        rows.append(.action("Settings…") { [weak self] in self?.openPanel(.settings) })
        rows.append(.separator)
        rows.append(.action("Quit Speech Key", run: model.actions.quit))
        return rows
    }

    private func item(_ row: Row) -> NSMenuItem {
        switch row {
        case .separator:
            return .separator()
        case .header(let text):
            return .sectionHeader(title: text)
        case .status(let text, let color):
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.image = Self.dot(color)
            return item
        case .action(let title, let detail, let hint, let run):
            let item = RunItem(title: title, run: run)
            item.toolTip = hint
            if let detail {
                if #available(macOS 14.4, *) { item.subtitle = detail } else { item.title = "\(title) · \(detail)" }
            }
            return item
        }
    }

    /// A dictation or a title as one short line: a menu is as wide as its longest item.
    static func oneLine(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard flat.count > titleLength else { return flat }
        // Cut at the end of a word, unless that would throw away a lot of the line.
        var cut = flat.prefix(titleLength)
        let midWord = flat[cut.endIndex].isLetter || flat[cut.endIndex].isNumber
        if midWord, let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > titleLength * 2 / 3 { cut = cut[..<space] }
        return cut.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }

    /// The whole text, shown when the pointer rests on a line that was cut short.
    private static func hint(_ text: String) -> String? {
        oneLine(text) == text ? nil : String(text.prefix(700))
    }

    /// The small colored dot beside the status line. Not a template, so it keeps its color.
    private static func dot(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// A menu item that runs a closure.
private final class RunItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}
