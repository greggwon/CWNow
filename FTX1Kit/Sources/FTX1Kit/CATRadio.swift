import Foundation
import MorseKit

/// Any radio but the FTX-1, controlled as its manufacturer documents. None of this has been tried
/// on a real radio, so it cannot transmit unless `allowsTransmit` is set.
///
/// It never uses a command that turns the transmitter on: in CW that may hold the key down.
/// Text goes to the radio's own keyer, in short pieces, so that little is left to send if the app dies.
public actor CATRadio: Transceiver {
    public nonisolated let model: RadioModel
    private let path: String
    private let baud: Int
    private let audioUID: String?
    private let allowsTransmit: Bool
    private var link: SerialLink?
    private var receiver: ReceiveAudio?
    private var transmitting = false
    private var audited = false
    /// How often in a row the radio did not tell its filter width.
    private var filterFailures = 0

    public init(model: RadioModel, portPath: String, baud: Int? = nil, audioDeviceUID: String?, allowsTransmit: Bool = false) {
        self.model = model
        path = portPath
        self.baud = baud ?? model.usualBaud
        audioUID = audioDeviceUID
        self.allowsTransmit = allowsTransmit
    }

    public func connect() async throws {
        guard link == nil else { return }
        let new = try SerialLink(path: path, baud: baud, raisesRTS: model.raisesRTS)
        link = new
        do {
            if case .icom(let address, _, _, _) = model.language {
                // Its CI-V address is all an Icom radio tells about itself.
                let answer = try await civ([0x19, 0x00])
                guard answer.last == address else { throw FTX1Error.wrongModel(expected: model.name) }
            } else {
                let id = try await ask("ID")
                guard model.ids.contains(id) else { throw FTX1Error.wrongModel(expected: model.name) }
            }
        } catch {
            new.close()
            link = nil
            throw error
        }
    }

    public func disconnect() {
        receiver?.stop()
        receiver = nil
        if transmitting { stopSending() }
        link?.close()
        link = nil
        audited = false
        filterFailures = 0
    }

    // MARK: Frequency and mode

    public func frequency() async throws -> Int {
        if case .icom = model.language {
            let digits = try await civ([0x03])
            guard digits.count == 5, let hertz = Self.fromBCD(digits.reversed()) else { throw unexpected("frequency", digits) }
            return hertz
        }
        let reply = try await ask("FA")
        guard let hertz = Int(reply) else { throw FTX1Error.unexpectedReply(command: "FA;", reply: reply) }
        return hertz
    }

    public func mode() async throws -> FTX1Mode {
        switch model.language {
        case .icom:
            let answer = try await civ([0x04])
            let modes: [UInt8: FTX1Mode] = [0: .lsb, 1: .usb, 2: .am, 3: .cwU, 4: .rttyL, 5: .fm, 7: .cwL, 8: .rttyU, 0x12: .psk, 0x13: .psk]
            guard let code = answer.first, let mode = modes[code] else { throw unexpected("mode", answer) }
            return mode
        case .yaesu:
            let reply = try await ask("MD0")
            guard let code = reply.first, let mode = FTX1Mode(rawValue: code) else { throw FTX1Error.unexpectedReply(command: "MD0;", reply: reply) }
            return mode
        case .kenwood(_, _, _, let command):
            let reply = try await ask(command)
            guard let code = reply.first, let mode = Self.kenwoodModes[code] else {
                throw FTX1Error.unexpectedReply(command: command + ";", reply: reply)
            }
            return mode
        }
    }

    private static let kenwoodModes: [Character: FTX1Mode] =
        ["1": .lsb, "2": .usb, "3": .cwU, "4": .fm, "5": .am, "6": .rttyL, "7": .cwL, "9": .rttyU]

    public func tune(to hertz: Int, mode: FTX1Mode?) async throws {
        guard !transmitting else { throw FTX1Error.alreadyTransmitting }
        guard hertz > 0, hertz < 1_000_000_000 else { throw FTX1Error.rejected(command: "\(hertz) Hz") }
        switch model.language {
        case .icom:
            try await civSet([0x05] + Self.toBCD(hertz, bytes: 5).reversed())
            let codes: [FTX1Mode: UInt8] = [.lsb: 0, .usb: 1, .am: 2, .cwU: 3, .rttyL: 4, .fm: 5, .cwL: 7, .rttyU: 8]
            if let mode, let code = codes[mode] { try await civSet([0x06, code]) }
        case .yaesu(let digits, _):
            try await set(String(format: "FA%0\(digits)d", hertz))
            if let mode { try await set("MD0\(mode.rawValue)") }
        case .kenwood(_, _, _, let command):
            try await set(String(format: "FA%011d", hertz))
            if let mode, let code = Self.kenwoodModes.first(where: { $0.value == mode })?.key { try await set(command + String(code)) }
        }
    }

    public func cwPitch() async throws -> Int {
        // The decoder looks 250 Hz to either side, so a usual pitch will do where the setting cannot be read.
        switch model.language {
        case .yaesu:
            if let step = Int((try? await ask("KP")) ?? ""), (0...75).contains(step) { return 300 + step * 10 }
        case .icom, .kenwood: break
        }
        return 650
    }

    public func signalStrength() async throws -> Double? {
        guard !transmitting else { return nil }
        switch model.language {
        case .yaesu: return Int(try await ask("SM0")).map(SMeter.yaesu)
        case .icom: return Self.fromBCD(try await civ([0x15, 0x02])).map(SMeter.icom)
        case .kenwood: return nil // Each model has a scale of its own.
        }
    }

    // MARK: Filter

    public func cwFilterWidth() async throws -> Int? {
        // A radio that does not know the command is not asked for ever: waiting for no answer takes time.
        guard let command = model.cwFilterCommand, !transmitting, filterFailures < 3, try await mode().isCW else { return nil }
        do {
            let width = try await filterWidth(command)
            filterFailures = 0
            return width
        } catch {
            filterFailures += 1
            throw error
        }
    }

    private func filterWidth(_ command: CWFilterCommand) async throws -> Int? {
        func width(at index: Int?, of widths: [Int]) -> Int? { index.flatMap { widths.indices.contains($0) ? widths[$0] : nil } }
        switch command {
        case .yaesu(let widths, let hasNarrow):
            // Some send a digit before the two that count.
            let code = Int(try await ask("SH0").suffix(2))
            if code == 0, hasNarrow { return try await ask("NA0") == "1" ? 500 : 2400 }
            return width(at: code.map { $0 - 1 }, of: widths)
        case .kenwoodList(let command, let widths): return width(at: Int(try await ask(command)), of: widths)
        case .kenwoodHertz: return Int(try await ask("FW"))
        case .elecraft: return Int(try await ask("BW")).map { $0 * 10 }
        case .icom(let sub): return width(at: Self.fromBCD(try await civ([0x1A, sub])), of: CWFilterCommand.icomWidths)
        }
    }

    public func setCWFilterWidth(_ hertz: Int) async throws {
        guard !transmitting else { throw FTX1Error.alreadyTransmitting }
        let unknown = FTX1Error.rejected(command: "\(hertz) Hz")
        guard let command = model.cwFilterCommand, try await mode().isCW else { throw unknown }
        func index(in widths: [Int]) throws -> Int {
            guard let index = widths.firstIndex(of: hertz) else { throw unknown }
            return index
        }
        switch command {
        case .yaesu(let widths, let hasNarrow):
            let code = String(format: "%02d", try index(in: widths) + 1)
            if hasNarrow { try await set(hertz <= 500 ? "NA01" : "NA00") }
            // In the form in which the radio gives it. Where the FT-891 has a digit more, it turns the width on.
            let extra = try await ask("SH0").count == 3 ? (model == .ft891 ? "1" : "0") : ""
            try await set("SH0" + extra + code)
        case .kenwoodList(let command, let widths): try await set(command + String(format: "%02d", try index(in: widths)))
        case .kenwoodHertz(let widths):
            _ = try index(in: widths)
            try await set(String(format: "FW%04d", hertz))
        case .elecraft: try await set(String(format: "BW%04d", hertz / 10))
        case .icom(let sub): try await civSet([0x1A, sub] + Self.toBCD(try index(in: CWFilterCommand.icomWidths), bytes: 1))
        }
        guard try await filterWidth(command) == hertz else { throw FTX1Error.filterNotConfirmed }
        filterFailures = 0
    }

    public func startReceiving(channel: AudioChannel) async throws -> AsyncStream<AudioChunk> {
        guard let audioUID else { throw FTX1Error.codecNotFound }
        try await ReceiveAudio.requestAccess()
        receiver?.stop()
        let new = try ReceiveAudio(deviceUID: audioUID, channel: channel)
        receiver = new
        return new.stream
    }

    /// Other programs may ask, but not change anything: only the FTX-1's commands are known well enough
    /// to tell which are safe.
    public func relay(_ command: String) async throws -> String {
        guard !transmitting, ["FA", "MD0", "MD", "ID"].contains(command) else { return "?;" }
        if case .icom = model.language { return "?;" }
        return command + (try await ask(command)) + ";"
    }

    // MARK: Morse code

    public func sendCW(_ text: String, wordsPerMinute: Double?, memory: Int,
                       onAudit: @escaping @Sendable (TransmitAudit) -> Void,
                       onReading: @escaping @Sendable (TransmitReading) -> Void) async throws {
        guard model.canSendText else { throw FTX1Error.cannotSendText(model.name) }
        guard allowsTransmit else { throw FTX1Error.transmitNotAllowed(model.name) }
        guard !transmitting else { throw FTX1Error.alreadyTransmitting }
        // Characters with a special meaning to some radio's keyer are left out of what may be sent.
        let parts = try FTX1.messageParts(text, longest: longestPart)
        transmitting = true
        defer { transmitting = false }
        guard try await mode().isCW else { throw FTX1Error.notInCWMode }
        try await turnOnBreakIn(onAudit)

        let range = speedRange
        let speed = Int(min(max(wordsPerMinute ?? 20, Double(range.lowerBound)), Double(range.upperBound)).rounded())
        let earlier = try await speedSetting()
        try await setSpeed(speed)
        do {
            for part in parts {
                try Task.checkCancellation()
                let duration = MorseCode.length(of: part) * 1.2 / Double(speed)
                try await play(part, memory: memory)
                try await Task.sleep(for: .seconds(max(0.1, duration - 0.1)))
                try await waitForReceive(limit: duration * 0.5 + 3)
            }
        } catch {
            stopSending()
            try? await restoreSpeed(earlier)
            throw error
        }
        try? await restoreSpeed(earlier)
    }

    private var longestPart: Int {
        switch model.language {
        case .yaesu(_, let hasStop): hasStop ? FTX1.keyerMemoryLength : 8
        case .icom: 30
        case .kenwood: 24
        }
    }

    private var speedRange: ClosedRange<Int> {
        switch model.language {
        case .yaesu: 4...60
        case .icom(_, _, let slowest, let fastest): slowest...fastest
        case .kenwood: 10...50 // What all of them can do.
        }
    }

    private func turnOnBreakIn(_ onAudit: (TransmitAudit) -> Void) async throws {
        var audit = TransmitAudit()
        switch model.language {
        case .icom:
            if try await civ([0x16, 0x47]).last == 0 {
                try await civSet([0x16, 0x47, 0x01])
                guard try await civ([0x16, 0x47]).last != 0 else { throw FTX1Error.settingNotConfirmed("BK-IN") }
                audit.corrected.append("BK-IN on (was off)")
            }
        case .yaesu:
            try await turnOn("BI", &audit)
        case .kenwood(_, _, let command, _):
            if let command { try await turnOn(command, &audit) } else { audit.warnings.append("Check that break-in is on") }
        }
        if !audited { onAudit(audit) }
        audited = true
    }

    private func turnOn(_ command: String, _ audit: inout TransmitAudit) async throws {
        guard try await ask(command) == "0" else { return }
        try await set(command + "1")
        guard try await ask(command) != "0" else { throw FTX1Error.settingNotConfirmed("BK-IN") }
        audit.corrected.append("BK-IN on (was off)")
    }

    private func setSpeed(_ speed: Int) async throws {
        if case .icom(_, _, let slowest, let fastest) = model.language {
            let value = Int((Double(speed - slowest) * 255 / Double(fastest - slowest)).rounded())
            try await civSet([0x14, 0x0C] + Self.toBCD(value, bytes: 2))
        } else {
            try await set(String(format: "KS%03d", speed))
        }
    }

    /// The keyer speed as the radio puts it.
    private func speedSetting() async throws -> [UInt8] {
        if case .icom = model.language { return try await civ([0x14, 0x0C]) }
        return Array(try await ask("KS").utf8)
    }

    private func restoreSpeed(_ setting: [UInt8]) async throws {
        if case .icom = model.language { return try await civSet([0x14, 0x0C] + setting) }
        try await set("KS" + String(decoding: setting, as: UTF8.self))
    }

    private func play(_ part: String, memory: Int) async throws {
        switch model.language {
        case .icom:
            try await civSet([0x17] + Array(part.utf8))
        case .yaesu(_, let hasStop):
            try await set("KM\(memory)\(part)}")
            let stored = try await ask("KM\(memory)")
            guard stored.trimmingCharacters(in: ["}", " "]) == part else { throw FTX1Error.messageNotStored }
            // One digit: 1 to 5 play what was keyed with a paddle, 6 to A the text memories.
            try await set(hasStop ? "KY0\(memory)" : "KY" + String(memory + 5, radix: 16, uppercase: true))
        case .kenwood(_, let padded, _, _):
            let text = padded ? part.padding(toLength: 24, withPad: " ", startingAt: 0) : part
            try await set("KY " + text)
        }
    }

    private func waitForReceive(limit: Double) async throws {
        let end = Date().addingTimeInterval(limit)
        var quiet = 0
        // With full break-in the radio returns to receive between letters, so it has to stay there.
        while quiet < 5 {
            guard Date() < end else { throw FTX1Error.pttNotConfirmed }
            quiet = try await isTransmitting() ? 0 : quiet + 1
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    private func isTransmitting() async throws -> Bool {
        switch model.language {
        case .icom: return try await civ([0x1C, 0x00]).last != 0
        case .yaesu: return try await ask("TX") != "0"
        case .kenwood:
            if [.elecraftK3, .elecraftK4, .elecraftKX2, .qmx].contains(model) { return try await ask("TQ") != "0" }
            // Character 29 of the answer, counting the two of IF.
            let status = Array(try await ask("IF"))
            guard status.count > 26 else { throw FTX1Error.unexpectedReply(command: "IF;", reply: String(status)) }
            return status[26] != "0"
        }
    }

    /// Ends the message, where the radio has a command for that. Does not wait for anything.
    private func stopSending() {
        guard let link else { return }
        switch model.language {
        case .icom(let address, _, _, _):
            for command in [[0x17, 0xFF], [0x1C, 0x00, 0x00]] as [[UInt8]] { link.write(Self.frame(command, to: address)) }
        case .yaesu(_, let hasStop): link.write(Array((hasStop ? "KY00;TX0;" : "TX0;").utf8))
        case .kenwood(let stop, _, _, _): link.write(Array((stop + ";" + (stop == "RX" ? "" : "RX;")).utf8))
        }
    }

    // MARK: Commands in text

    private func ask(_ command: String) async throws -> String {
        guard let link else { throw FTX1Error.notConnected }
        let answer = try await link.exchange(Array((command + ";").utf8), end: UInt8(ascii: ";")) { frame in
            let text = String(decoding: frame, as: UTF8.self)
            if ["?", "E", "O"].contains(text) { throw FTX1Error.rejected(command: command + ";") }
            return text.hasPrefix(command) ? text : nil
        }
        return String(answer.dropFirst(command.count))
    }

    /// These radios say nothing if a command was accepted, so ask for something after it.
    private func set(_ command: String) async throws {
        guard let link else { throw FTX1Error.notConnected }
        _ = try await link.exchange(Array((command + ";ID;").utf8), end: UInt8(ascii: ";")) { frame in
            let text = String(decoding: frame, as: UTF8.self)
            if ["?", "E", "O"].contains(text) { throw FTX1Error.rejected(command: command + ";") }
            return text.hasPrefix("ID") ? text : nil
        }
    }

    // MARK: CI-V

    static func frame(_ command: [UInt8], to address: UInt8) -> [UInt8] { [0xFE, 0xFE, address, 0xE0] + command + [0xFD] }

    /// Asks an Icom radio something and returns the data that follows the command in its answer.
    private func civ(_ command: [UInt8]) async throws -> [UInt8] {
        try await civ(command) { body in body.starts(with: command) ? Array(body.dropFirst(command.count)) : nil }
    }

    private func civSet(_ command: [UInt8]) async throws {
        _ = try await civ(command) { $0 == [0xFB] ? [] : nil }
    }

    private func civ(_ command: [UInt8], _ accept: @escaping @Sendable ([UInt8]) -> [UInt8]?) async throws -> [UInt8] {
        guard let link, case .icom(let address, _, _, _) = model.language else { throw FTX1Error.notConnected }
        return try await link.exchange(Self.frame(command, to: address), end: 0xFD) { frame in
            // The radio may repeat what it was sent, and report changes to everybody (address 0).
            guard let start = frame.lastIndex(of: 0xFE), frame.count > start + 3,
                  frame[start + 1] == 0xE0, frame[start + 2] == address else { return nil }
            let body = Array(frame[(start + 3)...])
            if body == [0xFA] { throw FTX1Error.rejected(command: command.map { String(format: "%02X", $0) }.joined(separator: " ")) }
            return accept(body)
        }
    }

    private func unexpected(_ what: String, _ bytes: [UInt8]) -> FTX1Error {
        .unexpectedReply(command: what, reply: bytes.map { String(format: "%02X", $0) }.joined(separator: " "))
    }

    /// Two decimal digits to a byte, highest first.
    static func toBCD(_ value: Int, bytes: Int) -> [UInt8] {
        var value = value, result: [UInt8] = []
        for _ in 0..<bytes {
            result.append(UInt8(value % 10 + (value / 10 % 10) << 4))
            value /= 100
        }
        return result.reversed()
    }

    static func fromBCD(_ bytes: [UInt8]) -> Int? {
        bytes.reduce(Int?.some(0)) { total, byte in
            guard let total, byte >> 4 < 10, byte & 15 < 10 else { return nil }
            return total * 100 + Int(byte >> 4) * 10 + Int(byte & 15)
        }
    }
}

/// Sends commands and waits for their answers, one at a time.
final class SerialLink: @unchecked Sendable {
    private let queue = DispatchQueue(label: "FTX1Kit.link", qos: .userInitiated)
    private var port: SerialPort?
    private let timeout = 0.5

    init(path: String, baud: Int, raisesRTS: Bool) throws {
        let port = try SerialPort(path: path, baud: baud)
        port.setLines(rts: raisesRTS, dtr: false)
        self.port = port
    }

    /// - Parameter accept: the answer in a frame, nil if it is about something else, or an error if it is a refusal.
    func exchange<T: Sendable>(_ bytes: [UInt8], end: UInt8, accept: @escaping @Sendable ([UInt8]) throws -> T?) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result {
                    guard let port else { throw FTX1Error.notConnected }
                    port.discardInput()
                    try port.write(bytes)
                    var received: [UInt8] = []
                    let deadline = Date().addingTimeInterval(timeout)
                    while true {
                        while let index = received.firstIndex(of: end) {
                            let frame = Array(received[..<index])
                            received.removeSubrange(...index)
                            if let answer = try accept(frame) { return answer }
                        }
                        let left = deadline.timeIntervalSinceNow
                        guard left > 0 else {
                            throw FTX1Error.timeout(command: end == 0xFD ? "CI-V" : String(decoding: bytes, as: UTF8.self))
                        }
                        received += try port.read(timeoutMilliseconds: Int(left * 1000) + 1)
                    }
                })
            }
        }
    }

    func write(_ bytes: [UInt8]) { queue.sync { try? port?.write(bytes) } }

    func close() {
        queue.sync {
            port?.drain()
            port?.close()
            port = nil
        }
    }
}
