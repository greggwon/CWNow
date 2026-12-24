import Foundation

/// Serialised CAT command exchange, plus PTT with a transmit time limit.
///
/// All state is confined to `queue`, which makes the class safe to share.
final class CATConnection: @unchecked Sendable {
    private let queue = DispatchQueue(label: "FTX1Kit.CAT", qos: .userInitiated)
    private var port: SerialPort?
    private var received: [UInt8] = []
    private var keyed = false
    /// The radio's keyer may be playing a message.
    private var playing = false
    private var watchdog: DispatchSourceTimer?
    private let onWatchdog: @Sendable () -> Void
    private let replyTimeout: Double

    init(path: String, baud: Int, replyTimeout: Double = 0.5,
         onWatchdog: @escaping @Sendable () -> Void = {}) throws {
        self.replyTimeout = replyTimeout
        self.onWatchdog = onWatchdog
        port = try SerialPort(path: path, baud: baud)
    }

    deinit {
        watchdog?.cancel()
        unkeyBeforeClosing()
    }

    /// Sends a read command such as `FA` and returns its parameters.
    func query(_ command: String) async throws -> String {
        try await run { try self.exchange(command) }
    }

    /// Reads a keyer memory, without the `}` that the radio puts at the end of a stored message.
    /// The radio answers `KM;`, without the number, if it is empty.
    func keyerMemory(_ number: Int) async throws -> String {
        try await run {
            let stored = try self.exchange("KM\(number)", replyPrefix: "KM").dropFirst()
            return String(stored.hasSuffix("}") ? stored.dropLast() : stored)
        }
    }

    /// Plays a keyer memory. Call `stopKeyer` afterwards, even on failure.
    ///
    /// The keyer keys the transmitter through break-in, which is turned on if it is off.
    /// Never use `TX1` for this: in CW it is the same as holding the key down, so a steady carrier
    /// goes out while the message is only heard in the sidetone.
    func playKeyerMemory(_ number: Int, limit: TimeInterval) async throws {
        try await run {
            // Armed before keying, so a lost reply still ends in receive.
            self.keyed = true
            self.startWatchdog(limit)
            do {
                if try self.exchange("BI") != "1" {
                    try self.exchange("ID", preceding: "BI1")
                    guard try self.exchange("BI") == "1" else { throw FTX1Error.settingNotConfirmed("BK-IN") }
                }
                self.playing = true
                try self.exchange("ID", preceding: "KY0\(number)")
            } catch {
                try? self.unkey()
                throw error
            }
        }
    }

    /// Silences the keyer, and returns to receive.
    func stopKeyer() async throws {
        try await run {
            try self.unkey()
            // The break-in delay may hold the transmitter for a moment.
            var state = try self.exchange("TX")
            for _ in 0..<20 where state != "0" {
                Thread.sleep(forTimeInterval: 0.05)
                try self.port?.write("TX0;")
                state = try self.exchange("TX")
            }
            guard state == "0" else { throw FTX1Error.pttNotConfirmed }
        }
    }

    /// Sends a set command. The radio is silent on success and answers `?;` on
    /// failure, so an ID query follows to surface a rejection.
    func set(_ command: String) async throws {
        try await run {
            _ = try self.exchange("ID", preceding: command)
        }
    }

    /// Passes on a command of any kind and returns whatever the radio answers, semicolons included:
    /// nothing for a set command, `?;` if it was rejected.
    func relay(_ command: String) async throws -> String {
        try await run {
            // Nothing may disturb a transmission, except to end it.
            if self.keyed {
                guard command == "TX0" else { return "?;" }
                try self.unkey()
                return ""
            }
            guard command != "ID" else { return "ID" + (try self.exchange("ID")) + ";" }
            do {
                var answer = ""
                try self.exchange("ID", preceding: command) { frame in
                    if frame.hasPrefix(command.prefix(2)) { answer += frame + ";" }
                }
                return answer
            } catch FTX1Error.rejected {
                return "?;"
            }
        }
    }

    func setPTT(_ on: Bool, limit: TimeInterval) async throws {
        try await run {
            if on {
                // Armed before keying, so a lost reply still ends in receive.
                self.keyed = true
                self.startWatchdog(limit)
                do {
                    try self.exchange("ID", preceding: "TX1")
                    guard try self.exchange("TX") == "1" else { throw FTX1Error.pttNotConfirmed }
                } catch {
                    try? self.unkey()
                    throw error
                }
            } else {
                try self.unkey()
                // "2" means the operator is transmitting from the radio itself.
                guard try self.exchange("TX") != "1" else { throw FTX1Error.pttNotConfirmed }
            }
        }
    }

    /// Returns to receive if this connection keyed the radio, then closes the port.
    func close() {
        queue.sync {
            unkeyBeforeClosing()
            watchdog?.cancel()
            watchdog = nil
            port?.close()
            port = nil
        }
    }

    // MARK: On `queue`

    private func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: body)) }
        }
    }

    private func unkey() throws {
        guard let port else { throw FTX1Error.notConnected }
        // `keyed` and the watchdog survive a failed write, so the watchdog can retry.
        // With break-in on, a playing message would key the radio again by itself, so stop that as well.
        try port.write(playing ? "TX0;KY00;TX0;" : "TX0;")
        playing = false
        keyed = false
        watchdog?.cancel()
        watchdog = nil
    }

    /// Closing the port can discard unsent bytes, so wait until the radio confirms receive.
    private func unkeyBeforeClosing() {
        guard keyed else { return }
        for _ in 0..<3 {
            if (try? unkey()) != nil, let state = try? exchange("TX"), state != "1" { return }
        }
    }

    private func startWatchdog(_ limit: TimeInterval) {
        watchdog?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // Repeats until the unkey command has been written.
        timer.schedule(deadline: .now() + limit, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            guard let self, self.keyed else { return }
            if (try? self.unkey()) != nil { self.onWatchdog() }
        }
        timer.resume()
        watchdog = timer
    }

    @discardableResult
    private func exchange(_ command: String, preceding: String? = nil,
                          replyPrefix: String? = nil,
                          others: (String) -> Void = { _ in }) throws -> String {
        let prefix = replyPrefix ?? command
        guard let port else { throw FTX1Error.notConnected }
        port.discardInput()
        received.removeAll()
        try port.write((preceding.map { $0 + ";" } ?? "") + command + ";")

        let deadline = Date().addingTimeInterval(replyTimeout)
        while true {
            while let end = received.firstIndex(of: UInt8(ascii: ";")) {
                let frame = String(decoding: received[..<end], as: UTF8.self)
                received.removeSubrange(...end)
                if frame == "?" { throw FTX1Error.rejected(command: (preceding ?? command) + ";") }
                // Anything else is an auto-information report for another setting.
                if frame.hasPrefix(prefix) { return String(frame.dropFirst(prefix.count)) }
                others(frame)
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw FTX1Error.timeout(command: command + ";") }
            received += try port.read(timeoutMilliseconds: Int(remaining * 1000) + 1)
        }
    }
}
