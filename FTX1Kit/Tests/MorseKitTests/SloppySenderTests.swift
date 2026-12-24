import Foundation
import Testing
@testable import MorseKit

/// A style of hand keying. Lengths are in dits; `jitter` is the relative spread of each.
struct Sender: Sendable, CustomTestStringConvertible {
    var name: String
    var dah = 3.0, elementGap = 1.0, letterGap = 3.0, wordGap = 7.0
    var markJitter = 0.1, gapJitter = 0.15
    /// Highest acceptable character error rate.
    var limit: Double
    var testDescription: String { name }
}

/// Edit distance divided by the length of what was sent.
func errorRate(_ sent: String, _ received: String) -> Double {
    let a = Array(sent), b = Array(received)
    var row = Array(0...b.count)
    for i in a.indices {
        var diagonal = row[0]
        row[0] = i + 1
        for j in b.indices {
            let substitution = diagonal + (a[i] == b[j] ? 0 : 1)
            diagonal = row[j + 1]
            row[j + 1] = min(substitution, row[j] + 1, row[j + 1] + 1)
        }
    }
    return Double(row[b.count]) / Double(a.count)
}

@Suite struct SloppySenderTests {
    static let senders = [
        Sender(name: "careful", markJitter: 0.05, gapJitter: 0.05, limit: 0.005),
        Sender(name: "loose", markJitter: 0.18, gapJitter: 0.25, limit: 0.05),
        Sender(name: "wide spacing", letterGap: 5.5, wordGap: 15, gapJitter: 0.25, limit: 0.03),
        Sender(name: "run together", letterGap: 2.3, wordGap: 5, gapJitter: 0.12, limit: 0.03),
        Sender(name: "short dahs", dah: 2.3, limit: 0.03),
        Sender(name: "long dahs (bug)", dah: 4.5, markJitter: 0.15, gapJitter: 0.2, limit: 0.03),
        Sender(name: "choppy", dah: 2.6, elementGap: 1.5, letterGap: 4, wordGap: 9, limit: 0.03),
        Sender(name: "heavy", dah: 3.4, elementGap: 0.7, letterGap: 2.6, wordGap: 6, limit: 0.03),
    ]

    static let chat = "GUD TO NOT HAVE SNOW FER CHRISTMAS THIS YEAR = AGE IS 83 YRS ES "
        + "BEEN HAM FER 73 YRS = WX HR IS CLOUDY ES COLD TEMP 41 = RIG IS FTX1 PWR 10W HW CPY? K"
    /// Nothing here can be guessed from context.
    static let groups = "XQJVK 7B4ZP LWMFO EITSH 39K6N UYDCG TMOAE VPZ1R HSIE5 QKFLB WN8JX DGUAV RYCTM ZOB2E"

    func receive(_ text: String, _ sender: Sender, wpm: Double, seed: UInt64) -> String {
        var random = Noise(state: seed)
        var timing = MorseTiming(hopSeconds: 0.004)
        var output = ""
        func key(_ down: Bool, _ dits: Double, _ jitter: Double) {
            let spread = min(2, max(-2, Double(random.gaussian()))) * jitter
            let hops = Int((dits * (1 + spread) * 1.2 / wpm / 0.004).rounded())
            for _ in 0..<max(1, hops) { output += timing.advance(down: down) }
        }
        for word in text.split(separator: " ") {
            for (position, character) in word.enumerated() {
                if position > 0 { key(false, sender.letterGap, sender.gapJitter) }
                for (index, element) in MorseCode.pattern(for: character)!.enumerated() {
                    if index > 0 { key(false, sender.elementGap, sender.gapJitter) }
                    key(true, element == "-" ? sender.dah : 1, sender.markJitter)
                }
            }
            key(false, sender.wordGap, sender.gapJitter)
        }
        key(false, 40, 0)
        return (output + timing.tentativeText).trimmingCharacters(in: .whitespaces)
    }

