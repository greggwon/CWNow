import Darwin
import Foundation
import Testing
@testable import FTX1Kit

/// Plays the part of a radio as its CAT manual describes it.
private final class SimulatedRadio: @unchecked Sendable {
    let path: String
    private let master: Int32
    private let lock = NSLock()
    private let model: RadioModel
    private let identity: String
    private var values: [String: String]
    private var until = Date.distantPast
    private var _sent: [String] = [], _log: [String] = []
    /// Texts keyed on the air.
    var sent: [String] { lock.withLock { _sent } }
    var log: [String] { lock.withLock { _log } }
    var isSending: Bool { lock.withLock { Date() < until } }
    var allValues: [String: String] { lock.withLock { values } }
    func value(_ key: String) -> String? { lock.withLock { values[key] } }

    init(_ model: RadioModel, identity: String? = nil) {
        self.model = model
        self.identity = identity ?? model.ids.sorted().first ?? ""
        values = ["FA": "007030000", "MD0": "3", "MD": "3", "OM0": "3", "BI": "0", "VX": "0", "KS": "018", "KP": "40",
                  "freq": "0000030700", "mode": "03", "speed": "0085", "bk": "00", "1A03": "09", "1A02": "09", "NA0": "1",
                  "BW": "0050", "FW": "0500", "SH0": "10", "SL0": model == .ts990s ? "08" : "10"]
        // These answer with a digit more. The FT-891 is said to do so too, against its manual.
        if [.ft710, .ftdx10, .ftdx101, .ft891].contains(model) { values["SH0"] = "010" }
        if model == .ftdx3000 { values["FA"] = "07030000" }
        if case .kenwood = model.language { values["FA"] = "00007030000" }
        master = posix_openpt(O_RDWR | O_NOCTTY)
        precondition(master >= 0 && grantpt(master) == 0 && unlockpt(master) == 0)
        path = String(cString: ptsname(master))
        var options = termios()
        tcgetattr(master, &options)
        cfmakeraw(&options)
        tcsetattr(master, TCSANOW, &options)
        Thread.detachNewThread { [self] in serve() }
    }

    private func serve() {
        var pending: [UInt8] = [], byte: UInt8 = 0
        while true {
            if read(master, &byte, 1) <= 0 { usleep(2000); continue }
            var reply: [UInt8] = []
            if case .icom(let address, _, _, _) = model.language {
                pending.append(byte)
                guard byte == 0xFD else { continue }
                let body = pending.dropFirst(4).dropLast()
                reply = pending // The one-wire bus echoes everything.
                if let answer = lock.withLock({ icom(Array(body)) }) { reply += [0xFE, 0xFE, 0xE0, UInt8(identity, radix: 16) ?? address] + answer + [0xFD] }
            } else {
                guard byte == UInt8(ascii: ";") else { pending.append(byte); continue }
                reply = Array(lock.withLock { text(String(decoding: pending, as: UTF8.self)) }.utf8)
            }
            pending = []
            _ = reply.withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
        }
    }

    private func key(_ text: String) {
        _sent.append(text)
        until = Date().addingTimeInterval(0.25)
    }

