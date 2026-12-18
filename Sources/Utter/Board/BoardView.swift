import AppKit
import SwiftUI

/// A thin strip of mechanical keys, like a tape deck's transport, that does what the fn chords do
/// with no words on it. Hold the mic key and let go; tap it twice to latch it (hands-free); ●
/// latches a meeting like a tape deck's Record; ■ is Esc. Each key carries a small LED, and a
/// small LCD shows the clock, the mic level and the pill's word, the one place words appear.
/// Design: Stephen's mock, `design/clients/speech-key/projects/button-board-01/board.html`
/// in the Backbone redesign repo (2026-12-17).
struct BoardView: View {
    @ObservedObject var model: BoardModel
    @ObservedObject var pill: PillModel
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AfterDictation.key) private var after = AfterDictation.paste.rawValue

    static let keySize: CGFloat = 48

    var body: some View {
        let p = Palette(scheme)
        let gap: CGFloat = model.hints ? (model.vertical ? 8 : 12) : 6
        let layout = model.vertical ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
        layout {
            Grip(vertical: model.vertical, color: p.icon)
            BoardKey(symbol: "mic.fill", tint: p.icon, led: p.red, lit: talkLit, down: model.pressed == .talk || (talkLit && latched),
                     latched: talkLit && latched, hint: Hint(word: "hold", keys: [Keys.globe]), p: p, model: model,
                     help: "Hold to talk, let go to paste. Tap twice to keep listening; tap once more to finish. Keyboard: hold 🌐",
                     onDown: { model.pressed = .talk; model.actions.keyDown(.talk) },
                     onUp: { model.pressed = nil; model.actions.keyUp() })
            BoardKey(symbol: "sparkle", tint: PillModel.utterTint, led: PillModel.utterTint, lit: agentLit, down: model.pressed == .agent || (agentLit && latched),
                     latched: agentLit && latched, hint: Hint(word: "hold", keys: ["⇧", Keys.globe]), p: p, model: model,
                     help: "Hold to talk to the agent. Tap twice to keep listening. Keyboard: hold ⇧ 🌐",
                     onDown: { model.pressed = .agent; model.actions.keyDown(.agent) },
                     onUp: { model.pressed = nil; model.actions.keyUp() })
            BoardKey(symbol: "record.circle.fill", tint: p.red, led: p.red, lit: meeting, down: meeting, latched: meeting,
                     hint: Hint(word: nil, keys: ["⌃", "⌥", Keys.globe]), p: p, model: model,
                     help: meeting ? "End the meeting. Keyboard: ⌃ ⌥ 🌐" : "Start a meeting: both sides are transcribed until you end it. Keyboard: ⌃ ⌥ 🌐",
                     clock: meeting ? model.meetingStartedAt : nil,
                     onDown: { model.actions.toggleMeeting() }, onUp: {})
            BoardKey(symbol: "camera.viewfinder", tint: p.icon, led: p.green, lit: false, down: model.pressed == .snapshot, latched: false,
                     enabled: meeting, hint: Hint(word: nil, keys: ["⌃", Keys.globe]), p: p, model: model,
                     help: "Save a snapshot of the meeting so far. Keyboard: ⌃ 🌐",
                     onDown: { model.pressed = .snapshot; model.actions.snapshot() }, onUp: { model.pressed = nil })
            BoardKey(symbol: "stop.fill", tint: p.icon, led: p.amber, lit: false, down: model.pressed == .stop, latched: false,
                     enabled: recording, hint: Hint(word: nil, keys: ["esc"]), p: p, model: model,
                     help: "Throw away what you're saying. Nothing is pasted. Keyboard: Esc",
                     onDown: { model.pressed = .stop; model.actions.stop() }, onUp: { model.pressed = nil })
            SlideSwitch(selection: $after, vertical: model.vertical, hints: model.hints, p: p)
            LCD(word: word, since: clockSince, levels: pill.levels, live: recording, vertical: model.vertical, p: p)
        }
        .padding(.horizontal, model.vertical ? 8 : 10)
        .padding(.vertical, model.vertical ? 10 : 8)
        .padding(.bottom, model.hints && !model.vertical ? 20 : 0)
        .padding(.leading, model.hints && model.vertical ? 76 : 0)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(p.body)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(p.bodyEdge, lineWidth: 1))
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.25), radius: 18, y: 10)
        )
        .fixedSize()
        .animation(.easeOut(duration: 0.15), value: pill.mode)
        .animation(.easeOut(duration: 0.15), value: model.meetingStartedAt)
    }

    // MARK: - What the pill knows

    private var recording: Bool {
        switch pill.mode { case .listening, .handsFree: true; default: false }
    }
    private var latched: Bool { pill.mode == .handsFree }
    private var talkLit: Bool { recording && !pill.talkingToUtter }
    private var agentLit: Bool { recording && pill.talkingToUtter }
    private var meeting: Bool { model.meetingStartedAt != nil }

    /// The pill's text, in the LCD.
    private var word: String {
        switch pill.mode {
        case .hidden: return meeting ? "Meeting" : "Ready"
        case .listening, .handsFree: return pill.talkingToUtter ? "Agent" : "Listening"
        case .working: return pill.talkingToUtter ? "Thinking" : "Writing"
        case .finishing: return "Writing"
        case .done(let t), .message(let t), .reply(let t): return t
        }
    }

    /// The clock counts the recording, or the meeting when nothing else is running.
    private var clockSince: Date? {
        if recording { return pill.startedAt }
        if case .finishing = pill.mode { return pill.startedAt }
        return model.meetingStartedAt
    }
}

