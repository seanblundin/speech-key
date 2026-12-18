import AppKit
import SwiftUI

/// Renders every pill state to PNGs over light and dark backgrounds, for design review
/// without needing screen-recording permission: `Utter --render-pill <dir>`.
@MainActor
enum PillRenderer {
    static func renderAll(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let modes: [(String, PillModel.Mode)] = [
            ("1-listening", .listening), ("2-handsfree", .handsFree), ("2b-handsfree-finishing", .finishing(42)), ("3-working", .working),
            ("4-done-fixed", .done("Fixed NOVA, Tighe")), ("5-done", .done("Pasted")), ("6-message", .message("I missed that one")),
            ("9-utter-listening", .listening), ("9-utter-handsfree", .handsFree), ("9-utter-thinking", .working),
            ("9-utter-done", .done("Got it: Neve → Niamh from now on")),
        ]
        let voice: [CGFloat] = [0.05, 0.12, 0.30, 0.55, 0.72, 0.95, 0.70, 0.50, 0.33, 0.15, 0.06]
        for (name, mode) in modes {
            // "clear": no backdrop, for laying the pill over other images (App Store screenshots).
            for (bgName, bg) in [("light", Color(white: 0.96)), ("dark", Color(red: 0.12, green: 0.13, blue: 0.16)), ("clear", Color.clear)] {
                let model = PillModel()
                model.mode = mode
                model.levels = voice
                model.startedAt = Date().addingTimeInterval(-42)
                model.talkingToUtter = name.hasPrefix("9-")
                let view = ZStack {
                    bg
                    PillView(model: model)
                }
                .frame(width: 360, height: 64)
                .environment(\.colorScheme, bgName == "light" ? .light : .dark)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
                try? png.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(bgName).png"))
            }
        }
        // The two windows, with sample content.
        let setupModel = SetupModel()
        setupModel.mic = true; setupModel.micAsked = true; setupModel.keys = false; setupModel.paste = false; setupModel.globe = false
        setupModel.engine = .ready
        write(SetupView(model: setupModel, onDone: {}).background(Color(nsColor: .windowBackgroundColor)), to: "\(dir)/7-setup.png")

        renderBoard(to: dir)
        print("rendered pill states to \(dir)")
    }

    /// The button board in each of its states, light and dark, and once vertical.
    static func renderBoard(to dir: String) {
        let now = Date()
        func state(_ mode: PillModel.Mode, agent: Bool = false, meeting: Bool = false, since: TimeInterval = 0) -> (PillModel, BoardModel) {
            let pill = PillModel()
            pill.mode = mode
            pill.talkingToUtter = agent
            pill.startedAt = now.addingTimeInterval(-since)
            if mode == .listening || mode == .handsFree { pill.levels = [0.05, 0.12, 0.30, 0.55, 0.72, 0.95, 0.70, 0.50, 0.33, 0.15, 0.06] }
            let board = BoardModel(pill: pill)
            if meeting { board.meetingStartedAt = now.addingTimeInterval(-754) }
            return (pill, board)
        }
        let states: [(String, (PillModel, BoardModel))] = [
            ("1-ready", state(.hidden)),
            ("2-holding", state(.listening, since: 4)),
            ("3-latched", state(.handsFree, since: 63)),
            ("4-pasted", state(.done("Pasted"))),
            ("5-agent", state(.listening, agent: true, since: 2)),
            ("6-meeting", state(.hidden, meeting: true)),
            ("7-meeting-and-dictating", state(.handsFree, meeting: true, since: 7)),
            ("8-cancelled", state(.message(PillWords.cancelled))),
        ]
        for (name, (pill, board)) in states {
            for vertical in [false, true] where !vertical || name == "3-latched" {
                board.vertical = vertical
                for (bgName, bg, scheme) in [("light", Color(white: 0.92), ColorScheme.light), ("dark", Color(red: 0.12, green: 0.13, blue: 0.16), .dark)] {
                    let view = ZStack { bg; BoardView(model: board, pill: pill).padding(28) }
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
                    try? png.write(to: URL(fileURLWithPath: "\(dir)/board-\(name)\(vertical ? "-vertical" : "")-\(bgName).png"))
                }
            }
        }
    }

    /// Draws a real (AppKit-backed) view hierarchy offscreen, so buttons and fields render too.
    static func write<V: View>(_ view: V, to path: String, appearance: NSAppearance.Name = .aqua) {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
