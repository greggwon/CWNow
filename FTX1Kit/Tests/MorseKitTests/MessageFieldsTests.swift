import Foundation
import Testing
@testable import MorseKit

@Suite struct MessageFieldsTests {
    @Test func fillsIn() {
        #expect(MessageFields.fill("TU <call> UR <RST> <rst> BK", with: [.call: "W1AW/4", .rst: "57N"]) == "TU W1AW/4 UR 57N 57N BK")
        #expect(MessageFields.fill("<Call> UR <rst>", with: [.rst: "5NN", .name: " "]) == "<Call> UR 5NN")
        #expect(MessageFields.fields(in: "tu <CALL> DE <mycall> NAME") == [.call, .mycall])
    }

    @Test func fillsInNumber() {
        #expect(MessageFields.fill("TU 5NN <num> <NUM>", with: [.num: "12"]) == "TU 5NN 12 12")
        #expect(MessageFields.fill("5NN <+num> <+NUM> <num>", with: [.num: "12", .countingNum: "12"]) == "5NN 12 12 12")
        #expect(MessageFields.fields(in: "5NN <+num>") == [.countingNum])
        #expect(MessageFields.fields(in: "5NN <num>") == [.num])
        #expect(["9", "012", "099", "999", " 7 ", "", "0"].map { MessageFields.number(after: $0) } == ["10", "013", "100", "1000", "8", nil, nil])
        #expect(MessageFields.number(" 12 ") == "12")
        #expect(MessageFields.number("012") == "012")
        for text in ["", "0", "-1", "+5", "1A", "1 2"] { #expect(MessageFields.number(text) == nil, "\(text)") }
    }

    @Test func fillsInAntenna() {
        #expect(MessageFields.fill("RIG <rig> ANT <Antenna>", with: [.rig: "FTX-1", .antenna: "VERTICAL"]) == "RIG FTX-1 ANT VERTICAL")
        #expect(MessageFields.Field.antenna.isOwn)
    }

    @Test func repeatsLastNumber() {
        #expect(MessageFields.fields(in: "<lastnum> <lastnum>") == [.lastNum])
        #expect(MessageFields.fill("<lastnum> <num>", with: [.num: "13", .lastNum: "12"]) == "12 13")
    }

    @Test(arguments: [
        ("CQ MST N6CHU\nTU n6chu mt MST N6CHU\nCQ MST N6CHU", "MST"), ("MSTMSTMST MST DE VE3RIA VE3RIA\nDE VE3RIA VE3RIA VE3RIA MST K", "MST"),
        ("TEST RAC VE7WO TEST tac VE7WO IT RAC VE7WO TEE", "RAC"), ("CQ RAC K3TW K3TW RAC\nCQ RAC K3TW", "RAC"),
        ("TEST N3RD K1JH DAVE 41\nTEST N3RD", "TEST"), ("CQ WW K6ABC CQ WW K6ABC", "WW"), ("CQ POTA DE N5KO CQ POTA DE N5KO", "POTA"),
        // Not sure enough, or just talk.
        ("CQ MST N6CHU", nil), ("CQ mst K6ABC CQ mst K6ABC", nil), ("GUD RAC CONTEST AND THE TEST TODAY", nil),
        ("CQ DE W1AW/4 CQ DE W1AW/4", nil), ("WW K6ABC WW K6ABC", nil), ("", nil),
    ] as [(String, String?)])
    func recognizesEvent(text: String, name: String?) { #expect(HeardEvent.name(in: text) == name) }

    /// Every usual message can be sent once all the details are known.
    @Test func exchangesAreComplete() {
        let values: [MessageFields.Field: String] = [.call: "N9XTA", .rst: "57N", .mycall: "K5XYZ", .name: "ANN", .qth: "RENO NV", .rig: "FTX-1"]
        for exchange in MessageFields.exchanges {
            let text = MessageFields.fill(exchange.text, with: values)
            #expect(MessageFields.fields(in: exchange.text).contains(.mycall) || exchange.name == "Short report")
            #expect(text.allSatisfy { $0.isUppercase || $0.isNumber || " /?-=".contains($0) }, "\(text)")
        }
    }

    @Test func tellsHour() {
        #expect(MessageFields.time(Date(timeIntervalSince1970: 0)) == "00UTC")
        #expect(MessageFields.time(Date(timeIntervalSince1970: 86400 + 8 * 3600 + 3599)) == "08UTC")
        #expect(MessageFields.time(Date(timeIntervalSince1970: 15 * 3600)) == "15UTC")
    }

    @Test func reports() {
        #expect(MessageFields.report(on: "W5GGW 5NN NC", strength: 7.2) == "57N")
        #expect(MessageFields.report(on: "W5GGW 5NN NC", strength: 12) == "5NN") // 20 dB over S9.
        #expect(MessageFields.report(on: "W5GGW 5NN NC", strength: 0.2) == "51N")
        #expect(MessageFields.report(on: "W5GGW 5NN NC", strength: nil) == "5NN")
    }

    @Test(arguments: [("CQ DE W1AW K", 5), ("NAME IS tom hr IN OHIO", 4), ("naie ts IOM(?) hr", 3),
                      ("nrs dkt e\nTHE RIG IS OLD\n", 5), // Only the last over counts.
                      ("THE RIG is odl ee hr\nBK", 3)]) // Unless it is very short.
    func readability(text: String, expected: Int) {
        #expect(MessageFields.readability(of: text) == expected)
    }

    @Test func judgesStrengthFromNoise() {
        #expect(StrengthLog.units(signalToNoise: 15) == 3)
        #expect(StrengthLog.units(signalToNoise: 27) == 6)
        #expect(StrengthLog.units(signalToNoise: 60) == 9)
        // Four times the noise is 12 dB. Very strong signals differ less, because their own keying spills over.
        func decibels(noise: Float) -> Double {
            var decoder = CWDecoder(sampleRate: rate, pitch: 650), log = StrengthLog(), start = Date()
            let samples = audio("CQ CQ DE W1AW W1AW K", wpm: 20, noise: noise)
            for index in stride(from: 0, to: samples.count, by: 1200) {
                _ = decoder.process(Array(samples[index..<min(index + 1200, samples.count)]))
                start += 0.1
                if let station = decoder.stationKeying, let ratio = decoder.signalToNoise(of: station) { log.add(ratio, for: 1, at: start) }
            }
            return log.strength(of: 1) ?? 0
        }
        #expect(decibels(noise: 0.2) > decibels(noise: 0.8) + 8)
    }

    @Test func measuresLastOver() {
        var log = StrengthLog()
        let start = Date()
        for index in 0..<20 { log.add(9, for: 1, at: start + Double(index) / 10) }
        #expect(log.strength(of: 1) == 9)
        // Ten seconds later it has faded. Half of the readings fall between dits and dahs.
        for index in 0..<40 { log.add(index % 2 == 0 ? 5 : 1, for: 1, at: start + 12 + Double(index) / 10) }
        #expect(log.strength(of: 1) == 5)
        #expect(log.strength(of: 2) == nil)
    }
}