// MARK: - Pieces

/// The board's colours, Day and Night.
private struct Palette {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }

    var body: LinearGradient { grad(dark ? (0x34343a, 0x232327) : (0xe9eaee, 0xd3d5db)) }
    var bodyEdge: Color { dark ? .white.opacity(0.12) : .white.opacity(0.9) }
    var key: LinearGradient { grad(dark ? (0x4a4a52, 0x38383f) : (0xfbfbfc, 0xe6e7eb)) }
    var keyDown: LinearGradient { grad(dark ? (0x2a2a30, 0x33333a) : (0xd6d8de, 0xe2e3e8)) }
    var keyEdge: Color { .black.opacity(dark ? 0.55 : 0.14) }
    var keyLow: Color { .black.opacity(dark ? 0.7 : 0.22) }
    var keyHigh: Color { .white.opacity(dark ? 0.12 : 0.95) }
    var icon: Color { dark ? Color(hex: 0xf0f0f3) : Color(hex: 0x2b2b2f) }
    var iconDim: Color { icon.opacity(0.3) }
    var ledOff: Color { dark ? Color(hex: 0x1b1b1f) : Color(hex: 0xb5b7bd) }
    var red: Color { Color(nsColor: .systemRed) }
    var green: Color { Color(nsColor: .systemGreen) }
    var amber: Color { Color(nsColor: .systemOrange) }
    var lcd: Color { dark ? Color(hex: 0x1a2a1a) : Color(hex: 0xcfd6c8) }
    var lcdInk: Color { dark ? Color(hex: 0x9cf0a0) : Color(hex: 0x20301f) }
    var well: Color { .black.opacity(dark ? 0.3 : 0.14) }

    private func grad(_ c: (Int, Int)) -> LinearGradient {
        LinearGradient(colors: [Color(hex: c.0), Color(hex: c.1)], startPoint: .top, endPoint: .bottom)
    }
}

private extension Color {
    init(hex: Int) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

/// The chord a key stands for, as small key caps.
private struct Hint {
    let word: String?
    let keys: [String]
}

/// One mechanical key: a raised cap with 3 pt of travel, an LED in its corner, and its chord
/// underneath. Momentary keys report mouse down and up; a latched key stays down.
private struct BoardKey: View {
    let symbol: String
    let tint: Color
    let led: Color
    let lit: Bool
    let down: Bool
    let latched: Bool
    var enabled = true
    let hint: Hint
    let p: Palette
    @ObservedObject var model: BoardModel
    let help: String
    var clock: Date? = nil
    let onDown: () -> Void
    let onUp: () -> Void
    @State private var pressing = false

