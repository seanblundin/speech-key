import AppKit
import SwiftUI

/// Shows the panel hanging under the menu-bar icon, the way the system's own menu-bar panels do
/// (Control Center, Wi-Fi): no arrow, and the icon lit while it is open. Clicking anywhere else
/// closes it. The view is built once and kept, so opening is instant; the window around it is
/// new every time. A window kept for days ends up stuck on one space: AppKit says it is open and
/// has the keyboard, and the window server says it is not on screen (the log on Sean's Mac,
/// 2026-12-13 to 15: 27 openings in a row that nobody could see; the pill had the same trouble
/// and the same cure). A moment after opening, the window server is asked, and a panel that
/// isn't on screen is rebuilt once more.
///
/// A plain macOS menu under the icon was tried for a day (2026-12-09) and thrown out: a menu
/// can't do double-click to edit, search or tabs (Sean: "this new UI is trash"). So the panel
/// stays, and every opening and closing is logged with its cause, plus whether the panel really
/// was on screen a moment after opening, so one that vanishes can be explained from the log.
///
/// It is a panel that takes typing without making Speech Key the app in front, the same kind as
/// the pill. That is the only kind of window macOS will show over someone else's full screen for
/// an app that lives in the Dock. Until 0.2.6 this was a popover, which showed nothing there
/// (Sean, 2026-12-08). 0.2.5 tried to keep the popover and switch to a panel only over a full
/// screen, by asking macOS whether one was showing (`NSApp.currentSystemPresentationOptions`).
/// That answers "no" whenever Speech Key isn't the app in front, which is exactly when the
/// question matters, so the switch never happened. Don't bring the question back: one way of
/// opening, everywhere, has nothing to get wrong.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let model: PanelModel
    /// Called just before the panel opens, so it shows fresh state.
    var willOpen: (() -> Void)?
    /// Called after it closes, so focus can go back to the app that had it.
    var didClose: (() -> Void)?
    private var panel: HangingPanel!
    /// The frosted background with the panel's view in it: built once, moved into each new window.
    private var content: NSView!
    private weak var litButton: NSStatusBarButton?
    private var clickAway: Any?
    private var clickInApp: Any?
    private var spaceChange: NSObjectProtocol?
    private var shown = false
    private var openedAt = Date.distantPast
    private var closedAt = Date.distantPast
    private static let corner: CGFloat = 14

    init(model: PanelModel) {
        self.model = model
        super.init()
        content = makeContent()
        panel = makePanel()
        model.actions.close = { [weak self] in self?.close() }
    }

    var isOpen: Bool { shown }
    /// The first moments after opening, while macOS may still be moving Speech Key to the front.
    private var settling: Bool { Date().timeIntervalSince(openedAt) < 0.6 }

    func toggle(from button: NSStatusBarButton) {
        if shown { close("asked again"); return }
        // The mouse-down that closed it mustn't open it again on mouse-up.
        if Date().timeIntervalSince(closedAt) < 0.3 { return }
        open(from: button)
    }

    /// Opens the panel with no menu-bar icon to hang it from (the icon is hidden behind a full
    /// menu bar): from the top-right corner of the screen, where the icon would be.
    func openWithoutIcon() { open(from: nil) }

    func open(from button: NSStatusBarButton?) {
        guard !shown, let screen = button?.window?.screen ?? NSScreen.main else { return }
        willOpen?()
        let size = PanelView.size
        // Hung from the icon and kept on the screen. With no icon, or with the menu bar tucked
        // away so the icon reports a place off the screen, it hangs from the top-right instead.
        var icon = button.flatMap { b in b.window.map { $0.convertToScreen(b.convert(b.bounds, to: nil)) } } ?? .zero
        if icon.isEmpty || !screen.frame.intersects(icon) {
            icon = NSRect(x: screen.frame.maxX - 72, y: screen.visibleFrame.maxY, width: 24, height: screen.frame.maxY - screen.visibleFrame.maxY)
        }
        let x = min(max(icon.midX - size.width / 2, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        let top = min(icon.minY, screen.frame.maxY) - 5
        let place = NSRect(x: x, y: max(top - size.height, screen.frame.minY + 8), width: size.width, height: size.height)
        replacePanel()
        // It drops into place: a short fade and a few points of travel.
        panel.setFrame(place.offsetBy(dx: 0, dy: 6), display: true)
        panel.alphaValue = 0
        shown = true
        openedAt = Date()
        UtterLog.write("panel open, \(button == nil ? "no icon" : "under icon"), at \(Int(place.minX)),\(Int(place.minY)) on a \(Int(screen.frame.width))x\(Int(screen.frame.height)) screen, \(Self.scene())")
        let opening = openedAt
        for delay in [0.3, 1.0] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.logWhereItIs(opening, after: delay) } }
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(place, display: true)
        }
        // The icon stays lit while its panel is open. Set a beat later: the click itself un-lights it.
        litButton = button
        DispatchQueue.main.async { [weak self] in if self?.shown == true { self?.litButton?.highlight(true) } }
        // A click anywhere else, or a change of space, puts it away.
        clickAway = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close("click in another app") }
        }
        clickInApp = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                // A click on the icon is the icon's to handle (it closes the panel on mouse-up).
                if let self, event.window !== self.panel, event.window !== self.litButton?.window { self.close("click elsewhere in Speech Key") }
            }
            return event
        }
        spaceChange = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.shown else { return }
                // A Dock click over another app's full screen: macOS brings Speech Key to the front and
                // slides to another space a moment after the panel opens. The panel goes along (it is
                // on every space); it only closes for a change of space the user makes later.
                if self.settling {
                    UtterLog.write("panel: space changed while opening; staying, \(Self.scene())")
                    self.panel.makeKeyAndOrderFront(nil)
                } else { self.close("space changed") }
            }
        }
    }

    func close(_ why: String = "asked") {
        guard shown else { return }
        shown = false
        closedAt = Date()
        UtterLog.write(String(format: "panel closed after %.2fs: %@, ", closedAt.timeIntervalSince(openedAt), why) + Self.scene())
        if let clickAway { NSEvent.removeMonitor(clickAway) }
        if let clickInApp { NSEvent.removeMonitor(clickInApp) }
        clickAway = nil
        clickInApp = nil
        if let spaceChange { NSWorkspace.shared.notificationCenter.removeObserver(spaceChange) }
        spaceChange = nil
        litButton?.highlight(false)
        litButton = nil
        let closing = panel!
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.09
            closing.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Unless it has been opened again meanwhile (the same window only if it is still closed).
            MainActor.assumeIsolated { if let self, !self.shown, self.panel === closing { closing.orderOut(nil) } }
        })
        // A fix left waiting on "Add to your glossary?" still counts; it just isn't added.
        if model.prompt != nil { model.answerPrompt(add: false) }
        model.editing = nil
        model.renaming = nil
        if model.page == .settings { model.page = .history }
        didClose?()
    }

    func windowDidResignKey(_ notification: Notification) {
        // A Dock click opens the panel while macOS is still bringing Speech Key to the front, and
        // that shuffle can take the keyboard away for a moment. Take it back instead of closing.
        if shown, settling {
            UtterLog.write("panel: lost the keyboard while opening; taking it back, \(Self.scene())")
            DispatchQueue.main.async { [weak self] in if self?.shown == true { self?.panel.makeKey() } }
            return
        }
        close("lost the keyboard")
    }

    /// Who is in front, for the log.
    private static func scene() -> String {
        "in front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"), Speech Key \(NSApp.isActive ? "active" : "not active")"
    }

    /// Asks the window server whether the panel is really on screen (AppKit says yes even for a
    /// window stuck on another space), and writes that down.
    private func logWhereItIs(_ opening: Date, after delay: TimeInterval) {
        guard openedAt == opening else { return }
        let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(panel.windowNumber)) as? [[String: Any]])?.first
        let onScreen = (info?[kCGWindowIsOnscreen as String] as? Bool) ?? false
        let layer = info?[kCGWindowLayer as String] as? Int ?? -1
        UtterLog.write("panel \(delay)s after opening: \(shown ? "open" : "closed"), on screen \(onScreen), layer \(layer), alpha \(panel.alphaValue), has keyboard \(panel.isKeyWindow), on this space \(panel.isOnActiveSpace), \(Self.scene())")
        // Open as far as AppKit knows, but not on screen: one more new window, in the same place.
        guard shown, !onScreen, delay < 0.5 else { return }
        let frame = panel.frame
        replacePanel()
        panel.setFrame(frame, display: true)
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        UtterLog.write("panel wasn't on screen; rebuilt it")
    }

    /// Moves the panel's view into a new window and throws the old window away.
    private func replacePanel() {
        let old = panel
        old?.delegate = nil            // or closing it would look like losing the keyboard
        old?.orderOut(nil)
        old?.contentView = nil
        panel = makePanel()
        old?.close()
    }

    private func makePanel() -> HangingPanel {
        let size = PanelView.size
        let panel = HangingPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close("esc") }
        content.frame = NSRect(origin: .zero, size: size)
        panel.contentView = content
        return panel
    }

    private func makeContent() -> NSView {
        let size = PanelView.size
        // The material the system's own menu-bar panels use, with their rounded corners.
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = Self.roundedMask(radius: Self.corner)
        let host = NSHostingView(rootView: PanelView(model: model, history: model.history))
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        let edge = PanelEdge(frame: glass.bounds)
        edge.radius = Self.corner
        edge.autoresizingMask = [.width, .height]
        glass.addSubview(edge)
        return glass
    }

    /// A stretchable rounded rectangle: the shape the frosted background is cut to.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// A panel that takes typing without making Speech Key the app in front, which is what lets it
/// open over another app's full screen.
private final class HangingPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    /// ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z normally come from the Edit menu, which only answers while Speech
    /// Key is the app in front. Here it usually isn't, so the panel answers them itself.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return false }
        let action: Selector? = switch event.charactersIgnoringModifiers {
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        case "a": #selector(NSText.selectAll(_:))
        case "z": Selector(("undo:"))
        default: nil
        }
        return action.map { NSApp.sendAction($0, to: nil, from: self) } ?? false
    }
}

/// The hairline around the panel, so its edge reads against any background, light or dark.
private final class PanelEdge: NSView {
    var radius: CGFloat = 14
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
        path.lineWidth = 1
        path.stroke()
    }
}
