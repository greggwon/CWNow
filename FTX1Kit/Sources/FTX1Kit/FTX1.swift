import Foundation
import MorseKit

/// A Yaesu FTX-1 connected by USB: CAT control, PTT, and audio in and out.
///
///     let radio = try FTX1()
///     try await radio.connect()
///     for await chunk in try await radio.startReceiving() { decode(chunk.samples) }
///
/// Call `disconnect()` before the app exits. If the process is killed while
/// transmitting, only the radio's own TX TIME OUT TIMER ends the transmission.
public actor FTX1 {
    public nonisolated let device: FTX1Device
    /// Longest continuous transmission before the library forces receive.
    public nonisolated let transmitLimit: TimeInterval
    /// Called on a background queue when `transmitLimit` ends a transmission.
    private let onTransmitLimit: @Sendable () -> Void
    private let baud: Int

    private var cat: CATConnection?
    private var receiver: ReceiveAudio?
    private var transmitting = false
    /// What the check before the first message on this connection found. Nil until then.
    public private(set) var transmitAudit: TransmitAudit?

    /// - Parameters:
    ///   - device: the radio to use, or nil for the first one found.
    ///   - baud: must match the radio's CAT-1 RATE menu; 38400 is the factory default.
    public init(device: FTX1Device? = nil, baud: Int = 38400, transmitLimit: TimeInterval = 60,
                onTransmitLimit: @escaping @Sendable () -> Void = {}) throws {
        guard let device = device ?? FTX1Device.discover().first else { throw FTX1Error.radioNotFound }
        self.device = device
        self.baud = baud
        self.transmitLimit = transmitLimit
        self.onTransmitLimit = onTransmitLimit
    }

    // MARK: Connection

    public func connect() async throws {
        guard cat == nil else { return }
        let connection = try CATConnection(path: device.catPortPath, baud: baud,
                                           onWatchdog: onTransmitLimit)
        cat = connection
        do {
            let id = try await connection.query("ID")
            guard id == "0840" else { throw FTX1Error.wrongRadio(id: id) }
        } catch {
            connection.close()
            cat = nil
            throw error
        }
    }

    /// Stops audio, returns the radio to receive if this library keyed it, and closes the port.
    public func disconnect() {
        stopReceiving()
        cat?.close()
        cat = nil
        transmitAudit = nil
    }

    // MARK: Radio state

    /// MAIN-side VFO frequency in Hz.
    public func frequency() async throws -> Int {
        let reply = try await connection().query("FA")
        guard let hertz = Int(reply) else {
            throw FTX1Error.unexpectedReply(command: "FA;", reply: reply)
        }
        return hertz
    }

    /// MAIN-side operating mode.
    public func mode() async throws -> FTX1Mode {
        let reply = try await connection().query("MD0")
        guard let code = reply.first, reply.count == 1, let mode = FTX1Mode(rawValue: code) else {
            throw FTX1Error.unexpectedReply(command: "MD0;", reply: reply)
        }
        return mode
    }

    /// Tunes the MAIN side to a frequency in Hz and, if given, changes its mode.
    public func tune(to hertz: Int, mode: FTX1Mode? = nil) async throws {
        guard !transmitting else { throw FTX1Error.alreadyTransmitting }
        let command = String(format: "FA%09d", hertz)
        guard hertz > 0, command.count == 11 else { throw FTX1Error.rejected(command: command + ";") }
        let connection = try connection()
        try await connection.set(command)
        // The mode comes second, because a new band brings back the mode last used there.
        if let mode { try await connection.set("MD0\(mode.rawValue)") }
    }

    /// CW pitch in Hz: the tone a zero-beat signal has in the receive audio.
    public func cwPitch() async throws -> Int {
        let reply = try await connection().query("KP")
        guard let step = Int(reply) else {
            throw FTX1Error.unexpectedReply(command: "KP;", reply: reply)
        }
        return 300 + step * 10
    }

    /// The power setting in watts, not what is really sent. Nil if the reply is not understood.
    public func powerSetting() async throws -> Int? {
        // After a digit that tells which amplifier is in use.
        Int(try await connection().query("PC").dropFirst())
    }

    /// Nil in other modes than CW, which number the widths differently, and when the radio uses its default.
    public func cwFilterWidth() async throws -> Int? {
        guard case .yaesu(let widths, _) = RadioModel.ftx1.cwFilterCommand, try await mode().isCW else { return nil }
        // A digit without a meaning comes first.
        guard let code = Int(try await connection().query("SH0").dropFirst()), widths.indices.contains(code - 1) else { return nil }
        return widths[code - 1]
    }

    public func setCWFilterWidth(_ hertz: Int) async throws {
        guard !transmitting else { throw FTX1Error.alreadyTransmitting }
        guard case .yaesu(let widths, _) = RadioModel.ftx1.cwFilterCommand, let index = widths.firstIndex(of: hertz),
              try await mode().isCW else { throw FTX1Error.rejected(command: "\(hertz) Hz") }
        try await connection().set(String(format: "SH00%02d", index + 1))
        guard try await cwFilterWidth() == hertz else { throw FTX1Error.filterNotConfirmed }
    }

    public func signalStrength() async throws -> Double? {
        Int(try await connection().query("SM0")).map(SMeter.yaesu)
    }

    /// Sends any CAT read command, without its semicolon, and returns the reply's parameters.
    public func query(_ command: String) async throws -> String {
        try await connection().query(command)
    }

    /// Sends any CAT set command, without its semicolon.
    /// Use `setPTT` to transmit: commands sent here bypass the transmit limit.
    public func send(_ command: String) async throws {
        try await connection().set(command)
    }

    /// Passes on a CAT command from another program, without its semicolon, and returns the radio's
    /// answer with its semicolon: empty for a set command, `?;` if it was rejected.
    public func relay(_ command: String) async throws -> String {
        try await connection().relay(command)
    }

    // MARK: PTT

    /// In CW modes this sends a steady carrier, like holding the key down. Use `sendCW` for Morse code.
    /// Keys or unkeys the transmitter and confirms it with the radio.
    /// Transmission ends by itself after `transmitLimit`.
    public func setPTT(_ on: Bool) async throws {
        try await connection().setPTT(on, limit: transmitLimit)
    }

    /// True while transmitting, whether keyed from here or at the radio.
    public func isTransmitting() async throws -> Bool {
        try await connection().query("TX") != "0"
    }

    // MARK: Morse code

    /// Sends text as Morse code with the radio's keyer.
    ///
    /// The speed is `wordsPerMinute`, rounded and kept within the keyer's 4 to 60, or the radio's
    /// KEY SPEED setting if nil. The setting is put back afterwards.
    ///
    /// The radio's keyer switches the transmitter on and off, with break-in turned on
    /// if it was off. Works in CW modes only.
    ///
    /// The first message on a connection is preceded by a check of the radio's settings, which
    /// corrects those that would stop Morse code from going out and reports to `onAudit`. The text goes through keyer memory `memory`, replacing what
    /// is there, in parts of up to 49 characters with a return to receive between parts.
    /// Cancelling the task stops sending at once. Each part has its own time limit, a little
    /// over its expected length, in place of `transmitLimit`.
    ///
    /// `onReading` is called with the highest meter readings so far whenever they change.
    public func sendCW(_ text: String, wordsPerMinute: Double? = nil, memory: Int = 3,
                       onAudit: @escaping @Sendable (TransmitAudit) -> Void = { _ in },
                       onReading: @escaping @Sendable (TransmitReading) -> Void = { _ in }) async throws {
        let parts = try Self.messageParts(text)
        let connection = try connection()
        guard !transmitting else { throw FTX1Error.alreadyTransmitting }
        transmitting = true
        defer { transmitting = false }
        guard try await mode().isCW else { throw FTX1Error.notInCWMode }
        if transmitAudit == nil {
            let audit = try await audit(memory: memory, on: connection)
            transmitAudit = audit
            onAudit(audit)
        }

        let reply = try await connection.query("KS")
        guard let setting = Int(reply), setting > 0 else {
            throw FTX1Error.unexpectedReply(command: "KS;", reply: reply)
        }
        let speed = wordsPerMinute.map { Int(min(max($0, 4), 60).rounded()) } ?? setting
        guard speed != setting else {
            return try await play(parts, wordsPerMinute: setting, memory: memory, on: connection, onReading)
        }
        do {
            try await connection.set(String(format: "KS%03d", speed))
            try await play(parts, wordsPerMinute: speed, memory: memory, on: connection, onReading)
        } catch {
            try? await connection.set(String(format: "KS%03d", setting))
            throw error
        }
        try? await connection.set(String(format: "KS%03d", setting))
    }

    private func audit(memory: Int, on connection: CATConnection) async throws -> TransmitAudit {
        var audit = TransmitAudit()
        for setting in TransmitAudit.requirements(memory: memory) {
            guard try await connection.query(setting.command) != setting.wanted else { continue }
            try await connection.set(setting.command + setting.wanted)
            guard try await connection.query(setting.command) == setting.wanted
            else { throw FTX1Error.settingNotConfirmed(setting.name) }
            audit.corrected.append(setting.change)
        }

        // These may be intended, so only mention them.
        let isSplit = try await connection.query("ST") == "1", isOnSub = try await connection.query("FT") == "1"
        if isSplit || isOnSub {
            let hertz = Int((try? await connection.query("FB")) ?? "")
            let place = hertz.map { String(format: " (%.3f MHz)", Double($0) / 1_000_000) } ?? ""
            audit.warnings.append((isSplit ? "Split is on" : "The SUB side transmits") + place)
        }
        // Answers with RX CLAR and TX CLAR on or off, then with the offset.
        if let clarifier = try? await connection.query("CF000"), clarifier.dropFirst().first == "1" {
            let offset = (try? await connection.query("CF001")).flatMap { Int($0) }
            audit.warnings.append("TX clarifier is on" + (offset.map { String(format: " (%+d Hz)", $0) } ?? ""))
        }
        // The first digit says which unit is in use.
        audit.watts = (try? await powerSetting()) ?? nil
        return audit
    }

    private func play(_ parts: [String], wordsPerMinute: Int, memory: Int,
                      on connection: CATConnection,
                      _ onReading: (TransmitReading) -> Void) async throws {
        // CW WEIGHT menu: dah length in tenths of a dit, given as steps above the shortest, 2.5.
        let weight = Double(try await connection.query("EX020203")) ?? 5
        let dah = (weight < 25 ? weight + 25 : weight) / 10

        var reading = TransmitReading()
        for part in parts {
            try Task.checkCancellation()
            try await connection.set("KM\(memory)\(part)")
            guard try await connection.keyerMemory(memory) == part else { throw FTX1Error.messageNotStored }

            let duration = MorseCode.length(of: part, dahLength: dah) * 1.2 / Double(wordsPerMinute) * 1.03 + 0.3
            let limit = duration + 5
            do {
                try Task.checkCancellation()
                try await connection.playKeyerMemory(memory, limit: limit)
                let end = Date().addingTimeInterval(duration)
                while Date() < end {
                    // Not close to the end, where a slow answer would hold the radio in transmit.
                    if end.timeIntervalSinceNow > 0.2 || reading.power == 0 {
                        let latest = await self.reading(after: reading, from: connection)
                        if latest != reading { onReading(latest) }
                        reading = latest
                    }
                    try await Task.sleep(for: .seconds(min(0.05, max(0, end.timeIntervalSinceNow))))
                }
            } catch {
                try? await connection.stopKeyer()
                throw error
            }
            try await connection.stopKeyer()
            // A lone E or T may be over before the meter is read.
            guard reading.power > 0 || duration < 0.6 else { throw FTX1Error.noOutput }
        }
    }

    private func reading(after earlier: TransmitReading, from connection: CATConnection) async -> TransmitReading {
        var latest = earlier
        guard let power = try? await connection.query("RM5"), let level = Int(power.prefix(3)), level > 0
        else { return latest }
        latest.power = max(latest.power, Double(level) / 255)
        if let swr = try? await connection.query("RM6"), let level = Int(swr.prefix(3)) {
            latest.swr = max(latest.swr, Double(level) / 255)
        }
        if let flags = try? await connection.query("RI0"), flags.first == "1" { latest.isHighSWR = true }
        return latest
    }

    /// A keyer memory holds 50 characters, but the radio needs one for the end mark: it drops the 50th without an error.
    static let keyerMemoryLength = 49

    /// Checks the text and divides it, between words where possible.
    static func messageParts(_ text: String, longest: Int = keyerMemoryLength) throws -> [String] {
        let words = text.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/?.,=+-")
        let bad = Set(words.joined()).subtracting(allowed)
        guard bad.isEmpty else { throw FTX1Error.cannotSend(characters: String(bad.sorted())) }

        var parts: [String] = []
        for var word in words {
            if let last = parts.last, last.count + 1 + word.count <= longest {
                parts[parts.count - 1] = last + " " + word
                continue
            }
            while word.count > longest {
                parts.append(String(word.prefix(longest)))
                word.removeFirst(longest)
            }
            parts.append(word)
        }
        return parts
    }

    // MARK: Audio

    /// Starts capturing receive audio, asking for microphone permission if needed.
    /// The stream ends on `stopReceiving()`, `disconnect()` or another call to this method.
    /// The level is set by the radio's USB OUT LEVEL menu, not its volume knob.
    public func startReceiving(channel: AudioChannel = .left) async throws -> AsyncStream<AudioChunk> {
        guard let uid = device.audioDeviceUID else { throw FTX1Error.codecNotFound }
        try await ReceiveAudio.requestAccess()
        stopReceiving()
        let receiver = try ReceiveAudio(deviceUID: uid, channel: channel)
        self.receiver = receiver
        return receiver.stream
    }

    public func stopReceiving() {
        receiver?.stop()
        receiver = nil
    }

    /// Keys the radio, plays audio into it, and unkeys, also on error or cancellation.
    ///
    /// The radio only transmits this audio in SSB, AM, FM and DATA modes with MOD SOURCE
    /// set to USB or AUTO. In CW mode it transmits its own keyed carrier instead.
    ///
    /// - Parameter makeSamples: receives the codec's sample rate and returns mono samples in -1...1.
    public func transmit(_ makeSamples: @Sendable (Double) -> [Float]) async throws {
        guard let uid = device.audioDeviceUID else { throw FTX1Error.codecNotFound }
        let connection = try connection()
        guard !transmitting else { throw FTX1Error.alreadyTransmitting }
        transmitting = true
        defer { transmitting = false }

        let output = try TransmitAudio(deviceUID: uid)
        defer { output.stop() }
        let samples = makeSamples(output.sampleRate)
        do {
            try await connection.setPTT(true, limit: transmitLimit)
            try await output.play(samples)
        } catch {
            try? await connection.setPTT(false, limit: transmitLimit)
            throw error
        }
        try await connection.setPTT(false, limit: transmitLimit)
    }

    private func connection() throws -> CATConnection {
        guard let cat else { throw FTX1Error.notConnected }
        return cat
    }
}
