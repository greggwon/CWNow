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
    /// a callsign sent several times through fades, and a / with a dit too many.
    @Test(arguments: [("cq-fading", "CQ CQ"), ("bt", "SOON BT IM GETTING"),
                      ("call-repeated", "see N4MIO"),
                      ("extra-dit", "WAS 250 DE W1AW/4 VA K")])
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
    ] as [(String, String?)])
    func picksOutCallsign(text: String, call: String?) {
        let station = PileupDecoder.Station(id: 1, toneFrequency: 650, wordsPerMinute: 20, text: text, isHeard: true)
        #expect(station.callsign == call)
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
