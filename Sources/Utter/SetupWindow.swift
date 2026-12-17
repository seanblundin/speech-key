import AppKit
import SwiftUI

/// First-run checklist. Each row turns green on its own as Sean grants things in System Settings.
@MainActor
final class SetupModel: ObservableObject {
    @Published var mic = false
    @Published var micAsked = false
    @Published var keys = false
    @Published var paste = false
    @Published var globe = false
    @Published var engine: DictationController.EngineState = .loading
    /// The first-time model download, 0 to 1; nil when nothing is downloading.
    @Published var download: Double?
    /// The menu bar is too full to show Speech Key's icon.
    @Published var iconHidden = false
    /// Whether Speech Key opens at login. Nil hides the choice (the app is running from the download).
    @Published var launchAtLogin: Bool?

    var allDone: Bool { mic && keys && paste && globe && engine == .ready }

    func refresh(engine state: DictationController.EngineState, download: Double? = nil, iconHidden: Bool = false) {
        self.download = download
        self.iconHidden = iconHidden
        mic = Permissions.mic == .granted
        micAsked = Permissions.mic != .notAsked
        keys = Permissions.keys
        paste = Permissions.paste
        globe = Permissions.globeKeyDoesNothing
        engine = state
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.17, blue: 0.22), Color(red: 0.05, green: 0.05, blue: 0.07)],
                                             startPoint: .top, endPoint: .bottom))
                    Image(systemName: "waveform").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Speech Key").font(.system(size: 20, weight: .semibold, design: .rounded))
                    Text("Hold fn and talk. Everything stays on this Mac.").foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                // First, so it's plain the download is already running while the rest is set up
                // (Sean, 2026-11-26: it looked like the download only began after the other steps).
                SetupRow(done: model.engine == .ready, title: "Speech model", detail: engineDetail, button: nil,
                         progress: model.engine == .loading ? model.download : nil) {}
                Divider().padding(.leading, 38)
                SetupRow(done: model.mic, title: "Microphone",
                         detail: "To hear you. Audio is never saved or sent anywhere.",
                         button: model.mic ? nil : (model.micAsked ? "Open Settings" : "Allow")) {
                    if model.micAsked { Permissions.openMicrophoneSettings() } else { Permissions.requestMic { _ in } }
                }
                Divider().padding(.leading, 38)
                #if APPSTORE
                SetupRow(done: model.keys, title: "Input Monitoring",
                         detail: "To notice the fn key. Speech Key only watches fn and the keys pressed with it.",
                         button: model.keys ? nil : "Allow") { Permissions.promptKeys(); Permissions.openKeysSettings() }
                Divider().padding(.leading, 38)
                SetupRow(done: model.paste, title: "Accessibility",
                         detail: "To paste where your cursor is. Without it, your words are copied for you to paste.",
                         button: model.paste ? nil : "Allow") { Permissions.promptKeys(); Permissions.openAccessibilitySettings() }
                #else
                SetupRow(done: model.keys, title: "Accessibility",
                         detail: "To notice the fn key and paste where your cursor is.",
                         button: model.keys ? nil : "Open Settings") { Permissions.openAccessibilitySettings() }
                #endif
                Divider().padding(.leading, 38)
                SetupRow(done: model.globe, title: "Globe key set to Do Nothing",
                         detail: "Keyboard → “Press 🌐 key to” → Do Nothing, so fn doesn’t also open emoji.",
                         button: model.globe ? nil : "Open Settings") { Permissions.openKeyboardSettings() }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
                // On to begin with: a key you talk into has to be there after a restart
                // (a first outside user lost the app at every restart, 2026-12-16).
                if let on = model.launchAtLogin {
                    Toggle(isOn: Binding(get: { on }, set: { setLaunchAtLogin($0) })) {
                        (Text("Launch at login") + Text(", so Speech Key is there after a restart").foregroundStyle(.secondary))
                            .font(.callout)
                    }
                    .toggleStyle(.checkbox)
                    .padding(.leading, 12)
                }
            }

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Hold fn to talk, let go to paste", systemImage: "keyboard")
                    Label("Double-tap fn for hands-free, tap fn to finish", systemImage: "hand.raised")
                    Label("Esc cancels", systemImage: "escape")
                    Label(model.iconHidden ? "Your menu bar is full, so the Speech Key icon is hidden. Hold ⌘ and drag one off to make room."
                                           : "History and settings are under this icon in your menu bar",
                          systemImage: "waveform")
                        .foregroundStyle(model.iconHidden ? Color.orange : Color.secondary)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                Spacer()
                Button(model.allDone ? "Start talking" : "Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private var engineDetail: String {
        switch model.engine {
        case .loading:
            guard let done = model.download else { return "Getting ready…" }
            let total = 0.7
            return String(format: "Downloading while you set up the rest: %.1f of %.1f GB. One time only; after this it works offline.", done * total, total)
        case .ready: return "On this Mac and ready. Nothing you say leaves it."
        case .failed(let why): return "Couldn’t load: \(why)"
        }
    }
}

private struct SetupRow: View {
    let done: Bool
    let title: String
    let detail: String
    let button: String?
    /// A download in progress, 0 to 1.
    var progress: Double? = nil
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 18))
                .foregroundStyle(done ? Color.green : Color.secondary)
                .frame(width: 22)
                .animation(.spring(response: 0.3), value: done)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let progress {
                    ProgressView(value: min(max(progress, 0), 1)).progressViewStyle(.linear).controlSize(.small).padding(.top, 3)
                }
            }
            Spacer(minLength: 8)
            if let button { Button(button, action: action) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
    }
}

@MainActor
final class SetupWindowController {
    let model = SetupModel()
    private var window: NSWindow?
    private var timer: Timer?
    var engineState: () -> DictationController.EngineState = { .loading }
    var download: () -> Double? = { nil }
    var iconHidden: () -> Bool = { false }
    /// Whether the app opens at login; nil when that can't be offered.
    var launchAtLogin: () -> Bool? = { nil }
    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var onAllDone: (() -> Void)?
    /// Called when the window closes, so focus can go back to the app that had it.
    var onClose: (() -> Void)?

    func show() {
        model.refresh(engine: engineState(), download: download(), iconHidden: iconHidden())
        model.launchAtLogin = launchAtLogin()
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            let choose: (Bool) -> Void = { [weak self] on in
                guard let self else { return }
                self.setLaunchAtLogin(on)
                self.model.launchAtLogin = self.launchAtLogin()   // what macOS says now, in case it refused
            }
            w.contentView = NSHostingView(rootView: SetupView(model: model, setLaunchAtLogin: choose) { [weak self] in self?.close() })
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let wasDone = self.model.allDone
                self.model.refresh(engine: self.engineState(), download: self.download(), iconHidden: self.iconHidden())
                if !wasDone && self.model.allDone { self.onAllDone?() }
            }
        }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
        onClose?()
    }

    var isVisible: Bool { window?.isVisible == true }
}
