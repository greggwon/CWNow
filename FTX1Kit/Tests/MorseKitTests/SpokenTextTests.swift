import Testing
@testable import MorseKit

@Suite struct SpokenTextTests {
    @Test func readsAContact() {
        #expect(SpokenText.speech(for: "CQ DE W1AW/4 K") == "C Q from Whiskey one Alfa Whiskey slash four over")
        #expect(SpokenText.speech(for: "TNX FER CALL = UR RST 5NN 57N") == "thanks for call, your report five nine nine five seven nine")
        #expect(SpokenText.speech(for: "IS THE SUN UP ? BK") == "is the sun up? back to you")
        #expect(SpokenText.speech(for: "NR 012 ES 73") == "number zero one two and 73")
    }

    @Test func keepsTheCodeIfAsked() {
        #expect(SpokenText.speech(for: "TNX QTH TULSA", expanding: false) == "T N X Q T H tulsa")
    }

    @Test func saysWhatIsUnclearAndLeavesOutNoise() {
        #expect(SpokenText.speech(for: "WE HAVE tu ank EACH") == "we have unclear each")
        #expect(SpokenText.speech(for: "DE W7NEZ(?) K") == "from maybe Whiskey seven November Echo Zulu over")
        #expect(SpokenText.speech(for: "E E T") == nil)
        #expect(SpokenText.speech(for: "ne teevee enate") == nil)
        #expect(SpokenText.speech(for: "E I THINK") == "I think")
    }
}
