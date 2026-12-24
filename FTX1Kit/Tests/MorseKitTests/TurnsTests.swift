import Testing
@testable import MorseKit

@Suite struct TurnsTests {
    /// `|` marks a pause. Each part as "sender: text", with * for the latest.
    func split(_ text: String) -> [String] {
        var plain = "", pauses: [Int] = []
        for character in text { if character == "|" { pauses.append(plain.count) } else { plain.append(character) } }
        return Turns.split(plain, pauses: pauses).map {
            ($0.sender ?? "-") + ($0.isLatest ? "*: " : ": ") + $0.text.replacing("\n", with: "‖ ").split(separator: " ").joined(separator: " ")
        }
    }

    @Test(arguments: [
        // Before anybody signs.
        ("GM UR 599 ", ["-*: GM UR 599"]),
        // A signature covers what came before it, across pauses.
        ("TNX FER CALL |UR 599 = W5GGW DE N4SNI K ", ["N4SNI*: TNX FER CALL UR 599 = W5GGW DE N4SNI K"]),
        // Taking turns, with and without a pause.
        ("CQ CQ DE W4DH K |W4DH DE N4MIO GM |UR 599 K |R R TU N4MIO DE W4DH K ",
         ["W4DH*: CQ CQ DE W4DH K ‖ R R TU N4MIO DE W4DH K", "N4MIO: W4DH DE N4MIO GM UR 599 K"]),
        ("NAME BEN W4DH DE N4MIO K N4MIO DE W4DH FB BEN ",
         ["N4MIO: NAME BEN W4DH DE N4MIO K", "W4DH*: N4MIO DE W4DH FB BEN"]),
        // Without a signature it is probably the same station again, but not if it is only a callsign.
        ("CQ DE W4DH K |GM UR 57N BK ", ["W4DH*: CQ DE W4DH K GM UR 57N BK"]),
        ("CQ DE W4DH K |N4MIO N4MIO ", ["W4DH: CQ DE W4DH K", "-*: N4MIO N4MIO"]),
        // As sent on 7.029 MHz: the answers come too soon for a pause, and closing signatures name who is next.
        ("SOUND LIKE W1AW + K8JPM DE N8AI K HI DE K8JPM YUP PERFECT = 73 ES DEBBIE + N8AI DE K8JPM GM EE RR GLAD UR BACK ",
         ["N8AI*: SOUND LIKE W1AW + K8JPM DE N8AI K ‖ RR GLAD UR BACK",
          "K8JPM: HI DE K8JPM YUP PERFECT = 73 ES DEBBIE + N8AI DE K8JPM GM EE"]),
        // Whoever was called has not been heard on this tone, so is probably on another.
        ("BTU CHRIS N8AI DE K8JPM K |R R FB ", ["K8JPM*: BTU CHRIS N8AI DE K8JPM K R R FB"]),
        // The state after a signature in a CQ belongs to it, and /4 to the callsign.
        ("CQ CQ WAS 25 0 DE W1AW VA K |CQ CQ WAS 250 DE W1AW/4 VA K ", ["W1AW/4*: CQ CQ WAS 25 0 DE W1AW VA K CQ CQ WAS 250 DE W1AW/4 VA K"]),
        // A callsign still being sent, and DE without one.
        ("CQ DE W4D", ["-*: CQ DE W4D"]),
        ("VY 73 DE BEN ", ["-*: VY 73 DE BEN"]),
        // On one tone, similar callsigns are the same station misread. The one read most often counts.
        ("CQ DE N4SNI K |5NN DE N4SNT(?) K ", ["N4SNI*: CQ DE N4SNI K 5NN DE N4SNT(?) K"]),
        ("CQ DE N4SNI K |5NN DE N4SNT K ", ["N4SNI*: CQ DE N4SNI K 5NN DE N4SNT K"]),
        ("CQ DE M1AW K |CQ DE W1AW K |CQ DE W1AW/4 K |CQ DE W1AW K ", ["W1AW/4*: CQ DE M1AW K CQ DE W1AW K CQ DE W1AW/4 K CQ DE W1AW K"]),
    ] as [(String, [String])])
    func givesTextToWhoeverSigned(text: String, parts: [String]) { #expect(split(text) == parts) }

    /// The end of an over shows after 5 seconds, and the next one is apart from it.
    @Test func marksOvers() {
        var random = Noise(state: 8), decoder = PileupDecoder(sampleRate: rate, pitch: 650), board = StationBoard(count: 2)
        func hear(_ samples: [Float]) -> String {
            let samples = samples.map { $0 + 0.03 * Float(random.gaussian()) }
            for start in stride(from: 0, to: samples.count, by: 500) {
                decoder.process(Array(samples[start..<min(start + 500, samples.count)]))
                board.update(decoder.stations)
            }
            return board.slots[0].line
        }
        func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }
        #expect(hear(audio("GM ALL UR ALL 599", wpm: 20, noise: 0) + silence(3)) == "GM ALL UR ALL 599")
        #expect(hear(silence(4)) == "GM ALL UR ALL 599 ‖")
        #expect(hear(silence(20)) == "GM ALL UR ALL 599 ‖")
        #expect(hear(audio("FB CHRIS TNX", wpm: 20, noise: 0) + silence(2)) == "GM ALL UR ALL 599 ‖ FB CHRIS TNX")
    }