    private func icom(_ body: [UInt8]) -> [UInt8]? {
        let hex = body.map { String(format: "%02X", $0) }.joined()
        _log.append(hex)
        func bytes(_ key: String) -> [UInt8] {
            let digits = Array(values[key]!)
            return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! }
        }
        switch hex {
        case "1900": return body + [UInt8(identity, radix: 16) ?? { if case .icom(let address, _, _, _) = model.language { address } else { 0 } }()]
        case "03": return body + bytes("freq")
        case "04": return body + bytes("mode") + [1]
        case "140C": return body + bytes("speed")
        case "1647": return body + bytes("bk")
        case "1C00": return body + [Date() < until ? 1 : 0]
        case "1A03" where model != .ic7200 && !model.name.hasPrefix("Xiegu"): return body + bytes(hex)
        case "1A02" where model == .ic7200: return body + bytes(hex)
        case _ where hex.hasPrefix("1A0") && body.count == 3 && values[String(hex.prefix(4))] != nil: values[String(hex.prefix(4))] = String(hex.suffix(2))
        case "17FF", "1C0000": until = .distantPast
        case _ where hex.hasPrefix("1C00"): return [0xFA]
        case _ where hex.hasPrefix("05"): values["freq"] = String(hex.dropFirst(2))
        case _ where hex.hasPrefix("06"): values["mode"] = String(hex.dropFirst(2))
        case _ where hex.hasPrefix("140C"): values["speed"] = String(hex.dropFirst(4))
        case _ where hex.hasPrefix("1647"): values["bk"] = String(hex.dropFirst(4))
        case _ where hex.hasPrefix("17") && values["bk"] != "00": key(String(decoding: body.dropFirst(), as: UTF8.self))
        default: return [0xFA]
        }
        return [0xFB]
    }

    private func text(_ command: String) -> String {
        _log.append(command)
        if let value = values[command] { return command + value + ";" }
        switch command {
        case "ID": return "ID\(identity);"
        case "TX": return Date() < until ? "TX2;" : "TX0;"
        case "TQ": return Date() < until ? "TQ1;" : "TQ0;"
        case "IF": return "IF" + String(repeating: "0", count: 26) + (Date() < until ? "1" : "0") + "300000000;"
        // Without a stop command, a message plays to its end.
        case "TX0" where !model.canStopAtOnce: return ""
        case "TX0", "KY00", "KY0", "RX", "KY " + String(repeating: " ", count: 24): until = .distantPast; return ""
        case _ where command.hasPrefix("KM") && command.count > 3: values[String(command.prefix(3))] = String(command.dropFirst(3)); return ""
        case _ where command.hasPrefix("KY "): key(command.dropFirst(3).trimmingCharacters(in: .whitespaces)); return ""
        case _ where command.hasPrefix("KY"):
            // Two digits on the FT-710; one on the others, where 6 to A are the text memories.
            let slot = command.count == 4 ? Int(command.suffix(1))! : Int(command.suffix(1), radix: 16)! - 5
            guard values["BI"] == "1", let stored = values["KM\(slot)"] else { return "?;" }
            key(String(stored.dropLast())); return ""
        default:
            for name in ["FA", "MD0", "MD", "OM0", "BI", "VX", "KS", "NA0", "SH0", "SL0", "FW", "BW"] where command.hasPrefix(name) && command.count > name.count {
                values[name] = String(command.dropFirst(name.count)); return ""
            }
            return "?;"
        }
    }
}

@Suite struct CATRadioTests {
    static let textModels = RadioModel.allCases.filter { $0 != .ftx1 && $0.canSendText }

    @Test(arguments: RadioModel.allCases.filter { $0 != .ftx1 })
    func tunesAndReads(model: RadioModel) async throws {
        let simulated = SimulatedRadio(model)
        let radio = CATRadio(model: model, portPath: simulated.path, audioDeviceUID: nil)
        try await radio.connect()
        #expect(try await radio.frequency() == 7_030_000)
        #expect(try await radio.mode() == .cwU)
        try await radio.tune(to: 14_023_500, mode: .cwL)
        #expect(try await radio.frequency() == 14_023_500)
        #expect(try await radio.mode() == .cwL)
        await radio.disconnect()
    }

    @Test(arguments: RadioModel.allCases.filter { $0 != .ftx1 })
    func setsTheFilterWidth(model: RadioModel) async throws {
        let simulated = SimulatedRadio(model)
        let radio = CATRadio(model: model, portPath: simulated.path, audioDeviceUID: nil)
        try await radio.connect()
        guard let filters = model.cwFilters else {
            #expect(try await radio.cwFilterWidth() == nil)
            await #expect(throws: FTX1Error.self) { try await radio.setCWFilterWidth(500) }
            await radio.disconnect()
            return
        }
        #expect(try await radio.cwFilterWidth() == 500)
        for width in [filters.narrow, filters.wide, filters.medium] {
            try await radio.setCWFilterWidth(width)
            #expect(try await radio.cwFilterWidth() == width)
        }
        try await radio.setCWFilterWidth(filters.narrow)
        // What the manuals give for 250 Hz, or 300 Hz on the TS-480.
        let (key, value): (String, String) = switch model {
        case .ft710, .ftdx10, .ftdx101: ("SH0", "005")
        case .ft891: ("SH0", "105")
        case .ft991a, .ft991, .ftdx3000: ("SH0", "05")
        case .ts890s, .ts990s: ("SL0", "05")
        case .ts590s, .ts590sg: ("FW", "0250")
        case .ts480: ("FW", "0300")
        case .elecraftK3, .elecraftK4, .elecraftKX2: ("BW", "0025")
        case .ic7200: ("1A02", "04")
        default: ("1A03", "04")
        }
        #expect(simulated.value(key) == value)
        // The same numbers mean other widths in SSB.
        try await radio.tune(to: 7_200_000, mode: .lsb)
        #expect(try await radio.cwFilterWidth() == nil)
        await #expect(throws: FTX1Error.self) { try await radio.setCWFilterWidth(filters.medium) }
        #expect(simulated.value(key) == value)
        await radio.disconnect()
    }