    /// Average error rate over many simulated operators, as (chat, random groups).
    func measure(_ sender: Sender) -> (chat: Double, groups: Double) {
        let runs = 3
        var result = (chat: 0.0, groups: 0.0)
        for seed in 1...UInt64(runs) {
            let wpm = [13.0, 18, 23, 28][Int(seed % 4)]
            result.chat += errorRate(Self.chat, receive(Self.chat, sender, wpm: wpm, seed: seed)) / Double(runs)
            result.groups += errorRate(Self.groups, receive(Self.groups, sender, wpm: wpm, seed: seed)) / Double(runs)
        }
        return result
    }

    @Test(arguments: senders)
    func copes(sender: Sender) {
        let result = measure(sender)
        print(String(format: "CER chat %5.1f%%  groups %5.1f%%  ", result.chat * 100, result.groups * 100) + sender.name)
        #expect(result.chat <= sender.limit)
        // Context must not override timing that is clear.
        if sender.name == "careful" { #expect(result.groups == 0) }
    }

    /// Keys Morse code written as dots and dashes. A number is the space before the next mark, in dits.
    func read(_ keying: String) -> String {
        var timing = MorseTiming(hopSeconds: 0.004), output = "", isMarkBefore = false
        func key(_ down: Bool, _ dits: Double) {
            for _ in 0..<Int((dits * 21).rounded()) { output += timing.advance(down: down) }
        }
        for part in keying.split(separator: " ") {
            if let space = Double(part) { key(false, space); isMarkBefore = false; continue }
            for mark in part {
                if isMarkBefore { key(false, 1) }
                key(true, mark == "-" ? 3 : 1)
                isMarkBefore = true
            }
        }
        key(false, 40)
        return (output + timing.tentativeText).trimmingCharacters(in: .whitespaces)
    }

    /// Letters from a keyer, with pauses for thought between them, as heard on the air at 12 WPM.
    @Test func copesWithHesitantSpacing() {
        let spaces = [2.6, 5.5, 3.2, 8, 4.4, 6.5, 2.4, 5], text = "HNY ES 73 = WA4JLQ DE KA3JVW K"
        var keying = "", count = 0
        for word in text.split(separator: " ") {
            for (index, letter) in word.enumerated() {
                if index > 0 { keying += " \(spaces[count % spaces.count]) "; count += 1 }
                keying += MorseCode.pattern(for: letter)!
            }
            keying += " 12 "
        }
        #expect(read(keying) == text)
    }

    /// V without its middle dit and Y without its only one.
    @Test func restoresDroppedDits() {
        #expect(read("-.. 3 . 7 .... 3 .- 3 . 3 .- 3 . 7 .- 7 -- 3 . 3 .-. 3 .-. 3 - 3 -- 7 -.-. 3 .... 3 .-. 3 .. 3 ... 3 - 3 -- 3 .- 3 ...")
            == "DE HAVE A MERRY CHRISTMAS")
    }

    /// Nothing says which call was meant, so only what was sent will do.
    @Test func neverRepairsCallsigns() {
        // KA3JVW without the first dit of the V that could be missed.
        #expect(!read("-.. 3 . 7 -.- 3 .- 3 ...-- 3 .--- 3 . 3 .- 3 .-- 7 -.- 3 .- 3 ...-- 3 .--- 3 . 3 .- 3 .-- 7 -.-").contains("KA3JVW"))
    }

    /// Spaces between letters are often as long as those between words, so only knowing the words helps.
    @Test func findsWordsDespiteUnevenSpacing() {
        let text = "WE DROVE UP TO SEE THE LEAVES ES STOPPED AT A LITTLE DINER FOR PANCAKES = THE KIDS LOVED IT"
        // The shortest of these gaps look like those inside a letter, so AT A may well be read as WA.
        let sender = Sender(name: "uneven", letterGap: 4.6, wordGap: 11, markJitter: 0.05, gapJitter: 0.35, limit: 0.04)
        for seed in 1...3 as ClosedRange<UInt64> {
            #expect(errorRate(text, receive(text, sender, wpm: 16, seed: seed)) <= sender.limit)
        }
    }
}
