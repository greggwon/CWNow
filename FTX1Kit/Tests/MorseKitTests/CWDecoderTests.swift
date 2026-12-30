import AVFoundation
import Foundation
import Testing
@testable import MorseKit

struct Noise: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func gaussian() -> Float {
        let u = Float.random(in: 1e-7..<1, using: &self), v = Float.random(in: 0..<1, using: &self)
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

let rate = 48000.0
let message = "CQ CQ DE W1AW W1AW K"

/// Synthesises keyed audio. `noise` is the RMS of white noise relative to a 0.1 peak tone;
/// `jitter` is the spread of element lengths, as a fraction of a dit.
func audio(_ text: String, wpm: Double, pitch: Double = 650, noise: Float = 0.1,
           jitter: Double = 0, letterSpace: Double = 3, fade: Double = 0, seed: UInt64 = 1) -> [Float] {
    var random = Noise(state: seed)
    var keying = [Float](repeating: 0, count: Int(rate))
    func add(_ on: Bool, _ units: Double) {
        let wobble = jitter * Double(random.gaussian())
        let count = Int(max(0.4, units + wobble) * 1.2 / wpm * rate)
        keying += [Float](repeating: on ? 1 : 0, count: count)
    }
    for word in text.split(separator: " ") {
        for character in word {
            for (index, element) in MorseCode.pattern(for: character)!.enumerated() {
                if index > 0 { add(false, 1) }
                add(true, element == "-" ? 3 : 1)
            }
            add(false, letterSpace)
        }
        add(false, letterSpace * 4 / 3)
    }
    keying += [Float](repeating: 0, count: Int(2 * rate))
    var envelope: Float = 0
    return keying.enumerated().map { index, key in
        envelope += (key - envelope) / 100 // About 2 ms rise and fall.
        let t = Double(index) / rate
        let strength = 1 - fade * (0.5 - 0.5 * cos(2 * .pi * t / 6))
        return 0.1 * (envelope * Float(strength * sin(2 * .pi * pitch * t)) + noise * random.gaussian())
    }
}

func decode(_ samples: [Float], pitch: Double = 650) -> (text: String, decoder: CWDecoder) {
    var decoder = CWDecoder(sampleRate: rate, pitch: pitch)
    var text = ""
    for start in stride(from: 0, to: samples.count, by: 500) {
        text += decoder.process(Array(samples[start..<min(start + 500, samples.count)]))
    }
    return ((text + decoder.tentativeText).trimmingCharacters(in: .whitespaces), decoder)
}

@Suite struct CWDecoderTests {
    @Test(arguments: [8.0, 12, 18, 25, 35, 45])
    func decodesAtSpeed(wpm: Double) {
        let (text, decoder) = decode(audio(message, wpm: wpm))
        #expect(text == message)
        #expect(abs((decoder.wordsPerMinute ?? 0) / wpm - 1) < 0.12)
    }

    /// Code practice from W1AW at 5 WPM, as heard on 40 m: letters at 15 WPM, 1.5 seconds apart, and 3.5 between words.
    /// The letters were taken for words of their own: K5XYZ K came out as `K IS TU NM GE K`.
    @Test(arguments: [(15.0, 18.75), (18, 12)])
    func readsWidelySpacedLetters(wpm: Double, letterSpace: Double) {
        let message = "CQ CQ DE K5XYZ K5XYZ K"
        let (text, _) = decode(audio(message, wpm: wpm, letterSpace: letterSpace))
        #expect(text.uppercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") == message)
    }

    @Test(arguments: [470.0, 590, 650, 733, 860])
    func findsTone(pitch: Double) {
        let (text, decoder) = decode(audio(message, wpm: 20, pitch: pitch))
        #expect(text == message)
        #expect(abs(decoder.toneFrequency - pitch) <= 25)
    }

    // Noise RMS equal to the tone's peak is about 7 dB SNR in a 2.4 kHz bandwidth.
    @Test(arguments: [1, 2, 3] as [UInt64])
    func decodesInNoise(seed: UInt64) {
        #expect(decode(audio(message, wpm: 15, noise: 1.0, seed: seed)).text == message)
    }

    @Test(arguments: [1, 2, 3] as [UInt64])
    func toleratesHandKeying(seed: UInt64) {
        let words = decode(audio(message, wpm: 16, jitter: 0.15, seed: seed)).text.split(separator: " ")
            .map { CWLanguage.withoutDoubt(String($0)) }
            .filter { !$0.contains(where: \.isLowercase) } // Doubtful.
        // A word may be left out or marked as doubtful, but what is shown as sure must be right.
        #expect(words.count >= 5)
        #expect(words.allSatisfy { message.split(separator: " ").map(String.init).contains($0) })
    }