    var body: some View {
        let size = BoardView.keySize
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack {
            shape.fill(down ? p.keyDown : p.key)
                .overlay(shape.strokeBorder(p.keyEdge, lineWidth: 1))
                .overlay(alignment: .top) { Rectangle().fill(p.keyHigh).frame(height: 1).padding(.horizontal, 6).padding(.top, 1).opacity(down ? 0 : 1) }
                .shadow(color: p.keyLow, radius: 0, y: down ? 0 : 3)
                .shadow(color: .black.opacity(down ? 0.15 : 0.25), radius: down ? 1 : 3, y: down ? 1 : 4)
            if let clock, lit {
                ElapsedText(since: clock).foregroundStyle(Color.white)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(enabled ? (lit ? led : tint) : p.iconDim)
            }
            Circle()
                .fill(lit ? led : p.ledOff)
                .frame(width: 5, height: 5)
                .shadow(color: lit ? led : .clear, radius: 3)
                .opacity(latched ? 0.6 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(6)
                .modifier(Breathe(on: latched))
        }
        .frame(width: size, height: size)
        .offset(y: down ? 3 : 0)
        .animation(.easeOut(duration: 0.06), value: down)
        .contentShape(Rectangle())
        .help(help)
        .overlay(alignment: model.vertical ? .leading : .bottom) {
            if model.hints {
                HintCaps(hint: hint, p: p)
                    .offset(x: model.vertical ? -8 : 0, y: model.vertical ? 0 : 6)
                    .alignmentGuide(.leading) { d in d[.trailing] }
                    .alignmentGuide(.bottom) { d in d[.top] }
            }
        }
        .gesture(enabled ? DragGesture(minimumDistance: 0)
            .onChanged { _ in if !pressing { pressing = true; onDown() } }
            .onEnded { _ in pressing = false; onUp() } : nil)
    }
}

/// A latched key's LED breathes.
private struct Breathe: ViewModifier {
    let on: Bool
    @State private var dim = false
    func body(content: Content) -> some View {
        content
            .opacity(on && dim ? 0.45 : 1)
            .onChange(of: on, initial: true) { _, now in
                if now { withAnimation(.easeInOut(duration: 0.8).repeatForever()) { dim = true } }
                else { withAnimation(.easeOut(duration: 0.2)) { dim = false } }
            }
    }
}

private struct HintCaps: View {
    let hint: Hint
    let p: Palette
    var body: some View {
        HStack(spacing: 3) {
            if let w = hint.word { Text(w).font(.system(size: 8, weight: .semibold)).foregroundStyle(p.icon.opacity(0.5)) }
            Keys(hint.keys, size: 8).opacity(0.85)
        }
        .fixedSize()
    }
}

/// Two columns of dots to drag the board by (the whole body drags too).
private struct Grip: View {
    let vertical: Bool
    let color: Color
    var body: some View {
        let dots = Array(repeating: GridItem(.fixed(4), spacing: 3), count: vertical ? 4 : 2)
        LazyVGrid(columns: dots, spacing: 3) {
            ForEach(0..<8, id: \.self) { _ in Circle().fill(color.opacity(0.3)).frame(width: 4, height: 4) }
        }
        .frame(width: vertical ? 34 : 14, height: vertical ? 14 : 34)
        .frame(width: vertical ? BoardView.keySize : 14, height: vertical ? 14 : BoardView.keySize)
    }
}

/// Paste · Copy · Save, the "After you release" setting, where it's used.
private struct SlideSwitch: View {
    @Binding var selection: String
    let vertical: Bool
    let hints: Bool
    let p: Palette
    private let options: [(AfterDictation, String, String)] = [
        (.paste, "doc.on.clipboard", "Paste where you're typing"),
        (.copy, "doc.on.doc", "Copy to the clipboard only"),
        (.save, "tray.and.arrow.down", "Keep in History, paste nothing"),
    ]

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(options, id: \.0) { option, symbol, help in
                let on = selection == option.rawValue
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(on ? p.icon : p.iconDim)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? p.key : LinearGradient(colors: [.clear], startPoint: .top, endPoint: .bottom)))
                    .shadow(color: on ? .black.opacity(0.3) : .clear, radius: 1, y: 1)
                    .contentShape(Rectangle())
                    .help(help + (on ? "" : " (click to choose)"))
                    .onTapGesture { selection = option.rawValue }
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.well))
        .overlay(alignment: vertical ? .leading : .bottom) {
            if hints {
                HintCaps(hint: Hint(word: "after", keys: ["⌘", "V"]), p: p)
                    .offset(x: vertical ? -8 : 0, y: vertical ? 0 : 6)
                    .alignmentGuide(.leading) { d in d[.trailing] }
                    .alignmentGuide(.bottom) { d in d[.top] }
            }
        }
    }
}

/// The clock, a level meter and the pill's word.
private struct LCD: View {
    let word: String
    let since: Date?
    let levels: [CGFloat]
    let live: Bool
    let vertical: Bool
    let p: Palette

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let since { ElapsedText(since: since) } else { Text("00:00").opacity(0.35) }
            }
            .font(.system(size: 13, weight: .semibold, design: .monospaced).monospacedDigit())
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(levels.dropFirst(1).prefix(8).enumerated()), id: \.offset) { _, l in
                    RoundedRectangle(cornerRadius: 1).fill(p.lcdInk.opacity(live ? 0.9 : 0.25))
                        .frame(width: vertical ? 3 : 4, height: live ? max(3, min(10, 3 + l * 9)) : 3)
                }
            }
            .frame(height: 10)
            .animation(.easeOut(duration: 0.09), value: levels)
            Text(word.uppercased())
                .font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(0.6)
                .lineLimit(1).minimumScaleFactor(0.6)
                .opacity(0.8)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 4)
        .foregroundStyle(p.lcdInk)
        .frame(width: vertical ? BoardView.keySize : 78, height: vertical ? 78 : BoardView.keySize)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.lcd)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.black.opacity(0.3), lineWidth: 1)))
    }
}

/// mm:ss since a moment, ticking.
private struct ElapsedText: View {
    let since: Date
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            Text(Self.clock(context.date.timeIntervalSince(since)))
                .font(.system(size: 13, weight: .semibold, design: .monospaced).monospacedDigit())
        }
    }
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