    /// After tuning to somebody else, who then has the same tone, nothing of theirs is taken for the last station's.
    @Test func startsAfreshWhenTuned() {
        var random = Noise(state: 9), decoder = CWDecoder(sampleRate: rate, pitch: 650), board = StationBoard(count: 3), lines: [String] = []
        func hear(_ text: String) {
            let samples = (audio(text, wpm: 22, noise: 0) + [Float](repeating: 0, count: Int(2 * rate))).map { $0 + 0.03 * Float(random.gaussian()) }
            for start in stride(from: 0, to: samples.count, by: 500) {
                _ = decoder.process(Array(samples[start..<min(start + 500, samples.count)]))
                lines += decoder.finishedTurns
                board.update(decoder.stations)
            }
        }
        hear("CQ CQ DE W1AW/4 W1AW/4 K")
        _ = decoder.retune()
        lines += decoder.finishedTurns
        board.update(decoder.stations)
        hear("FB ON COLLINS = A FRIEND BOUGHT ONE")
        _ = decoder.pause()
        lines += decoder.finishedTurns
        #expect(lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } == ["W1AW/4: CQ CQ DE W1AW/4 W1AW/4 K", "FB ON COLLINS = A FRIEND BOUGHT ONE"])
        #expect(board.slots.map { $0.heard?.callsign } == ["W1AW/4", nil, nil])
        #expect(board.slots[1].line.hasPrefix("FB ON COLLINS"))
    }

    @Test func isQuickWithLongText() {
        let text = String(repeating: "R R TNX BEN W4DH DE N4MIO K N4MIO DE W4DH FB ES UR 599 K ", count: 200)
        let time = ContinuousClock().measure { _ = Turns.split(text, pauses: []) }
        #expect(time < .milliseconds(100), "\(time)")
        print("LONG TEXT", text.count, time)
    }

    /// Two people on exactly the same tone.
    @Test func separatesPeopleOnOneTone() {
        let gap = [Float](repeating: 0, count: Int(2 * rate))
        var random = Noise(state: 5)
        let turns = ["CQ CQ DE W4DH W4DH K", "W4DH DE N4MIO GM UR 599 K", "N4MIO DE W4DH R TU BEN 73 K"]
        let samples = turns.flatMap { audio($0, wpm: 22, pitch: 650, noise: 0) + gap }.map { $0 + 0.03 * Float(random.gaussian()) }
        // The conversation in order, with who sent each line.
        var main = CWDecoder(sampleRate: rate, pitch: 650), lines: [String] = []
        for start in stride(from: 0, to: samples.count, by: 500) {
            _ = main.process(Array(samples[start..<min(start + 500, samples.count)]))
            lines += main.finishedTurns
        }
        _ = main.pause()
        lines += main.finishedTurns
        #expect(lines.joined(separator: "\n").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            == ["W4DH: " + turns[0], "N4MIO: " + turns[1], "W4DH: " + turns[2]])

        var decoder = PileupDecoder(sampleRate: rate, pitch: 650)
        for start in stride(from: 0, to: samples.count, by: 500) { decoder.process(Array(samples[start..<min(start + 500, samples.count)])) }
        let heard = decoder.stations.map { ($0.callsign ?? "-") + ": " + $0.text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        #expect(heard == ["W4DH: CQ CQ DE W4DH W4DH K N4MIO DE W4DH R TU BEN 73 K", "N4MIO: W4DH DE N4MIO GM UR 599 K"])
    }
}
