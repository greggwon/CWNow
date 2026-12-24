import Testing
@testable import MorseKit

@Suite struct StationBoardTests {
    func station(_ id: Int, _ text: String, sender: String? = nil) -> PileupDecoder.Station {
        PileupDecoder.Station(id: id, toneFrequency: 650, text: text, isHeard: true, sender: sender)
    }

    @Test func keepsTextOfSilentStations() {
        var board = StationBoard(count: 3)
        board.update([station(1, "GM ALL DE W4DH K ", sender: "W4DH")])
        board.update([])
        #expect(board.slots[0].text == "GM ALL DE W4DH K ")
        #expect(!board.slots[0].isFollowed && board.slots[0].heard?.isHeard == false)
        // Back later, as somebody new to the decoder.
        board.update([station(7, "R R DE W4DH ", sender: "W4DH")])
        #expect(board.slots.map(\.text) == ["GM ALL DE W4DH K \nR R DE W4DH ", "", ""])
        #expect(board.slots.map(\.line) == ["GM ALL DE W4DH K ‖ R R DE W4DH", "", ""])
    }

    /// Parks activators often sign with POTA instead of DE.
    @Test func readsCallsignAfterPOTA() {
        #expect(station(1, "W5GGW TU 5NN FL R 73 POTA WO4O \nNI3H TU CHIP 5NN FL ").callsign == "WO4O")
        #expect(station(1, "CQ POTA DE WO4O CQ POTA US 8373 ").callsign == "WO4O")
        #expect(station(1, "NI3H TU CHIP 5NN FL ").callsign == nil)
        #expect(CWDecoder.addressee(of: "TU WO4O UR 57N DE W5GGW", own: ["W5GGW"]) == "WO4O")
        #expect(CWDecoder.addressee(of: "DE W5GGW K", own: ["W5GGW"]) == nil)
    }

    @Test func movesTextOnceSigned() {
        var board = StationBoard(count: 3)
        board.update([station(1, "UR 599 DE W4D")])
        board.update([station(1_000_001, "UR 599 DE W4DH ", sender: "W4DH")])
        #expect(board.slots.map(\.text) == ["UR 599 DE W4DH ", "", ""])
    }

    @Test func reusesRowsOnlyWhenFull() {
        var board = StationBoard(count: 2)
        board.update([station(1, "DE W4DH ", sender: "W4DH")])
        board.update([station(2, "TNX FER QSO ")])
        board.update([station(3, "HELLO ")])
        // Of those gone, one without a callsign goes first.
        #expect(board.slots.map(\.text) == ["DE W4DH ", "HELLO "])
        // Nobody still followed has to give way.
        board.update([station(3, "HELLO "), station(4, "GM "), station(5, "GA ")])
        #expect(board.slots.map(\.text) == ["GM ", "HELLO "])
    }

    @Test func clears() {
        var board = StationBoard(count: 2)
        board.update([station(1, "GM ALL ")])
        board.clear(0)
        #expect(board.slots[0].text == "" && board.slots[0].heard == nil)
        board.update([station(1, "GM ALL HW? ")])
        #expect(board.slots[0].text == "HW? ")
        // A new decoder starts counting afresh, so the same number is somebody else.
        board.stopFollowing()
        board.update([station(1, "QRL? ")])
        #expect(board.slots.map(\.text) == ["HW? ", "QRL? "])
        board.clear(0)
        #expect(board.slots[0].heard == nil)
    }

    /// The callsign goes too, and is back once the station signs again, but not because it is mentioned.
    @Test func clearsCallsign() {
        var board = StationBoard(count: 2), text = "CQ CQ DE W1AW/4 K "
        board.update([station(1_000_001, text, sender: "W1AW/4")])
        #expect(board.slots[0].heard?.callsign == "W1AW/4")
        board.clear(0)
        board.update([station(1_000_001, text, sender: "W1AW/4")])
        #expect(board.slots.allSatisfy { $0.heard == nil })
        text += "R PG0D 5NN GA "
        board.update([station(1_000_001, text, sender: "W1AW/4")])
        #expect(board.slots[0].line == "R PG0D 5NN GA" && board.slots[0].heard?.callsign == nil)
        text += "TU DE W1AW/4 "
        board.update([station(1_000_001, text, sender: "W1AW/4")])
        #expect(board.slots[0].line == "R PG0D 5NN GA TU DE W1AW/4" && board.slots[0].heard?.callsign == "W1AW/4")
        #expect(board.slots[1].heard == nil)
    }

    @Test func staysClearedOnceSigned() {
        var board = StationBoard(count: 2)
        board.update([station(1, "UR 599 599 ")])
        board.clear(0)
        board.update([station(1_000_001, "UR 599 599 DE W4DH ", sender: "W4DH")])
        #expect(board.slots.map(\.line) == ["DE W4DH", ""])
    }

    /// However it comes about, a callsign has only one row.
    @Test func hasOneRowForEachCall() {
        var board = StationBoard(count: 3)
        board.update([station(1, "CQ DE W1AW/4 K ", sender: "W1AW/4")])
        // Tuned away and back: somebody unknown, until they sign.
        board.update([station(5, "R PG0D 5NN ")])
        #expect(board.slots.map { $0.heard?.callsign } == ["W1AW/4", nil, nil])
        board.update([station(1_000_005, "R PG0D 5NN TU DE W1AW/4 ", sender: "W1AW/4")])
        #expect(board.slots.map(\.line) == ["CQ DE W1AW/4 K ‖ R PG0D 5NN TU DE W1AW/4", "", ""])
        // Taken for two at once.
        var both = [station(1_000_005, "R PG0D 5NN TU DE W1AW/4 ", sender: "W1AW/4"), station(1_000_008, "QRZ? DE W1AW/4 ", sender: "W1AW/4")]
        both[0].isHeard = false
        for _ in 0..<3 { board.update(both) }
        #expect(board.slots.map(\.line) == ["CQ DE W1AW/4 K ‖ R PG0D 5NN TU DE W1AW/4 ‖ QRZ? DE W1AW/4", "", ""])
        // And back on the first tone.
        both[1].isHeard = false
        both[0] = station(1_000_005, "R PG0D 5NN TU DE W1AW/4 73 ", sender: "W1AW/4")
        for _ in 0..<3 { board.update(both) }
        #expect(board.slots.map(\.line) == ["CQ DE W1AW/4 K ‖ R PG0D 5NN TU DE W1AW/4 ‖ QRZ? DE W1AW/4 ‖ 73", "", ""])
    }

    @Test func namesOnlyWhoSends() {
        func call(_ text: String) -> String? { station(1, text).callsign }
        #expect(call("R PG0D 5NN GA 73 TU ") == nil)
        #expect(call("CALL PG0D? ") == nil)
        #expect(call("N4MIO N4MIO\nUR 5NN ") == "N4MIO")
        #expect(call("CQ TEST N4MIO N4MIO ") == "N4MIO")
        #expect(call("GM N8AI DE K8JPM ") == "K8JPM")
    }
}
