import Foundation
import Testing
@testable import MorseKit

@Suite struct PileupDecoderTests {
    func stations(in samples: [Float]) -> [PileupDecoder.Station] {
        var decoder = PileupDecoder(sampleRate: rate, pitch: 650)
        for start in stride(from: 0, to: samples.count, by: 500) {
            decoder.process(Array(samples[start..<min(start + 500, samples.count)]))
        }
        return decoder.stations
    }

    func mix(_ parts: [[Float]]) -> [Float] {
        var total = [Float](repeating: 0, count: parts.map(\.count).max()!)
        for part in parts { for index in part.indices { total[index] += part[index] } }
        return total
    }

    @Test func separatesStationsSendingTogether() {
        let heard = stations(in: mix([
            audio("DE W0ITT W0ITT", wpm: 18, pitch: 475, seed: 1),
            audio("W1AW/1 DE N5KO N5KO K", wpm: 25, pitch: 650, noise: 0, seed: 2),
            audio("K6ABC K6ABC K6ABC", wpm: 21, pitch: 825, noise: 0, seed: 3).map { $0 * 0.6 },
        ]))
        #expect(heard.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            == ["DE W0ITT W0ITT", "W1AW/1 DE N5KO N5KO K", "K6ABC K6ABC K6ABC"])
    }

    /// Stations sending in turn over a steady noise floor.
    func overs(_ parts: [(text: String, wpm: Double, pitch: Double, strength: Float)], seed: UInt64 = 1) -> [Float] {
        let silence = [Float](repeating: 0, count: Int(0.5 * rate))
        var random = Noise(state: seed)
        return parts.flatMap { part in
            audio(part.text, wpm: part.wpm, pitch: part.pitch, noise: 0).map { $0 * part.strength } + silence
        }.map { $0 + 0.03 * Float(random.gaussian()) }
    }

    /// Signals recorded on 40 m that were once misread: a station fading after a pause, whose pitch was then
    /// unclear, a BT that was taken for DE,
    /// a callsign sent several times through fades, and a / with a dit too many. On 20 m, somebody who waited
    /// before the last dit of L, S and 5 for as long as between letters.
    @Test(arguments: [("cq-fading", "CQ CQ"), ("bt", "SOON BT IM GETTING"),
                      ("call-repeated", "see N4MIO"),
                      ("extra-dit", "WAS 250 DE W1AW/4 VA K"), ("late-dit", "RST RST 599 5NN QTH")])
    func readsRecordings(name: String, text: String) throws {
        let heard = try stations(inRecording: name)
        #expect(heard.contains { words($0.text).contains(text) }, "\(heard.map(\.text))")
    }

    /// Too garbled to read. It was once shown as TOGUES, ORIGINAL and FISHING, as if there were no doubt.
    @Test func doesNotPassOffGuessesAsWords() throws {
        for station in try stations(inRecording: "garbled") {
            let sure = station.text.split(whereSeparator: \.isWhitespace).filter { $0.count > 3 && !$0.contains(where: \.isLowercase) }
            #expect(sure.isEmpty, "\(station.text)")
        }
    }