    @Test(arguments: RadioModel.allCases)
    func checksWithoutChangingAnything(model: RadioModel) async throws {
        let simulated = SimulatedRadio(model)
        let before = simulated.allValues
        let report = await RadioCheck.run(model: model, port: simulated.path, baud: model.usualBaud)
        #expect(!report.contains("nothing more was asked") && !report.contains("not opened"))
        #expect(report.split(separator: "\n").count == 3 + RadioCheck.questions(for: model).count)
        #expect(simulated.allValues == before && simulated.sent.isEmpty && !simulated.isSending)
        // On all but Yaesu radios these transmit.
        if case .yaesu = model.language {} else { #expect(!simulated.log.contains { $0.hasPrefix("TX") }) }
    }

    @Test func checkStopsAtAnotherRadio() async throws {
        let simulated = SimulatedRadio(.ft991)
        let report = await RadioCheck.run(model: .ft991a, port: simulated.path, baud: 38400)
        #expect(report.contains("of the Yaesu FT-991, so nothing more was asked"))
        #expect(simulated.log == ["ID"])
        let icom = SimulatedRadio(.ic7300, identity: "98")
        #expect(await RadioCheck.run(model: .ic7300, port: icom.path, baud: 19200).contains("not the address"))
    }

    @Test(arguments: textModels)
    func sendsTextWithoutHoldingTheKeyDown(model: RadioModel) async throws {
        let simulated = SimulatedRadio(model)
        let radio = CATRadio(model: model, portPath: simulated.path, audioDeviceUID: nil, allowsTransmit: true)
        try await radio.connect()
        try await radio.sendCW("TEST DE N0CALL", wordsPerMinute: 48, memory: 3, onAudit: { _ in }, onReading: { _ in })
        #expect(simulated.sent.joined(separator: " ") == "TEST DE N0CALL")
        // The speed is put back.
        #expect(simulated.value("KS") == "018" && simulated.value("speed") == "0085")
        // Nothing that turns the transmitter on, which in CW may be a steady carrier.
        for command in simulated.log { #expect(!["TX", "TX1", "TX2", "MX1", "TQ1", "1C0001"].contains(command) || command == "TX") }
        await radio.disconnect()
    }

    @Test(arguments: [RadioModel.ft710, .ft991a, .ic7300, .ts590sg, .ts480, .elecraftK3])
    func stopsWhenCancelled(model: RadioModel) async throws {
        let simulated = SimulatedRadio(model)
        let radio = CATRadio(model: model, portPath: simulated.path, audioDeviceUID: nil, allowsTransmit: true)
        try await radio.connect()
        let text = String(repeating: "CQ TEST DE N0CALL ", count: 12)
        let sending = Task { try await radio.sendCW(text, wordsPerMinute: 25, memory: 3, onAudit: { _ in }, onReading: { _ in }) }
        while simulated.sent.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        sending.cancel()
        await #expect(throws: CancellationError.self) { try await sending.value }
        let count = simulated.sent.count
        #expect(!simulated.isSending || !model.canStopAtOnce)
        try await Task.sleep(for: .milliseconds(300))
        #expect(simulated.sent.count == count)
        await radio.disconnect()
    }

    @Test func refusesToTransmitUnlessAllowed() async throws {
        let simulated = SimulatedRadio(.ft991a)
        let radio = CATRadio(model: .ft991a, portPath: simulated.path, audioDeviceUID: nil)
        try await radio.connect()
        await #expect(throws: FTX1Error.transmitNotAllowed("Yaesu FT-991A")) {
            try await radio.sendCW("TEST", wordsPerMinute: 20, memory: 3, onAudit: { _ in }, onReading: { _ in })
        }
        #expect(simulated.sent.isEmpty)
        await radio.disconnect()
    }

    @Test(arguments: [(RadioModel.ft991a, "0650"), (.ic7300, "98"), (.ts590s, "020")])
    func refusesAnotherRadio(model: RadioModel, identity: String) async {
        let simulated = SimulatedRadio(model, identity: identity)
        let radio = CATRadio(model: model, portPath: simulated.path, audioDeviceUID: nil, allowsTransmit: true)
        await #expect(throws: (any Error).self) { try await radio.connect() }
    }

    @Test func writesDecimalDigits() {
        #expect(CATRadio.toBCD(14_250_000, bytes: 5) == [0x00, 0x14, 0x25, 0x00, 0x00])
        #expect(CATRadio.fromBCD([0x00, 0x14, 0x25, 0x00, 0x00]) == 14_250_000)
        #expect(CATRadio.frame([0x17, 0x43, 0x51], to: 0x94) == [0xFE, 0xFE, 0x94, 0xE0, 0x17, 0x43, 0x51, 0xFD])
    }
}