    @Test func dividesWordsRunTogether() {
        #expect(decode(audio("CQ WAS 250 DE W1AW/9IL 5NNNY", wpm: 28)).text == "CQ WAS 250 DE W1AW/9 IL 5NN NY")
    }

    @Test func knowsCallsigns() {
        for call in ["W1AW", "W1AW/9", "GM4ZFH", "4Z4DX", "3DA0RU", "VP2EAA", "K1A"] {
            #expect(CWLanguage.looksLikeCallsign(call), "\(call)")
        }
        for other in ["DEW1AW", "55N", "5NN", "W1AW(?)", "QRZ?"] {
            #expect(!CWLanguage.looksLikeCallsign(other), "\(other)")
        }
    }

    @Test func separatesDEFromCall() {
        #expect(decode(audio("TU DEW1AW QRZ?", wpm: 25)).text == "TU DE W1AW QRZ?")
        #expect(decode(audio("NAME PATRICK PATRICK HW?", wpm: 25)).text == "NAME PATRICK PATRICK HW?")
    }

    @Test func leavesOutStrayWords() {
        let (text, decoder) = decode(audio("SEA", wpm: 25))
        #expect(text == "")
        #expect(decoder.stations.map(\.text).joined().contains("SEA"))
    }

    @Test func countsDoubtfulCallsForLess() {
        let station = PileupDecoder.Station(id: 1, toneFrequency: 650, text: "K1ABD(?) K1ABC", isHeard: true)
        #expect(station.callsign == "K1ABC")
        #expect(PileupDecoder.Station(id: 1, toneFrequency: 650, text: "DE K1ABD(?)", isHeard: true).callsign == "K1ABD")
    }

    @Test func followsStretchedSpacing() {
        // The first few letters are needed to learn the spacing.
        let text = decode(audio("CQ CQ DE W1AW GUD TO NOT HAVE SNOW FER CHRISTMAS", wpm: 22, letterSpace: 5)).text
        #expect(text.hasSuffix("GUD TO NOT HAVE SNOW FER CHRISTMAS"))
    }

    @Test(arguments: [1, 2, 3] as [UInt64])
    func followsFading(seed: UInt64) {
        #expect(decode(audio(message, wpm: 18, fade: 0.6, seed: seed)).text == message)
    }

    /// The signal drops by 14 dB for a word, much faster than it can be followed from its past level.
    @Test(arguments: [1, 2, 3] as [UInt64])
    func readsThroughSuddenFade(seed: UInt64) {
        var samples = audio("NICE CHAT HAVE A MERRY CHRISTMAS", wpm: 14, noise: 0, seed: seed)
        for index in samples.count * 40 / 100..<samples.count * 60 / 100 { samples[index] *= 0.2 }
        var random = Noise(state: seed)
        for index in samples.indices { samples[index] += 0.05 * random.gaussian() }
        #expect(decode(samples).text.contains("NICE CHAT HAVE A MERRY CHRISTMAS"))
    }

    @Test func followsSpeedChange() {
        let text = decode(audio(message, wpm: 25) + audio("R R TNX FER CALL ES 73 DE K6ABC", wpm: 13)).text
        #expect(text.hasPrefix(message))
        #expect(text.hasSuffix("ES 73 DE K6ABC"))
    }

    @Test func decodesShortFirstBurst() {
        // Too little for the main text, but shown among the stations.
        #expect(decode(audio("K", wpm: 15)).decoder.stations.map { $0.text.trimmingCharacters(in: .whitespaces) } == ["K"])
    }

    @Test(arguments: [1, 2, 3] as [UInt64])
    func staysQuietOnNoise(seed: UInt64) {
        var random = Noise(state: seed)
        let text = decode((0..<Int(30 * rate)).map { _ in 0.05 * random.gaussian() }).text
        #expect(text.count <= 1)
    }

    @Test func ignoresNoiseBetweenCalls() {
        var random = Noise(state: 9)
        let pause = (0..<Int(8 * rate)).map { _ in 0.02 * random.gaussian() }
        let call = audio("CQ W1AW/1", wpm: 29, noise: 0.2)
        let text = decode(call + pause + call + pause + call).text
        #expect(text == "CQ W1AW/1 CQ W1AW/1 CQ W1AW/1")
    }

    @Test func separatesStationsByTone() {
        let pause = [Float](repeating: 0, count: Int(rate))
        let caller = audio("DE K6ABC K6ABC", wpm: 20, pitch: 525).map { $0 * 0.6 }
        let text = decode(audio("CQ CQ W1AW/1", wpm: 29) + pause + caller + pause + audio("K6ABC 5NN", wpm: 29)).text
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines == ["CQ CQ W1AW/1", "DE K6ABC K6ABC", "K6ABC 5NN"])
    }