    func stations(inRecording name: String) throws -> [PileupDecoder.Station] {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "wav", subdirectory: "Recordings"))
        // 16-bit mono at 8 kHz, after a header of 44 bytes.
        let bytes = [UInt8](try Data(contentsOf: url).dropFirst(44))
        let samples = stride(from: 0, to: bytes.count - 1, by: 2).map { index in
            Float(Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)) / 32768
        }
        var decoder = PileupDecoder(sampleRate: 8000, pitch: 650)
        for start in stride(from: 0, to: samples.count, by: 320) {
            decoder.process(Array(samples[start..<min(start + 320, samples.count)]))
        }
        decoder.pause()
        return decoder.stations
    }

    func words(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    @Test(arguments: [0.5, 0.35, 0.25, 0.18, 0.12] as [Float], [1, 2, 3] as [UInt64])
    func separatesStationsOnTheSameTone(strength: Float, seed: UInt64) {
        let heard = stations(in: overs([
            ("CQ W1AW/1 CQ W1AW/1", 29, 651, 1), ("K6ABC K6ABC", 24, 658, strength),
            ("K6ABC 5NN TU", 29, 651, 1), ("N5KO N5KO", 20, 644, strength),
        ], seed: seed))
        #expect(heard.map { words($0.text) }
            == ["N5KO N5KO", "CQ W1AW/1 CQ W1AW/1 K6ABC 5NN TU", "K6ABC K6ABC"])
    }

    @Test(arguments: [
        ("CQ W1AW/1 CQ W1AW/1 W0ITT 5NN ME", "W1AW/1"), ("W1AW/1 DE N5KO N5KO K", "N5KO"),
        ("W0ITT", "W0ITT"), ("GUD TO HAVE 5NN 73", nil),
        // As AI0Y worked Europe on 20 m, never sending DE or CQ.
        ("HA8LNN 5NN ND\nHA8LNN 73 ti0td\nHA7SH 5NN ND\nHA7SH 73 AI0Y ee\nOM6MW 5NN ND\nOM6MW 73 AI0Y\nSP4? SP4DNX 5NN ND\n", "AI0Y"),
        // With the name of the contest.
        ("K3TW RAC\nCQ RAC K3TW K3TW RAC VE3NNT TU 5NN 63 VE3NNT TU K3TW CQ RAC K3TW", "K3TW"), ("CQ RAC K3TW ", "K3TW"),
        ("CQ rac K3TW K3TW RAC\nCQ RAC K3TW K3TW RAC\nCQ RAC K3TW K3TW RAC\nC", "K3TW"),
        ("CQ RAC kve K3TW", "K3TW"), ("CQ WW TEST N5KO", "N5KO"), ("CQ RAC DE N5KO N5KO", "N5KO"),
        ("CQ RAC K6ABC 5NN 12", nil), ("CQ RAC TU K6ABC", nil), ("CQ THE OP HERE SAYS K6ABC", nil), ("CQ 250 K6ABC 5NN OH", nil),
        // Without CQ.
        ("1G annet AC1GF TU 5NN BC STENTS TU VE7WO(?)\nRQ\nrq\nrac = ?yo TEST RAC VE7WO TEST tac VE7WO IT RAC VE7WO TEE", "VE7WO"),
        ("TEST RAC VE7WO TEST", "VE7WO"), ("I7 TU RAC N4TB\nKN6X 5NN 188\nTU RAC N4TB", "N4TB"),
        ("K3TW RAC VE3NNT", nil), ("RAC VE3NNT TU 5NN 63 TEST", nil), ("TNX FER TEST K6ABC", nil),
        // As W3RJ worked Europe: the other callsign, then his own.
        ("VX1EL W3RJ TU M M\nTUEE DH2MH W3RJ GN UR 559 OP RICH\nDH2MS W3RJ BK\nF5JKQ W3RJ GM CHRIS UR 559 OP RICH", "W3RJ"),
        ("SV1RUX W3RJ 161 TU I QRZ QRZ W3RJ F6AXX F6AXX W3RJ GA NORBERT", "W3RJ"),
        ("TU QRZ? W1AW/7 WA CQ CQ W1AW/7 WA\nK7WA 5NN WA\nWQ5L", "W1AW/7"),
        ("TE3QAM VE3QAM VE3QAM K", "VE3QAM"), ("N4KEY N4KEY K", "N4KEY"),
        // Misread now and then.
        ("CQ DE M1AW/4\nCQ DE W1AW/4 NC CQ DE W1AW CQ DE W1AW/4 NC", "W1AW/4"),
        ("TU W1AW/4 K1RIF 5NN NC TU W1AW/4 W5KB 5NN NC TU W1AW/4", "W1AW/4"),
        // Talking about, or to, somebody else.
        ("K6ABC 5NN\nHA7SH 73 K6ABC\nOM6MW 73 K6ABC\n", nil), ("GUD QSO WID K6ABC\nHA7SH TU K6ABC\nHA7SH 73 K6ABC\n", nil),
        ("DE N5KO TNX QSO\nK6ABC 73 W0ITT\n", "N5KO"), ("W0ITT 73 K6ABC\n", nil),
    ] as [(String, String?)])
    func picksOutCallsign(text: String, call: String?) {
        let station = PileupDecoder.Station(id: 1, toneFrequency: 650, wordsPerMinute: 20, text: text, isHeard: true)
        #expect(station.callsign == call)
    }

    /// Not sure enough to be shown without a question mark.
    @Test(arguments: [
        ("DM2CWM TU W1AW/4 NC", "W1AW/4"), ("W5GGW AC7JW ? BK", "AC7JW"), ("KN6X 5NN 188 TU RAC N4TB", "N4TB"), ("TU RAC N4TB\nKN6X", "N4TB"), ("esh KD2FSH(?) K", "KD2FSH"),
        ("5NN 5NN 4A4A 4A4A BK", nil), ("W5GGW 5NN NC", nil), ("W5GGW TU 5NN FL", nil), ("K0SN K0SN 5NN MT", nil),
        ("W2YRL W2YRL DE", nil), ("GUD TO HEAR K6ABC ON THE AIR", nil),
    ] as [(String, String?)])
    func guessesCallsign(text: String, call: String?) {
        let own = OwnCallsign(text)
        #expect(own.call == nil && own.guess == call)
    }

    @Test func oneStrongStationIsNotSeveral() {
        #expect(stations(in: audio(message, wpm: 29, noise: 0.03)).count == 1)
    }

    @Test func showsNothingForNoise() {
        for seed in 5..<9 {
            var random = Noise(state: UInt64(seed))
            #expect(stations(in: (0..<Int(20 * rate)).map { _ in 0.05 * random.gaussian() }).isEmpty)
        }
    }

    /// The radio's filter leaves only part of the passband with any noise in it.
    @Test(arguments: [100.0, 250, 500], 1...2)
    func showsNothingForFilteredNoise(width: Double, seed: Int) {
        var random = Noise(state: UInt64(seed))
        // Noise as many tones of random pitch and phase.
        let tones = (0..<Int(width / 3)).map { index in
            (650 - width / 2 + 3 * (Double(index) + Double.random(in: 0..<1, using: &random)),
             Double.random(in: 0..<(2 * .pi), using: &random))
        }
        var samples = [Float](repeating: 0, count: Int(20 * rate))
        for (pitch, phase) in tones {
            // Rotating a phasor is much quicker than a sine per sample.
            let step = 2 * Double.pi * pitch / rate, c = cos(step), s = sin(step)
            var x = cos(phase), y = sin(phase)
            for index in samples.indices {
                samples[index] += Float(0.005 * x)
                (x, y) = (x * c - y * s, x * s + y * c)
            }
        }
        #expect(stations(in: samples).map(\.text) == [])
        var decoder = CWDecoder(sampleRate: rate, pitch: 650)
        #expect(decoder.process(samples) + decoder.tentativeText == "")
    }
}

