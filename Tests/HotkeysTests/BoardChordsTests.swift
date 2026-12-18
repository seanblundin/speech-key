import Testing
@testable import Hotkeys

/// The button board's keys go through the same machine as the fn key. These drive both together,
/// the way `AppDelegate` does: `down` gives the modifiers for fnDown, `up` may add some before fnUp.
struct BoardChordsTests {
    /// One press and release of a board key, through the chords and the machine.
    private func press(_ key: BoardChords.Key, from: Double, to: Double,
                       _ b: inout BoardChords, _ m: inout FnChordMachine) -> [FnChordMachine.Output] {
        var out = m.fnDown(modifiers: b.down(key, at: from), at: from)
        if let extra = b.up(at: to) { out += m.modifiersChanged(extra) }
        return out + m.fnUp(at: to)
    }

    @Test func holdingTheMicKeyDictates() {
        var b = BoardChords(), m = FnChordMachine()
        #expect(press(.talk, from: 0, to: 1.2, &b, &m) == [.startRecording(.dictation), .finishRecording])
        #expect(!m.isRecording)
    }

    @Test func twoTapsOnTheMicKeyLatchAndOneMoreFinishes() {
        var b = BoardChords(), m = FnChordMachine()
        #expect(press(.talk, from: 0, to: 0.1, &b, &m) == [.startRecording(.dictation), .cancelRecording])
        #expect(press(.talk, from: 0.25, to: 0.35, &b, &m) == [.startRecording(.dictation), .keepRecordingHandsFree])
        #expect(m.isRecording)
        #expect(press(.talk, from: 6, to: 6.1, &b, &m) == [.finishRecording])
        #expect(!m.isRecording)
    }

    @Test func holdingTheAgentKeyTalksToTheAgent() {
        var b = BoardChords(), m = FnChordMachine()
        #expect(press(.agent, from: 0, to: 2, &b, &m) == [.startRecording(.command), .finishRecording])
    }

    @Test func aSingleTapOnTheAgentKeyIsIgnoredLikeAShiftFnTap() {
        var b = BoardChords(), m = FnChordMachine()
        #expect(press(.agent, from: 0, to: 0.1, &b, &m) == [.startRecording(.command), .cancelRecording])
        #expect(!m.isRecording)
    }

    @Test func twoTapsOnTheAgentKeyAreTheHandsFreeAgentChord() {
        var b = BoardChords(), m = FnChordMachine()
        _ = press(.agent, from: 0, to: 0.1, &b, &m)
        #expect(press(.agent, from: 0.3, to: 0.4, &b, &m) == [.startRecording(.command), .keepRecordingHandsFree])
        #expect(m.isRecording)
        // The same key, pressed again, finishes, as a tap of fn does.
        #expect(press(.agent, from: 5, to: 5.1, &b, &m) == [.finishRecording])
        #expect(!m.isRecording)
    }

    @Test func aSlowSecondTapOnTheAgentKeyIsNotADoubleTap() {
        var b = BoardChords(), m = FnChordMachine()
        _ = press(.agent, from: 0, to: 0.1, &b, &m)
        #expect(press(.agent, from: 1, to: 1.1, &b, &m) == [.startRecording(.command), .cancelRecording])
        #expect(!m.isRecording)
    }

    @Test func aHoldOnTheAgentKeyNeverCountsTowardADoubleTap() {
        var b = BoardChords(), m = FnChordMachine()
        _ = press(.agent, from: 0, to: 1, &b, &m)
        #expect(press(.agent, from: 1.2, to: 1.3, &b, &m) == [.startRecording(.command), .cancelRecording])
    }

    @Test func theMicKeyFinishesALatchedAgentRecording() {
        var b = BoardChords(), m = FnChordMachine()
        _ = press(.agent, from: 0, to: 0.1, &b, &m)
        _ = press(.agent, from: 0.3, to: 0.4, &b, &m)
        #expect(m.isRecording)
        #expect(press(.talk, from: 3, to: 3.1, &b, &m) == [.finishRecording])
    }
}
