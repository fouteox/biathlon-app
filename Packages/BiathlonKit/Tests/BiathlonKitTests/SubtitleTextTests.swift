import Testing

@testable import BiathlonKit

struct SubtitleTextTests {
    let space = SubtitleText.zeroWidthSpace

    @Test func aTextAsLongAsTheOneShownTakesASpace() {
        #expect(SubtitleText.next(previous: nil, raw: "il y a 10 s") == "il y a 10 s")
        #expect(SubtitleText.next(previous: "il y a 10 s", raw: "il y a 20 s") == "il y a 20 s" + space)
        #expect(SubtitleText.next(previous: "il y a 90 s", raw: "il y a 100 s") == "il y a 100 s")
    }

    @Test func alternatingTheSpaceIsNotEnough() {
        // Shown with the space, "il y a 20 s" is as long as "il y a 100 s" bare.
        let shown = "il y a 20 s" + space
        let next = SubtitleText.next(previous: shown, raw: "il y a 100 s")
        #expect(next == "il y a 100 s" + space)
        #expect(next.utf16.count != shown.utf16.count)
    }

    @Test func afterASpaceAShorterTextStaysBare() {
        #expect(SubtitleText.next(previous: "il y a 20 s" + space, raw: "il y a 30 s") == "il y a 30 s")
    }

    @Test func theSameTextStaysAsShown() {
        #expect(SubtitleText.next(previous: "En direct", raw: "En direct") == "En direct")
        #expect(SubtitleText.next(previous: "En direct" + space, raw: "En direct") == "En direct" + space)
    }

    @Test func countsUTF16Units() {
        // Two characters, and one of two units.
        #expect(SubtitleText.next(previous: "ab", raw: "😀") == "😀" + space)
    }

    @Test func fiftyUpdatesNeverShowTwoLengthsInARow() {
        var random = SplitMix(state: 272)
        var shown: String?
        var spaced = 0
        for _ in 0..<50 {
            let ago = Bool.random(using: &random) ? " · il y a \(10 * Int.random(in: 1...12, using: &random)) s" : ""
            let raw =
                "Tir \(Int.random(in: 1...4, using: &random)) : \(Int.random(in: 4...12, using: &random)) changent"
                + ago
            let next = SubtitleText.next(previous: shown, raw: raw)
            #expect(next.replacing(space, with: "") == raw)
            if let shown { #expect(next == shown || next.utf16.count != shown.utf16.count) }
            if next.hasSuffix(space) { spaced += 1 }
            shown = next
        }
        #expect(spaced > 5)
    }
}

/// SplitMix64: the same run each time.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
