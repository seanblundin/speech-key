import Foundation

/// The text of one dictation, built from its chunks as they close, with every cut mended.
///
/// A dictation is cut at pauses (the pause chunker) and each chunk is transcribed while the speaker is
/// still talking, so releasing the key leaves only the last few seconds to do. This keeps that, and
/// adds a second hearing across each cut (`SeamRepair` says why and what is done with it).
///
/// The second hearing is one stretch of audio the model takes in one go: it starts at the sentence
/// before the cut and runs on after it. Two cases:
/// - The next chunk ends inside that stretch (a short chunk, or the key was released): one hearing
///   does both jobs, the cut and the chunk, so nothing extra is waited for.
/// - The next chunk is longer: the second hearing is started while the speaker is still talking, as
///   soon as enough audio after the cut has come in, and the chunk gets its own hearing as before.
/// Either way, one hearing is left to do when the key is released, the same as without this.
public actor StitchedDictation {
    /// What the speech model made of some audio: the text, and its words with their times
    /// (seconds from the start of that audio) when the two could be lined up.
    public struct Hearing: Sendable {
        public let text: String
        public let words: [SeamRepair.Word]?
        public init(text: String, words: [SeamRepair.Word]?) {
            self.text = text
            self.words = words
        }
    }
    public typealias Hear = @Sendable (_ samples: [Float]) async -> Hearing

    public struct Result: Sendable {
        public let text: String
        public let cuts: Int
        public let mended: Int
        /// How many hearings ran in all, and how many of them only because a cut couldn't be mended.
        public let hearings: Int
        public let repeats: Int
    }

    /// The text so far: one entry per closed chunk.
    private struct State: Sendable {
        var words: [[SeamRepair.Word]?] = []
        var texts: [String] = []
        var mended: [Bool] = []
        var repeats = 0
        mutating func add(_ w: [SeamRepair.Word]?, _ text: String, mended m: Bool) {
            words.append(w); texts.append(text); mended.append(m)
        }
    }
    /// A second hearing: what was heard, the sample it started at, and whether it ran to the end of
    /// the chunk after the cut (and so stands in for that chunk).
    private typealias Across = (hearing: Hearing, from: Int, reached: Bool)

    private let hear: Hear
    private let rate: Double
    private var tape: [Float] = []          // the recording so far, from `tapeStart`
    private var tapeStart = 0
    private var ranges: [Range<Int>] = []   // the closed chunks
    /// Each chunk is settled in turn, as soon as its hearings are in: while the speaker talks, not
    /// when the key is released.
    private var chain = Task<State, Never> { State() }
    /// Where the second hearing for the cut before the chunk being recorded should start. nil when
    /// the chunk before it had no words (silence): there is nothing to mend, so no second hearing.
    private var plan: Task<Int?, Never>?
    private var planned: Int?               // the same, once known
    /// That second hearing, when it was started before the chunk closed.
    private var early: Task<Across, Never>?
    private var hearings = 0

    public init(sampleRate: Int = 16_000, hear: @escaping Hear) {
        self.rate = Double(sampleRate)
        self.hear = hear
    }

    private var fed: Int { tapeStart + tape.count }
    private var window: Int { Int(SeamRepair.window * rate) }
    private static let nothing = Hearing(text: "", words: nil)

    /// Audio as it comes from the microphone, in order.
    public func append(_ samples: [Float]) {
        tape.append(contentsOf: samples)
        startEarlyHearingIfDue()
    }

    /// A chunk closed (the chunker cut at a pause, or the recording ended and this is what was left).
    /// Chunks must be given in order and add up to the audio appended so far.
    public func close(_ chunk: [Float]) {
        let start = ranges.last?.upperBound ?? 0
        let range = start..<(start + chunk.count)
        let index = ranges.count
        ranges.append(range)

        var alone: Task<Hearing, Never>?
        var across: Task<Across?, Never>?
        if index == 0 {
            alone = listen(chunk)
        } else if let early {
            across = Task { await early.value }
            alone = listen(chunk)
        } else if let plan {
            let window = window
            across = Task { [weak self] in
                guard let wanted = await plan.value else { return nil }
                // The tape is trimmed as chunks close; start where it still has audio.
                let from = max(wanted, await self?.tapeStart ?? wanted)
                let to = min(from + window, range.upperBound)
                let audio = await self?.slice(from..<to) ?? []
                return (await self?.heard(audio) ?? Self.nothing, from, to == range.upperBound)
            }
        }
        early = nil
        planned = nil

        let before = chain
        let settled = Task { [weak self] () -> State in
            var state = await before.value
            await self?.settle(chunk, at: range, alone: alone, across: across, into: &state)
            return state
        }
        chain = settled

        // Where the next cut's second hearing will start, as soon as this chunk's words are in.
        let rate = rate
        let next = Task { () -> Int? in
            let words = await settled.value.words.last.flatMap { $0 } ?? []
            guard !words.isEmpty else { return nil }
            return Int(SeamRepair.runUpStart(left: words, leftStart: Double(range.lowerBound) / rate, cut: Double(range.upperBound) / rate) * rate)
        }
        plan = next
        Task { [weak self] in
            guard let from = await next.value else { return }
            await self?.settle(plan: from, forChunk: index + 1)
        }
        // Nothing earlier than the run-up to the cut before this chunk is needed again. One chunk
        // further back is kept too: when the key is released right after a cut, this chunk's second
        // hearing may not have taken its audio yet when the last chunk closes.
        let earlier = index > 0 ? ranges[index - 1].lowerBound : range.lowerBound
        let keepFrom = max(0, earlier - Int(SeamRepair.longestRunUp * rate))
        if keepFrom > tapeStart {
            tape.removeFirst(min(tape.count, keepFrom - tapeStart))
            tapeStart = keepFrom
        }
    }

    /// Adds one chunk to the text, mending the cut before it when the hearings allow.
    private func settle(_ chunk: [Float], at range: Range<Int>, alone: Task<Hearing, Never>?, across: Task<Across?, Never>?, into state: inout State) async {
        let cut = Double(range.lowerBound) / rate
        var own: Hearing?
        if let across = await across?.value ?? nil {
            let acrossWords = timed(across.hearing, from: across.from)
            if !across.reached { own = await (alone ?? listen(chunk)).value }
            let ownWords = own.flatMap { timed($0, from: range.lowerBound) }
            if let left = state.words.last.flatMap({ $0 }), let acrossWords, across.reached || ownWords != nil,
               let fixed = SeamRepair.mend(left: left, right: across.reached ? nil : ownWords, across: acrossWords, cut: cut) {
                state.words[state.words.count - 1] = fixed.left
                state.texts[state.texts.count - 1] = SeamRepair.text(fixed.left)
                state.add(fixed.right, SeamRepair.text(fixed.right), mended: true)
                return
            }
            if across.reached {
                // The cut can't be mended, but this hearing still covers the chunk: its words after
                // the cut stand, joined to what came before by the old rules.
                let after = (acrossWords ?? []).filter { ($0.start + $0.end) / 2 >= cut }
                if !after.isEmpty {
                    state.add(after, SeamRepair.text(after), mended: false)
                    return
                }
                // Nothing after the cut by the times. If the hearing has words at all, one right at
                // the cut may have been counted before it, so the chunk gets a hearing of its own.
                if !(acrossWords ?? []).isEmpty || acrossWords == nil {
                    own = await heard(chunk)
                    state.repeats += 1
                }
            }
        } else {
            own = await (alone ?? listen(chunk)).value
        }
        state.add(own.flatMap { timed($0, from: range.lowerBound) }, own?.text ?? "", mended: false)
    }

    /// The finished text. Call after the last `close`.
    public func finish() async -> Result {
        let state = await chain.value
        let text = ChunkJoiner.join(zip(state.texts, state.mended).map { ChunkJoiner.Piece(text: $0, mended: $1) })
        return Result(text: text, cuts: max(0, ranges.count - 1), mended: state.mended.filter { $0 }.count, hearings: hearings, repeats: state.repeats)
    }

    /// Waits for everything started so far, as real time would. For tests and replays that feed a
    /// whole recording at once.
    public func settle() async {
        _ = await chain.value
        if let plan, let from = await plan.value { planned = from }
        startEarlyHearingIfDue()
        _ = await early?.value
    }

    // MARK: -

    private func listen(_ samples: [Float]) -> Task<Hearing, Never> {
        Task { [weak self] in await self?.heard(samples) ?? Self.nothing }
    }

    private func heard(_ samples: [Float]) async -> Hearing {
        hearings += 1
        return await hear(samples)
    }

    private func slice(_ range: Range<Int>) -> [Float] {
        let lo = max(range.lowerBound, tapeStart) - tapeStart, hi = min(range.upperBound, fed) - tapeStart
        return lo < hi ? Array(tape[lo..<hi]) : []
    }

    /// `hearing`'s words with times counted from the start of the recording.
    private func timed(_ hearing: Hearing, from sample: Int) -> [SeamRepair.Word]? {
        let offset = Double(sample) / rate
        return hearing.words?.map { SeamRepair.Word($0.text, start: $0.start + offset, end: $0.end + offset) }
    }

    private func settle(plan from: Int, forChunk index: Int) {
        guard ranges.count == index else { return }   // that chunk has closed already
        planned = from
        startEarlyHearingIfDue()
    }

    /// Once a full stretch of audio past the cut is in and the chunk is still open, the second
    /// hearing can't reach the chunk's end anyway, so it starts now, while the speaker talks.
    private func startEarlyHearingIfDue() {
        guard early == nil, !ranges.isEmpty, let wanted = planned else { return }
        let from = max(wanted, tapeStart)
        guard fed >= from + window else { return }
        let audio = slice(from..<(from + window))
        early = Task { [weak self] in (await self?.heard(audio) ?? Self.nothing, from, false) }
    }
}
