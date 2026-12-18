import Foundation
import Testing
@testable import TranscriptText

/// A stand-in for the speech model with its two habits that make cuts show: whatever audio it is
/// given, it starts with a capital and ends with a full stop, and "to" with nothing after it comes
/// out as "two". Real sentence ends are in the script.
struct StitchedDictationTests {
    static let rate = 16_000

    /// The script: every word with the second it is said at.
    struct Said { let word: String; let at: Double }

    static func script(_ text: String, gap: Double = 0.5, from: Double = 0.5, pauseBefore: [String: Double] = [:]) -> [Said] {
        var t = from
        return text.split(separator: " ").map { w in
            t += pauseBefore[String(w)] ?? 0
            defer { t += gap }
            return Said(word: String(w), at: t)
        }
    }

    /// Audio whose every sample is its own index, so the stand-in knows which stretch it was handed.
    static func tape(seconds: Double) -> [Float] { (0..<Int(seconds * Double(rate))).map(Float.init) }

    static func model(_ said: [Said], calls: Counter, timings: Bool = true) -> StitchedDictation.Hear {
        { samples in
            await calls.add()
            guard let first = samples.first else { return .init(text: "", words: []) }
            let from = Double(first) / Double(rate), to = from + Double(samples.count) / Double(rate)
            var words = said.filter { $0.at >= from && $0.at + 0.3 <= to }.map { SeamRepair.Word($0.word, start: $0.at - from, end: $0.at - from + 0.3) }
            guard !words.isEmpty else { return .init(text: "", words: []) }
            words[0].text = words[0].text.prefix(1).uppercased() + words[0].text.dropFirst()
            let lastSaid = said.last { $0.at + 0.3 <= to }
            if lastSaid?.at != said.last?.at, !".?!".contains(words[words.count - 1].text.last!) {
                var end = words[words.count - 1].text
                if end.last == "," { end.removeLast() }
                words[words.count - 1].text = (end == "to" ? "two" : end) + "."
            }
            return .init(text: SeamRepair.text(words), words: timings ? words : nil)
        }
    }

    actor Counter {
        var count = 0
        func add() { count += 1 }
    }

    /// Feeds `seconds` of tape in tenth-of-a-second steps, closing a chunk at each cut, the way the app does.
    func run(_ said: [Said], seconds: Double, cuts: [Double], timings: Bool = true) async -> (StitchedDictation.Result, Int) {
        let calls = Counter()
        let stitched = StitchedDictation(sampleRate: Self.rate, hear: Self.model(said, calls: calls, timings: timings))
        let tape = Self.tape(seconds: seconds)
        var closedTo = 0, i = 0
        var pending = cuts.map { Int($0 * Double(Self.rate)) }
        while i < tape.count {
            let step = Array(tape[i..<min(i + 1600, tape.count)])
            await stitched.append(step)
            i += step.count
            if let next = pending.first, i >= next {
                await stitched.close(Array(tape[closedTo..<next]))
                closedTo = next
                pending.removeFirst()
            }
            await stitched.settle()
        }
        await stitched.close(Array(tape[closedTo...]))
        let result = await stitched.finish()
        return (result, await calls.count)
    }

    static let sentence = "And if we did, how long would it take to paint the fence? Or better yet, to stain the whole yard before the weekend."

    @Test func testACutInsideASentenceIsMended() async {
        // A pause after "paint" and a cut there; the key is released soon after.
        let said = Self.script(Self.sentence, pauseBefore: ["the": 0])
        let cut = said.first { $0.word == "paint" }!.at + 0.4
        let (result, calls) = await run(said, seconds: said.last!.at + 1, cuts: [cut])
        #expect(result.text == Self.sentence)
        #expect(result.cuts == 1 && result.mended == 1)
        #expect(calls == 2)   // the first chunk, and one hearing across the cut that also covers the rest
    }

    @Test func testWithoutMendingTheCutShows() async {
        let said = Self.script(Self.sentence)
        let cut = said.first { $0.word == "paint" }!.at + 0.4
        let (result, _) = await run(said, seconds: said.last!.at + 1, cuts: [cut], timings: false)
        #expect(result.text == "And if we did, how long would it take to paint. The fence? Or better yet, to stain the whole yard before the weekend.")
        #expect(result.mended == 0)
    }

    @Test func testALongChunkAfterTheCutGetsItsSecondHearingEarly() async {
        // Forty more words after the cut: the hearing across it can't reach the end, so it runs
        // while the talking goes on, and the chunk gets a hearing of its own.
        let long = Self.sentence + " " + (1...40).map { "word\($0)" }.joined(separator: " ") + " done."
        let said = Self.script(long)
        let cut = said.first { $0.word == "paint" }!.at + 0.4
        let (result, calls) = await run(said, seconds: said.last!.at + 1, cuts: [cut])
        #expect(result.text == long)
        #expect(result.mended == 1)
        #expect(calls == 3)
    }

    @Test func testSeveralCutsAndASmallWordBeforeOne() async {
        let said = Self.script(Self.sentence)
        let first = said.first { $0.word == "paint" }!.at + 0.4
        let second = said.last { $0.word == "to" }!.at + 0.4      // "…Or better yet, to | stain…"
        let (result, _) = await run(said, seconds: said.last!.at + 1, cuts: [first, second])
        #expect(result.text == Self.sentence)
        #expect(result.cuts == 2 && result.mended == 2)
    }

    @Test func testOneChunkIsLeftAlone() async {
        let said = Self.script("Just one short thing.")
        let (result, calls) = await run(said, seconds: 3, cuts: [])
        #expect(result.text == "Just one short thing.")
        #expect(result.cuts == 0 && calls == 1)
    }
}
