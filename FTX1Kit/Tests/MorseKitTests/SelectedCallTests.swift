import Testing
@testable import MorseKit

@Suite struct SelectedCallTests {
    private func call(_ part: String, in text: String) -> String? {
        text.firstRange(of: part).flatMap { CWDecoder.callsign(selected: $0, in: text) }
    }

    @Test func findsSelectedCallsigns() {
        let text = "CQ W1AW/4 SC\nK8TLB DE W7NEZ(?) K, w7dsz? RAIN 5NN"
        #expect(call("W1AW/4", in: text) == "W1AW/4")
        #expect(call("W1AW", in: text) == "W1AW/4") // As by a double click.
        #expect(call("4 ", in: text) == "W1AW/4")
        #expect(call("K8TLB", in: text) == "K8TLB")
        #expect(call("W7NEZ", in: text) == "W7NEZ")
        #expect(call("w7dsz", in: text) == "W7DSZ")
        #expect(call("RAIN", in: text) == nil)
        #expect(call("5NN", in: text) == nil)
        #expect(call("DE W7NEZ", in: text) == nil)
        #expect(call(" ", in: text) == nil)
        #expect(CWDecoder.callsign(selected: text.startIndex..<text.endIndex, in: "W1AW") == nil)
        #expect(CWDecoder.callsign(selected: text.startIndex..<text.startIndex, in: text) == nil)
    }
}