/// Two people in contact, who take turns on nearly the same tone.
@Suite struct ContactTests {
    private static let first = "N9XTA DE W7XRF GM = STILL HAVE MY OLD HENRY AMP IN THE SHOP BUT NEVER USE IT K"
    private static let second = "GOOD TO HEAR YOU = THE BAND IS OPEN TO THE EAST TODAY AND I WORKED TWO NEW ONES K"

    /// - Parameters:
    ///   - apart: in Hz.
    ///   - wpm: of the second. The first sends at 33.
    @Test(arguments: [(1.0, 28.0), (2.0, 33.0), (4.4, 39.0)])
    func separates(apart: Double, wpm: Double) {
        let decoder = decode(audio(Self.first, wpm: 33) + audio(Self.second, wpm: wpm, pitch: 650 + apart, seed: 2)).decoder
        #expect(decoder.stations.count == 2)
        let own = decoder.stations.first { $0.callsign == "W7XRF" }, other = decoder.stations.first { $0.callsign == nil }
        #expect(own?.text.contains("NEVER USE IT K") == true)
        #expect(own?.text.contains("EAST") == false)
        #expect(other?.text.contains("GOOD TO HEAR YOU") == true)
        // Named by the one who signed.
        #expect(other?.likelyCallsign == "N9XTA")
    }

    /// Fading and speed as they were do not make two of one.
    @Test func keepsOneStationWhole() {
        let decoder = decode(audio(Self.first, wpm: 25, fade: 0.7) + audio(Self.second, wpm: 25, fade: 0.7, seed: 2)).decoder
        #expect(decoder.stations.count == 1)
    }

    /// KB4T listened for two minutes to somebody on another tone, and was taken for somebody new after that.
    @Test func remembersWhoListens() {
        var random = Noise(state: 3)
        let pause = (0..<Int(120 * rate)).map { _ in 0.03 * Float(random.gaussian()) }
        let decoder = decode(audio(Self.first, wpm: 25) + pause + audio("= OK STEVE FB ES UR RIGHT THE BUG", wpm: 25, pitch: 649, seed: 2)).decoder
        #expect(decoder.stations.count == 1)
        #expect(decoder.stations.first?.callsign == "W7XRF")
        #expect(decoder.stations.first?.text.contains("STEVE FB") == true)
    }

    @Test func findsPartner() {
        #expect(PileupDecoder.partner(of: "W7RF", in: "MI K W0VTT DE W7RF K") == "W0VTT")
        #expect(PileupDecoder.partner(of: "W1AW", in: "CQ CQ DE W1AW K") == nil)
    }

    /// KC8YEJ with the first dah cut short is UC8YEJ. The answer tells.
    @Test func correctsDoubtfulCall() {
        func corrected(_ text: String) -> String? { PileupDecoder.corrected(text, to: "KC8YEJ") }
        #expect(corrected("UC8YEJ(?) \n") == "KC8YEJ(?) \n")
        #expect(corrected("UC8YEJ \n") == nil) // Heard clearly.
        #expect(corrected("KC8YEB(?) UC8YED(?) ") == "KC8YEJ(?) UC8YED(?) ") // The second is two letters off.
        #expect(corrected("UC8YEJ(?) \nCQ \nTU ") == nil) // Long ago.
    }
}
