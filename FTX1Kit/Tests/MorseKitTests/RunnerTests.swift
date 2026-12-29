import Testing
@testable import MorseKit

/// Somebody who calls CQ and works one station after another keeps the row, whoever is worked.
@Suite struct RunnerTests {
    /// As copied off the air, with a line for each over. K3TW never signed with DE.
    static let k3tw = """
        TU K3TW CQ RAC K3TW K3TW RAC
        VA3YV TU 5NN 66
        VA3YV TU K3TW ca
        CQ RAC K3TW K3TW RAC
        CQ RAC K3TW K3TW RACE
        CQ RAC K3
        K3TW RAC
        CQ RAC K3TW K3TW RAC HEE GO WK3WW TU 5NN 67
        HNY TU K3TW CQ RAC K3TW K3TW RAC
        DE KD9TWA TU 5NN 68
        TU K3TW CQ RAC K3TW K3TW RAC
        AC K3TW K3TW RAC CQ RAC K3TW K3TW RAC
        W3FIZ TU 5NN 69
        CQ RAC K3TW K3TW RAC

        """

    /// The names of the rows after each word, and of the one whose text is newest.
    private func names(_ text: String) -> [(rows: [String?], latest: String?, heard: String)] {
        let characters = Array(text), pauses = characters.indices.filter { characters[$0].isNewline }.map { $0 + 1 }
        return characters.indices.filter { characters[$0].isWhitespace }.map { end in
            let heard = String(characters[...end])
            let parts = Turns.split(heard, pauses: pauses.filter { $0 <= end + 1 }).map { part in
                (PileupDecoder.Station(id: 1, toneFrequency: 650, text: part.text, isHeard: true, sender: part.sender).callsign, part.isLatest)
            }
            return (parts.map(\.0), parts.first { $0.1 }?.0, String(heard.suffix(40)))
        }
    }

    @Test func keepsNameWordByWord() {
        // Nothing tells at first.
        for step in names(Self.k3tw) where step.heard != "TU " && !step.heard.hasPrefix("TU K3TW") || step.heard.count > 20 {
            if step.rows != ["K3TW"] { Issue.record("BAD \(step.rows) after \(step.heard.debugDescription)") }
        }
    }

    @Test(arguments: [("CQ RAC K3TW K3TW RAC", 1), ("K3TW DE N5KO N5KO", 0), ("N5KO", 0), ("W5GGW 5NN 70", 2), ("W5GGW DE N5KO N5KO K", 2),
                      ("W5GGW 5NN 70\nTU K3TW CQ RAC K3TW", 1), ("W5GGW 5NN 70\nTU K3TW\nN5KO 5NN 71", 0)])
    func ranksWhomToAnswer(text: String, priority: Int) {
        let station = PileupDecoder.Station(id: 1, toneFrequency: 650, text: text, isHeard: true, sender: text.contains("K3TW CQ") ? "K3TW" : nil)
        #expect(station.priority(for: ["W5GGW"]) == priority)
    }

    /// It is worked out anew with each letter.
    @Test func isQuickWithLongText() {
        let text = String(repeating: Self.k3tw, count: 20), characters = Array(text)
        let pauses = characters.indices.filter { characters[$0].isNewline }.map { $0 + 1 }
        let time = ContinuousClock().measure {
            for part in Turns.split(text, pauses: pauses) {
                _ = PileupDecoder.Station(id: 1, toneFrequency: 650, text: part.text, isHeard: true, sender: nil).callsign
            }
        }
        print("LONG", characters.count, time)
        #expect(time < .milliseconds(200))
    }

    /// With real signatures too. Only the caller's own words are the caller's.
    @Test func separatesCaller() {
        let steps = names("CQ RAC K3TW K3TW RAC\nK3TW DE N5KO N5KO\nN5KO TU 5NN 70\nTU 5NN 12\nTU K3TW\nCQ RAC K3TW K3TW RAC\nDE W0ITT W0ITT\nW0ITT TU 5NN 71\nTU K3TW\nK6ABC TU 5NN 72\n")
        #expect(steps.last?.rows == ["K3TW", "N5KO", "W0ITT"])
        #expect(steps.last?.latest == "K3TW")
    }
}
