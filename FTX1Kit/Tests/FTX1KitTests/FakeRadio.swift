import Darwin
import Foundation
import MorseKit

/// Answers CAT commands on a pseudo-terminal, so tests need no hardware.
final class FakeRadio: @unchecked Sendable {
    let path: String
    private let master: Int32
    private let lock = NSLock()
    private static let setup = NSLock()
    private var _transmit = "0"
    private var _log: [String] = []
    private let id: String
    private let ignoresPTT: Bool
    private var mode: String
    private let power: String
    private var memory = ""
    private var speed = "060"
    /// How much slower the keyer runs than its setting.
    private let slowness: Double
    /// The power meter keeps its reading until the radio is back in receive.
    private let meterSticks: Bool
    private var playingUntil = Date.distantPast
    private var wasOnAir = false
    private var _cutShort = false
    /// The radio was returned to receive before its keyer had finished.
    var cutShort: Bool { lock.withLock { _cutShort } }
    private var frequency = "007035000"
    private var breakIn: String
    private let ignoresBreakIn: Bool
    private var _sentSteadyCarrier = false
    /// `TX1` in a CW mode holds the key down. Whatever the keyer plays is then only heard in the sidetone.
    var sentSteadyCarrier: Bool { lock.withLock { _sentSteadyCarrier } }
    /// Other settings, by command.
    private var settings: [String: String]
    func setting(_ command: String) -> String? { lock.withLock { settings[command] } }
    var hasBreakIn: Bool { lock.withLock { breakIn == "1" } }
    /// A message goes on the air only with break-in on; otherwise it is just heard in the sidetone.
    private var isPlayingOnAir: Bool { Date() < playingUntil && breakIn == "1" }
    private var state: String { _transmit == "1" ? "1" : isPlayingOnAir ? "2" : "0" }

    var transmit: String { lock.withLock { state } }
    var log: [String] { lock.withLock { _log } }

    init(id: String = "0840", ignoresPTT: Bool = false, mode: String = "7", power: String = "120", slowness: Double = 1, meterSticks: Bool = false,
         breakIn: Bool = false, ignoresBreakIn: Bool = false, settings: [String: String] = [:]) {
        self.settings = ["MX": "0", "EX020114": "0", "EX020208": "0", "ST": "0", "FT": "0", "FB": "014250000",
                         "CF000": "00000", "CF001": "+0000", "PC": "2005", "SH0": "010"].merging(settings) { $1 }
        self.breakIn = breakIn ? "1" : "0"
        self.ignoresBreakIn = ignoresBreakIn
        self.meterSticks = meterSticks
        self.slowness = slowness
        self.mode = mode
        self.power = power
        self.id = id
        self.ignoresPTT = ignoresPTT
        // Tests run in parallel, and setting up several of these at once fails now and then.
        (master, path) = Self.setup.withLock {
            let master = posix_openpt(O_RDWR | O_NOCTTY)
            precondition(master >= 0 && grantpt(master) == 0 && unlockpt(master) == 0, "No pseudo-terminal: \(errno)")
            return (master, String(cString: ptsname(master)))
        }
        // A pty starts in cooked mode; hold it raw so nothing is echoed.
        var options = termios()
        tcgetattr(master, &options)
        cfmakeraw(&options)
        tcsetattr(master, TCSANOW, &options)
        Thread.detachNewThread { [self] in serve() }
    }

    private func serve() {
        var pending = ""
        var byte: UInt8 = 0
        while true {
            let count = read(master, &byte, 1)
            if count <= 0 { usleep(2000); continue }
            if byte != UInt8(ascii: ";") { pending.append(Character(UnicodeScalar(byte))); continue }
            let reply = lock.withLock { () -> String in
                _log.append(pending)
                switch pending {
                case "ID": return "ID\(id);"
                case "FA": return "SM0123;FA\(frequency);" // Preceded by an unsolicited report.
                case "SM0": return "SM0095;"
                case "MD0": return "MD0\(mode);"
                case "KP": return "KP35;"
                case "TX": return "TX\(state);"
                case "TX0":
                    if Date() < playingUntil { _cutShort = true }
                    playingUntil = .distantPast
                    wasOnAir = false
                    _transmit = "0"; return ""
                case "TX1":
                    if !ignoresPTT { _transmit = "1"; if mode == "3" || mode == "7" { _sentSteadyCarrier = true } }
                    return ""
                case "BI": return "BI\(breakIn);"
                case "BI0", "BI1": if !ignoresBreakIn { breakIn = String(pending.last!) }; return ""
                case "XX": return ""
                case "KS": return "KS\(speed);"
                case "EX020203": return "EX02020305;" // 5 steps above 2.5, as the real radio answers.
                case "RM6": return "RM6051000;"
                case "RI0": return "RI01000000;"
                case "RM5": return "RM5\(_transmit == "1" || isPlayingOnAir || (meterSticks && wasOnAir) ? power : "000")000;"
                case "KM3": return memory.isEmpty ? "KM;" : "KM3\(memory)};" // The radio adds an end mark.
                case "KY03":
                    let seconds = (MorseCode.length(of: memory) - 3) * 1.2 / Double(speed)! * slowness
                    playingUntil = Date().addingTimeInterval(seconds)
                    wasOnAir = breakIn == "1"
                    return ""
                case "KY00":
                    if Date() < playingUntil { _cutShort = true }
                    playingUntil = .distantPast
                    return ""
                case _ where settings[pending] != nil: return pending + settings[pending]! + ";"
                case _ where ["MX", "EX020114", "EX020208"].contains(String(pending.dropLast())):
                    settings[String(pending.dropLast())] = String(pending.last!); return ""
                case _ where pending.hasPrefix("SH0") && pending.count == 6:
                    settings["SH0"] = String(pending.dropFirst(3)); return ""
                case _ where pending.hasPrefix("KM3"): memory = String(pending.dropFirst(3).prefix(49)); return "" // As the real radio does.
                case _ where pending.hasPrefix("KS") && pending.count == 5:
                    speed = String(pending.dropFirst(2)); return ""
                case _ where pending.hasPrefix("MD0") && pending.count == 4:
                    mode = String(pending.dropFirst(3)); return ""
                case _ where pending.hasPrefix("FA") && pending.count == 11:
                    frequency = String(pending.dropFirst(2)); return ""
                default: return "?;"
                }
            }
            pending = ""
            _ = reply.withCString { write(master, $0, strlen($0)) }
        }
    }
}
