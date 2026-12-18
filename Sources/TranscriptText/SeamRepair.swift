import Foundation

/// Mends the place where a recording was cut in two.
///
/// A long dictation is cut at pauses so each chunk can be transcribed while the speaker is still
/// talking. Heard alone, a chunk always ends like a finished sentence and the next one always
/// starts like a new one, and a small word right before the pause has nothing after it to lean on.
/// So a pause in the middle of a sentence came out as
/// "…how long would it take to paint? The fence or better two stain it." (found 2026-12-18).
///
/// The cure is a second hearing: the speech model is given one stretch of audio that runs across
/// the cut (the sentence before it and a few seconds after), and the few words nearest the cut are
/// taken from that hearing: "…to paint the fence? Or better to stain it." Everything is still the
/// speech model's own words. Nothing is reworded here: the two hearings are lined up on words they
/// both have, and only what lies between those words and the cut is swapped.
public enum SeamRepair {
    /// A word as the model wrote it (marks and capitals included), with when it was said, in
    /// seconds from the start of the recording.
    public struct Word: Sendable, Equatable {
        public var text: String
        public var start: TimeInterval
        public var end: TimeInterval
        public init(_ text: String, start: TimeInterval = 0, end: TimeInterval = 0) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    /// How far from the cut the two hearings may differ and still be swapped. Past this, they
    /// heard different things and the cut is left as it was.
    static let reach = 6

    /// Letters and digits only, lowercased: "QA," and "qa" are the same word.
    static func key(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// `left` and `right` are the words on each side of the cut as first heard (`right` is nil
    /// when the second hearing ran to the end of that chunk, so it stands in for it).
    /// `across` is the second hearing, and `cut` is when the cut fell.
    /// Returns the two sides mended, or nil when the hearings can't be lined up.
    public static func mend(left: [Word], right: [Word]?, across: [Word], cut: TimeInterval) -> (left: [Word], right: [Word])? {
        let firstAfter = cutIndex(in: across, at: cut, lastBefore: left.last, firstAfter: right?.first)
        let before = Array(across[..<firstAfter]), after = Array(across[firstAfter...])
        guard !before.isEmpty, !after.isEmpty else { return nil }

        // Left of the cut: the last two words in a row that both hearings have. Up to the first of
        // them the first hearing stands; from the second to the cut, the second hearing. The mark
        // between the two comes from the second hearing, so it always fits the word after it.
        var mendedLeft: [Word]?
        search: for i in stride(from: left.count - 1, through: max(1, left.count - 1 - reach), by: -1) {
            for j in stride(from: before.count - 1, through: max(1, before.count - 1 - reach), by: -1)
            where same(left[i - 1], before[j - 1]) && same(left[i], before[j]) {
                var last = left[i - 1]
                last.text = String(last.text.dropLast(marks(last.text).count)) + marks(before[j - 1].text)
                mendedLeft = Array(left[..<(i - 1)]) + [last] + before[j...]
                break search
            }
        }
        guard let mendedLeft else { return nil }

        // Right of the cut, the mirror image, except that the second hearing stands for as long as
        // it can: it heard these words with what came before them, and the first hearing took them
        // for the start of something new. So the hand-over is at the last two words in a row that
        // both have, and the capital or small letter on the second of them comes from the second
        // hearing, so it always fits the mark before it.
        guard let right else { return (mendedLeft, after) }
        // The second hearing stops in the middle of speech, so its very last word can't be trusted.
        let usable = after.count - 1
        for j in stride(from: min(usable - 2, reach), through: 0, by: -1) {
            let near = (0..<max(0, right.count - 1)).filter { abs($0 - j) <= 2 }.sorted { abs($0 - j) < abs($1 - j) }
            for i in near where same(right[i], after[j]) && same(right[i + 1], after[j + 1]) {
                var first = right[i + 1]
                first.text = cased(first.text, like: after[j + 1].text)
                return (mendedLeft, Array(after[...j]) + [first] + right[(i + 2)...])
            }
        }
        return nil
    }

    /// Which word of the second hearing is the first one after the cut. The times say roughly; a
    /// word at the very edge of a pause can land on the wrong side, so the words the first hearing
    /// put on each side of the cut settle it when they are there.
    static func cutIndex(in across: [Word], at cut: TimeInterval, lastBefore: Word?, firstAfter: Word?) -> Int {
        let byTime = across.firstIndex { ($0.start + $0.end) / 2 >= cut } ?? across.count
        var best = byTime, bestScore = 0
        for shift in [0, -1, 1, -2, 2] {
            let f = byTime + shift
            guard f >= 0, f <= across.count else { continue }
            var score = 0
            if let lastBefore, f > 0, same(across[f - 1], lastBefore) { score += 1 }
            if let firstAfter, f < across.count, same(across[f], firstAfter) { score += 1 }
            if score > bestScore { best = f; bestScore = score }
        }
        return best
    }

    /// The marks a word ends with ("do?" → "?").
    static func marks(_ word: String) -> String {
        String(word.reversed().prefix { ".?!,;:".contains($0) }.reversed())
    }

    /// `word` with its first letter capital or small, whichever `model`'s is.
    static func cased(_ word: String, like model: String) -> String {
        guard let i = word.firstIndex(where: \.isLetter), let m = model.first(where: \.isLetter),
              word[i].isUppercase != m.isUppercase else { return word }
        var out = word
        out.replaceSubrange(i...i, with: m.isUppercase ? word[i].uppercased() : word[i].lowercased())
        return out
    }

    private static func same(_ a: Word, _ b: Word) -> Bool {
        let k = key(a.text)
        return !k.isEmpty && k == key(b.text)
    }

    /// When each sentence in `words` starts: the first word, and every word after one that ends a sentence.
    public static func sentenceStarts(in words: [Word]) -> [TimeInterval] {
        var out: [TimeInterval] = []
        for (i, w) in words.enumerated() where i == 0 || ".?!".contains(words[i - 1].text.last ?? " ") {
            out.append(w.start)
        }
        return out
    }

    /// The longest stretch of audio the speech model takes in one go, with a little room to spare.
    public static let window: TimeInterval = 14.8
    /// How far before the cut the second hearing may start.
    public static let longestRunUp: TimeInterval = 10.5

    /// Where the second hearing should start: at the earliest sentence start that still leaves room
    /// after the cut, so the model hears the whole sentence the cut may have interrupted.
    public static func runUpStart(left: [Word], leftStart: TimeInterval, cut: TimeInterval) -> TimeInterval {
        let earliest = max(leftStart, cut - longestRunUp)
        let start = sentenceStarts(in: left).first { $0 - 0.2 >= earliest } ?? earliest
        return max(earliest, start - 0.2)
    }

    public static func text(_ words: [Word]) -> String { words.map(\.text).joined(separator: " ") }
}
