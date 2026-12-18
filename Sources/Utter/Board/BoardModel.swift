import AppKit
import Hotkeys

/// What the button board shows and does. The keys' lit, latched and clock states come from the
/// pill's model, which already knows whether Speech Key is listening, hands-free, writing or done,
/// so the board and the pill can never tell different stories.
@MainActor
final class BoardModel: ObservableObject {
    enum Key: Hashable { case talk, agent, meeting, snapshot, stop }

    /// What the board can ask the rest of the app to do. Mic and agent presses go through
    /// `BoardChords` and `FnChordMachine`; the rest are the chords' own outputs.
    struct Actions {
        var keyDown: (BoardChords.Key) -> Void = { _ in }
        var keyUp: () -> Void = {}
        var toggleMeeting: () -> Void = {}
        var snapshot: () -> Void = {}
        var stop: () -> Void = {}
    }

    let pill: PillModel
    var actions = Actions()

    /// The key the mouse holds down right now, for its travel.
    @Published var pressed: Key?
    @Published var meetingStartedAt: Date?
    /// Down the side of a window instead of along its bottom.
    @Published var vertical = false
    /// Small key caps under each key, showing the chord it stands for.
    @Published var hints = true

    init(pill: PillModel) { self.pill = pill }
}