    @Test func handlesSilence() {
        #expect(decode([Float](repeating: 0, count: 480_000)).text == "")
    }

    @Test func neverTrustsDoubtfulCalls() {
        #expect(CWLanguage.looksLikeCallsign("W1AW") && !CWLanguage.looksLikeCallsign("w1aw"))
    }

    /// After our own sending, the other station comes back at once.
    @Test(arguments: [0.02, 0.15, 0.5], [12.0, 20])
    func catchesFirstLetterOfReply(delay: Double, wpm: Double) {
        var decoder = CWDecoder(sampleRate: rate, pitch: 650)
        _ = decoder.process(audio("W5GGW 5NN NY", wpm: wpm))
        _ = decoder.pause()
        // The helper starts with a second of silence.
        let reply = Array(audio("TU GREG MC 73 DE W2T", wpm: wpm, seed: 2).dropFirst(Int((1 - delay) * rate)))
        var text = ""
        for start in stride(from: 0, to: reply.count, by: 480) {
            text += decoder.process(Array(reply[start..<min(start + 480, reply.count)]))
        }
        text += decoder.tentativeText
        #expect(text.split(whereSeparator: \.isWhitespace).joined(separator: " ") == "TU GREG MC 73 DE W2T")
    }

    @Test func dictionaryKnowsWordsAndTheirStarts() {
        let words = ["garden", "carry", "complain", "watch", "ox", "Paris", "gardener"].map { Data($0.utf8) }
        let dictionary = EnglishDictionary(words: words)
        for word in ["GARDEN", "GARDENS", "GARDENER", "CARRIED", "COMPLAINING", "WATCHES"] { #expect(dictionary.contains(word)) }
        for word in ["GARDE", "OX", "PARIS", "WATCHS", "ZEBRA", "AAAAA"] { #expect(!dictionary.contains(word)) }
        #expect(dictionary.hasWord(startingWith: "GARDE") && dictionary.hasWord(startingWith: "CARRI"))
        #expect(!dictionary.hasWord(startingWith: "GARDX") && !dictionary.hasWord(startingWith: "ZZZ"))
        #expect(!EnglishDictionary(path: "/nowhere").contains("GARDEN"))
        #expect(EnglishDictionary().contains("CLIMBING")) // The one on this Mac.
    }

    @Test func findsOwnCallsign() {
        #expect(CWDecoder.sender(of: "CQ CQ CQ W5GGW W5GGW K") == "W5GGW")
        #expect(CWDecoder.sender(of: "n4sni de w5ggw agn? k") == "W5GGW")
        #expect(CWDecoder.sender(of: "TU N4SNI 5NN 5NN BK") == nil)
    }

    /// Hardly audible: noise of 2.4 kHz bandwidth is about as strong as the tone.
    @Test(arguments: [1, 2, 3] as [UInt64])
    func readsWeakSlowSignals(seed: UInt64) {
        let sent = "W5GGW DE N4SNI N4SNI K"
        let text = decode(audio(sent, wpm: 12, noise: 2.2, seed: seed)).text
        let shown = text.uppercased().replacingOccurrences(of: "(?)", with: "").trimmingCharacters(in: .whitespaces)
        #expect(errorRate(sent, shown) <= 0.1, "\(text)")
    }

    /// Expecting a callsign must not make it appear in what somebody else sends, or in noise.
    @Test func expectingACallDoesNotInventIt() {
        for (text, noise) in [("CQ CQ DE W5GDW W5GDW K", 1.0), ("CQ CQ DE W5CGW W5CGW K", 0.5), ("E", 2)] as [(String, Float)] {
            var decoder = CWDecoder(sampleRate: 48000, pitch: 650)
            decoder.expectedCalls = ["W5GGW"]
            var output = decoder.process(audio(text, wpm: 14, noise: noise, seed: 4))
            output += decoder.tentativeText
            #expect(!output.contains("W5GGW"), "\(output)")
        }
    }
}

@Suite struct OverTests {
    @Test func waitsLongerWithinAnOver() {
        #expect(CWDecoder.longestPause(after: "UR 599 IN AZ HW? BK ") == 1)
        #expect(CWDecoder.longestPause(after: "NAME RUSS SO?BK") == 1)
        #expect(CWDecoder.longestPause(after: "CQ CQ DE W5GGW ") == 1.3)
        #expect(CWDecoder.longestPause(after: "W5GGW 5NN NC") == 1.3)
        #expect(CWDecoder.longestPause(after: "TU W1AW/4 GA") == 1.3)
        #expect(CWDecoder.longestPause(after: "R FB GREGG 73 TU ") == 1.3)
        #expect(CWDecoder.longestPause(after: "UR RST 55N 55N MY QTH ") == 3)
        #expect(CWDecoder.longestPause(after: "") == 3)
    }

    /// Notices the end of a call soon, but not between its words.
    @Test func noticesTheEndOfAnOver() throws {
        let url = try #require(Bundle.module.url(forResource: "Recordings/cq-fading", withExtension: "wav"))
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        var decoder = CWDecoder(sampleRate: file.processingFormat.sampleRate, pitch: 650)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        var station: Int?
        for start in stride(from: 0, to: samples.count, by: 480) {
            _ = decoder.process(Array(samples[start..<min(start + 480, samples.count)]))
            station = station ?? decoder.stationSending
        }
        let id = try #require(station)
        _ = decoder.process((0..<Int(4 * file.processingFormat.sampleRate)).map { _ in Float.random(in: -0.0005...0.0005) })
        #expect(!decoder.isSending(id))
        #expect(decoder.stationSending == nil)
    }
}


/// What an electronic keyer worked by hand, and a transmitter that is slow to start, do to the code. Heard on 40 m.
@Suite struct KeyerTests {
    /// Keys `words`, each character given as its marks. `clip` is how much of the first dit of each word is lost, in dits.
    private func keyed(_ words: [[String]], wpm: Double = 33, clip: Double = 0, spaceJitter: Double = 0,
                       noise: Float = 0.1) -> [Float] {
        var random = Noise(state: 3), samples: [Float] = [], envelope: Float = 0
        func add(_ on: Bool, _ units: Double) {
            for _ in 0..<Int(units * 1.2 / wpm * rate) {
                envelope += ((on ? 1 : 0) - envelope) / 100
                let t = Double(samples.count) / rate
                samples.append(0.1 * (envelope * Float(sin(2 * .pi * 650 * t)) + noise * random.gaussian()))
            }
        }
        add(false, 25)
        for word in words {
            for (number, character) in word.enumerated() {
                for (index, mark) in character.enumerated() {
                    let lost = number == 0 && index == 0 && mark == "." ? clip : 0
                    add(false, lost)
                    add(true, (mark == "-" ? 3 : 1) - lost)
                    add(false, 1)
                }
                add(false, max(0.8, 2 + spaceJitter * Double(random.gaussian())))
            }
            add(false, 4)
        }
        add(false, 60)
        return samples
    }
    private func marks(_ text: String) -> [[String]] {
        text.split(separator: " ").map { $0.map { MorseCode.pattern(for: $0)! } }
    }

    @Test func readsClippedFirstDit() {
        let text = "BUT HEAVY IRON TO MOVE = STILL HAVE HENRY MODEL 2K SERIAL NR 0001"
        #expect(decode(keyed(marks(text), clip: 0.65)).text == text)
        #expect(decode(keyed(marks(text))).text == text)
    }

    @Test func readsOneDitTooMany() {
        var words = marks("STILL HAVE IT IN MY SHOP = DONT USE IT")
        words[5][1] = "....."
        #expect(decode(keyed(words)).text == "STILL HAVE IT IN MY SHOP = DONT USE IT")
    }

    @Test func readsPlaceRunTogetherWithCall() {
        var words = WordTable(letters: [])
        #expect(words.cost(of: "W1AW/8MI") < words.cost(of: "1AW/8MI") - 8)
        #expect(words.cost(of: "W1AW/8MI") > words.cost(of: "W1AW/8"))
        #expect(words.cost(of: "K5XYZ/8MI") > 20) // Never heard of.
        words = WordTable(letters: [], familiar: ["K5XYZ/8": 6])
        #expect(words.cost(of: "K5XYZ/8MI") < 16)
    }

    /// Every dit and dah is perfect from a keyer. Then only the spaces between the letters tell.
    @Test func tellsWhatItIsSentWith() {
        let words = marks("THE BAND IS GOOD TODAY AND I HAVE A NEW ANTENNA UP")
        #expect(decode(keyed(words)).decoder.stations.first?.keying == .computer)
        #expect(decode(audio("THE BAND IS GOOD TODAY AND I HAVE A NEW ANTENNA UP", wpm: 20, jitter: 0.45)).decoder.stations.first?.keying == .hand)
        #expect(decode(keyed(words, spaceJitter: 0.8)).decoder.stations.first?.keying == .paddle)
        #expect(decode(keyed(marks("CQ DE W1AW"))).decoder.stations.first?.keying == nil)
    }
}
