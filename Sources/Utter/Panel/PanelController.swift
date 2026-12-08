import AppKit
import SwiftUI

/// Shows the panel under the menu-bar icon. The view is built once and kept, so opening it is
/// instant; clicking anywhere else closes it.
///
/// Normally it is a popover. Over another app's full screen it can't be: Speech Key is a normal
/// Dock app, and macOS shows a Dock app's windows over someone else's full screen only when they
/// are panels that don't make the app active (the pill is one). A popover isn't, so until 0.2.5
/// clicking the icon over a full-screen app showed nothing (Sean, 2026-12-08). There the same
/// view hangs from the icon in a panel of that kind instead.
@MainActor
final class PanelController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    let model: PanelModel
    private let popover = NSPopover()
    /// Called just before the panel opens, so it shows fresh state.
    var willOpen: (() -> Void)?
    /// Called after it closes, so focus can go back to the app that had it.
    var didClose: (() -> Void)?
    /// Where the panel hangs from when the menu-bar icon isn't on screen (a full menu bar).
    private var anchor: NSWindow?
    /// The panel used over another app's full screen, built the first time it is needed.
    private var floating: FloatingPanel?
    private var clickAway: Any?
    private var spaceChange: NSObjectProtocol?
    private var closedAt = Date.distantPast

    init(model: PanelModel) {
        self.model = model
        super.init()
        let host = NSHostingController(rootView: PanelView(model: model, history: model.history))
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: PanelView.size)
        popover.contentViewController = host
        popover.contentSize = PanelView.size
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        model.actions.close = { [weak self] in self?.close() }
    }

    var isOpen: Bool { popover.isShown || floating?.isVisible == true }

    func toggle(from button: NSStatusBarButton) {
        if isOpen { close(); return }
        // The click that closed the floating panel (it lost focus on mouse-down) mustn't reopen it on mouse-up.
        if Date().timeIntervalSince(closedAt) < 0.3 { return }
        open(from: button)
    }

    /// Another app is in full screen on the space in front.
    private var overFullScreen: Bool {
        !NSApp.isActive && NSApp.currentSystemPresentationOptions.contains(.fullScreen)
    }

    func open(from button: NSStatusBarButton) {
        if overFullScreen { openFloating(under: button); return }
        willOpen?()
        // Typing in the panel needs Utter to be the active app; macOS gives focus back on close.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Opens the panel with no menu-bar icon to hang it from (the icon is hidden behind a full
    /// menu bar): from the top-right corner of the screen, where the icon would be.
    func openWithoutIcon() {
        guard !popover.isShown, let screen = NSScreen.main else { return }
        let frame = NSRect(x: screen.visibleFrame.maxX - 60, y: screen.visibleFrame.maxY - 2, width: 24, height: 2)
        let window = anchor ?? {
            let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.level = .statusBar
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.contentView = NSView(frame: NSRect(origin: .zero, size: frame.size))
            return w
        }()
        anchor = window
        window.setFrame(frame, display: false)
        window.orderFrontRegardless()
        guard let view = window.contentView else { return }
        willOpen?()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func close() {
        if floating?.isVisible == true { closeFloating() } else { popover.performClose(nil) }
    }

    func popoverDidClose(_ notification: Notification) { closed() }

    private func closed() {
        // A fix left waiting on "Add to your glossary?" still counts; it just isn't added.
        if model.prompt != nil { model.answerPrompt(add: false) }
        model.editing = nil
        model.renaming = nil
        if model.page == .settings { model.page = .history }
        anchor?.orderOut(nil)
        didClose?()
    }

    // MARK: - Over another app's full screen

    private func openFloating(under button: NSStatusBarButton) {
        let panel = floating ?? makeFloating()
        floating = panel
        guard let screen = button.window?.screen ?? NSScreen.main else { return }
        willOpen?()
        // Hung from the icon, kept on the screen. With the menu bar tucked away the icon's window
        // can report a place off the top; then it hangs from the top-right, where the icon lives.
        let size = PanelView.size
        var icon = button.window.map { $0.convertToScreen(button.convert(button.bounds, to: nil)) } ?? .zero
        if !screen.frame.intersects(icon) || icon.isEmpty {
            icon = NSRect(x: screen.frame.maxX - 72, y: screen.frame.maxY - 24, width: 24, height: 24)
        }
        let x = min(max(icon.midX - size.width / 2, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        let top = min(icon.minY - 6, screen.frame.maxY - 6)
        panel.setFrame(NSRect(x: x, y: max(top - size.height, screen.frame.minY + 8), width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        // A click in any other app, or a change of space, puts it away, as a popover would.
        clickAway = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closeFloating() }
        }
        spaceChange = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.closeFloating() }
        }
    }

    private func makeFloating() -> FloatingPanel {
        let size = PanelView.size
        let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.closeFloating() }
        // The popover's own material and corners, so it reads as the same panel.
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 12
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        let host = NSHostingView(rootView: PanelView(model: model, history: model.history))
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        panel.contentView = glass
        return panel
    }

    private func closeFloating() {
        guard let panel = floating, panel.isVisible else { return }
        if let clickAway { NSEvent.removeMonitor(clickAway) }
        clickAway = nil
        if let spaceChange { NSWorkspace.shared.notificationCenter.removeObserver(spaceChange) }
        spaceChange = nil
        closedAt = Date()
        panel.orderOut(nil)
        closed()
    }

    func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === floating { closeFloating() }
    }
}

/// A panel that takes typing without making Speech Key the active app, which is what lets it sit
/// over another app's full screen.
private final class FloatingPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    /// ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z normally come from the Edit menu, which only answers while the app is active.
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
