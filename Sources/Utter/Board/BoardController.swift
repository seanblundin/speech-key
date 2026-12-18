import AppKit
import SwiftUI

/// The button board's window: a thin strip of keys that floats in front of everything, like the
/// pill, and never takes focus, so what you dictate still lands in the app you were using
/// (Stephen, 2026-12-17: "a little tool on my window that I can pull up", for people who would
/// rather click than learn the chords). Settings turn it on, flip it vertical and hide its hints;
/// dragging it anywhere moves it, and it remembers where it was put.
@MainActor
final class BoardController: NSObject, NSWindowDelegate {
    static let shownKey = "boardShown"
    static let verticalKey = "boardVertical"
    static let hintsKey = "boardHints"
    private static let originKey = "boardOrigin"

    let model: BoardModel
    private var panel: NSPanel?
    private var settingsWatch: NSObjectProtocol?

    init(pill: PillModel) {
        model = BoardModel(pill: pill)
        super.init()
        settingsWatch = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    var isShown: Bool { panel?.isVisible ?? false }

    /// Reads the settings and makes the window match: shown or not, which way round, hints or not.
    func apply() {
        let d = UserDefaults.standard
        let vertical = d.bool(forKey: Self.verticalKey)
        let hints = d.object(forKey: Self.hintsKey) == nil ? true : d.bool(forKey: Self.hintsKey)
        if model.vertical != vertical { model.vertical = vertical }
        if model.hints != hints { model.hints = hints }
        if d.bool(forKey: Self.shownKey) { show() } else { hide() }
    }

    func show() {
        if panel == nil { panel = makePanel() }
        guard let panel else { return }
        let fresh = !panel.isVisible
        fit(panel)
        if fresh { place(panel) }
        panel.orderFrontRegardless()
        if fresh { UtterLog.write("button board shown, \(model.vertical ? "vertical" : "horizontal")") }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        UtterLog.write("button board hidden")
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.delegate = self
        let host = BoardHostingView(rootView: BoardView(model: model, pill: model.pill))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        return panel
    }

    /// The window takes the board's size (it changes with orientation and hints), keeping its
    /// top-left corner where it was, and stays on the screen.
    private func fit(_ panel: NSPanel) {
        guard let host = panel.contentView else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        var frame = panel.frame
        frame.origin.y += frame.height - size.height
        frame.size = size
        panel.setFrame(Self.onScreen(frame), display: true)
    }

    /// Where it was last left, or the bottom-right corner of the screen with the mouse.
    private func place(_ panel: NSPanel) {
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let parts = saved.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 {
                panel.setFrame(Self.onScreen(NSRect(origin: NSPoint(x: parts[0], y: parts[1]), size: panel.frame.size)), display: true)
                return
            }
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - 24, y: visible.minY + 24))
    }

    private static func onScreen(_ frame: NSRect) -> NSRect {
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main ?? NSScreen.screens[0]
        let v = screen.visibleFrame
        var f = frame
        f.origin.x = min(max(f.origin.x, v.minX), max(v.minX, v.maxX - f.width))
        f.origin.y = min(max(f.origin.y, v.minY), max(v.minY, v.maxY - f.height))
        return f
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel, panel.isVisible else { return }
        UserDefaults.standard.set("\(Int(panel.frame.origin.x)),\(Int(panel.frame.origin.y))", forKey: Self.originKey)
    }
}

/// A click on a key counts even though the window is never key: every click on a
/// non-activating panel is a "first mouse".
private final class BoardHostingView: NSHostingView<BoardView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @MainActor required init(rootView: BoardView) { super.init(rootView: rootView) }
    @MainActor required init?(coder: NSCoder) { nil }
}
