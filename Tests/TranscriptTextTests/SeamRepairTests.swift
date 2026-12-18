import Foundation
import Testing
@testable import TranscriptText

struct SeamRepairTests {
    typealias Word = SeamRepair.Word

    /// Words half a second apart, the first at `from`.
    func words(_ text: String, from: Double) -> [Word] {
        text.split(separator: " ").enumerated().map { Word(String($1), start: from + Double($0) * 0.5, end: from + Double($0) * 0.5 + 0.4) }
    }

    func mended(left: String, right: String?, across: String, acrossFrom: Double, cut: Double = 10) -> String? {
        let l = words(left, from: cut - Double(left.split(separator: " ").count) * 0.5)
        let r = right.map { words($0, from: cut + 0.5) }
        guard let fixed = SeamRepair.mend(left: l, right: r, across: words(across, from: acrossFrom), cut: cut) else { return nil }
        return SeamRepair.text(fixed.left) + " | " + SeamRepair.text(fixed.right)
    }

    @Test func testAPauseInsideASentenceLosesItsQuestionMark() {
        // Heard alone, the first chunk ended "to paint?" and the next began "The fence".
        let out = mended(left: "And if we did, how long would it take to paint?",
                         right: "The fence or better yet the whole yard.",
                         across: "And if we did, how long would it take to paint the fence? Or better yet the",
                         acrossFrom: 4.5)
        #expect(out == "And if we did, how long would it take to paint | the fence? Or better yet the whole yard.")
    }

    @Test func testASmallWordBeforeThePauseIsHeardAgain() {
        // "to" with nothing after it came out as "two."; with the next words in its ears the model writes "to".
        let out = mended(left: "The fence? Or better two.",
                         right: "Stain it before the weekend comes.",
                         across: "The fence or better to stain it before the weekend",
                         acrossFrom: 7.5)
        #expect(out == "The fence? Or better to | stain it before the weekend comes.")
    }

    @Test func testARealSentenceEndStays() {
        let out = mended(left: "I think the draft is done.",
                         right: "Next, the budget needs another look today.",
                         across: "I think the draft is done. Next, the budget needs another",
                         acrossFrom: 7)
        #expect(out == "I think the draft is done. | Next, the budget needs another look today.")
    }

    @Test func testTheSecondHearingStandsInWhenItReachesTheEnd() {
        let out = mended(left: "So we could ship it on.",
                         right: nil,
                         across: "So we could ship it on Friday if nothing breaks.",
                         acrossFrom: 7)
        #expect(out == "So we could ship it on | Friday if nothing breaks.")
    }

    @Test func testHearingsThatDisagreeLeaveTheCutAlone() {
        #expect(mended(left: "Please send the invoice to accounting.", right: "Then call the vendor about it.",
                       across: "Peas and thin voice two counting then all the", acrossFrom: 7) == nil)
        // Nothing heard after the cut: no second opinion on how the sentence went on.
        #expect(mended(left: "Please send the invoice.", right: "Then call the vendor.", across: "Please send the invoice.", acrossFrom: 8.5) == nil)
    }

    @Test func testAWordOnTheWrongSideOfThePauseIsPutBack() {
        // The times put "fence?" just before the cut; the first hearing had it after.
        var across = words("how long would it take to paint the fence? Or better yet", from: 6.5)
        across[8].start = 9.5; across[8].end = 9.9
        let left = words("how long would it take to paint?", from: 6.5)
        let right = words("The fence or better yet the whole yard.", from: 10.5)
        let fixed = SeamRepair.mend(left: left, right: right, across: across, cut: 10)
        #expect(fixed.map { SeamRepair.text($0.left) } == "how long would it take to paint")
        #expect(fixed.map { SeamRepair.text($0.right) } == "the fence? Or better yet the whole yard.")
    }

    @Test func testWhereTheSecondHearingStarts() {
        // The earliest sentence start that is no more than the longest run-up before the cut.
        let left = [Word("One.", start: 0.4, end: 0.8), Word("Two", start: 3, end: 3.3), Word("three.", start: 3.4, end: 3.8),
                    Word("Four", start: 9, end: 9.3), Word("five", start: 9.4, end: 9.8)]
        #expect(abs(SeamRepair.runUpStart(left: left, leftStart: 0, cut: 12) - 2.8) < 0.001)
        #expect(abs(SeamRepair.runUpStart(left: left, leftStart: 0, cut: 20) - 9.5) < 0.001)   // no sentence starts in reach: as far back as allowed
        #expect(SeamRepair.runUpStart(left: left, leftStart: 0, cut: 5) == 0.2)
    }

    @Test func testMendedPiecesJustFollowOn() {
        #expect(ChunkJoiner.join([.init(text: "how long would it take to paint"), .init(text: "the fence? Or better", mended: true)])
                == "how long would it take to paint the fence? Or better")
    }
}
