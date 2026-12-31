import Testing
@testable import MorseKit

@Suite struct SpotHearingTests {
    @Test func recognisesTheReportedStation() {
        #expect(SpotHearing(of: "KC8BQP", in: ["CQ CQ POTA DE KC8BQP K"]) == .station)
        #expect(SpotHearing(of: "N6MRS", in: ["", "tnt7sze\"5dore N6MRS(?)"]) == .station)
        #expect(SpotHearing(of: "KC8BQP", in: ["de kc8 bqp"]) == .station) // Broken in two.
        #expect(SpotHearing(of: "W1AW/4", in: ["CQ DE W1AW"]) == .station)
        #expect(SpotHearing(of: "VE3/W5ABC", in: ["W5ABC K"]) == .station)
        #expect(SpotHearing(of: "N7ABC/P", in: ["TU DE N7ABC/P"]) == .station)
    }

    @Test func findsBaseCallsigns() {
        #expect(CWDecoder.baseCallsign("w5abc/p ") == "W5ABC")
        #expect(CWDecoder.baseCallsign("VE7VAK/W7") == "VE7VAK")
        #expect(CWDecoder.baseCallsign("VE3/K5A") == "K5A")
        #expect(CWDecoder.baseCallsign("KC8BQP") == "KC8BQP")
        #expect(CWDecoder.baseCallsign("") == "")
    }

    @Test func tellsOthersFromNoise() {
        #expect(SpotHearing(of: "KC8BQP", in: ["K4ARQ TU 5NN OH"]) == .morse)
        #expect(SpotHearing(of: "KC8BQP", in: ["UR 5NN QC BK"]) == .morse)
        #expect(SpotHearing(of: "KC8BQP", in: ["E", "I ", "ct"]) == .nothing)
        #expect(SpotHearing(of: "KC8BQP", in: []) == .nothing)
        #expect(SpotHearing(of: "", in: ["E"]) == .nothing)
    }
}
