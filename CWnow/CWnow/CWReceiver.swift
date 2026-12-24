//
//  CWReceiver.swift
//  CWnow
//

import Foundation
import FTX1Kit
import MorseKit
import Observation
import SwiftData
import Synchronization

/// Connects to the FTX-1, turns its receive audio into text and sends text as Morse code.
@Observable
final class CWReceiver {
    /// One instance for the whole app, because only one connection to the radio is possible.
    static let shared = CWReceiver()

    /// Everything decoded so far. The newest few words may still be corrected.
    var text = ""
    /// Stations heard in the passband. Each keeps its place and text until it is cleared.
    var stations: [Slot] { board.slots }
    private var board = StationBoard(count: CWReceiver.stationCount)
    static let stationCount = 8
    typealias Slot = StationBoard.Slot

    func clear(_ slot: Slot) { board.clear(slot.num) }

    enum Connection: Equatable {
        case searching
        case connected
        /// Still trying to connect. `since` is when it first failed.
        case disconnected(reason: String, since: Date)
    }

    private(set) var connection = Connection.searching
    var isConnected: Bool { connection == .connected }
    /// One line describing the frequency, mode and signal while connected.
    private(set) var status = ""
    /// What the radio is tuned to, in Hz. Nil while not connected.
    private(set) var frequency: Int64?
    private(set) var mode: FTX1Mode?
    /// Why the radio could not be tuned.
    private(set) var tuneError: String?

    /// The fastest to send, in words per minute, and the speed for calling CQ. Kept between launches.
    var maxSpeed = UserDefaults.standard.object(forKey: "maxSpeed") as? Int ?? 20 {
        didSet { UserDefaults.standard.set(maxSpeed, forKey: "maxSpeed") }
    }

    /// The speed to send a message at. A CQ goes out at `maxSpeed`. Anything else matches the
    /// station whose callsign is in the message, or else the one heard last on this frequency, up to
    /// `maxSpeed`. If there is none, it goes out at `maxSpeed` too.
    func sendSpeed(for message: String) -> Int {
        guard !Self.isCQ(message) else { return maxSpeed }
        let words = Set(message.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)).subtracting(Self.expectedCalls)
        let addressed = stations.lazy.compactMap(\.heard).first { $0.wordsPerMinute != nil && $0.callsign.map(words.contains) == true }
        guard let theirs = addressed?.wordsPerMinute ?? lastSpeed else { return maxSpeed }
        return min(Int(max(theirs, 4).rounded()), maxSpeed)
    }
    /// Of the station heard last, in words per minute. Nil if none was since the radio was tuned.
    private var lastSpeed: Double?

    /// Whether a message waits until the station being received has stopped sending. Kept between launches.
    var waitsForTurn = UserDefaults.standard.object(forKey: "waitsForTurn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(waitsForTurn, forKey: "waitsForTurn") }
    }
    /// A message is waiting for that.
    private(set) var isWaiting = false
    /// Tells one wait from the next.
    private var waits = 0
    private static let longestWait = Duration.seconds(15)

    /// The stored entry last activated or added.
    var activeItem: PersistentIdentifier?
    /// Set while asking whether to update this entry or add another.
    var itemToUpdate: Item?

    static let mostMessages = 10
    /// How many messages to show, and their texts. Kept between launches.
    var messageCount = UserDefaults.standard.object(forKey: "messageCount") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(messageCount, forKey: "messageCount") }
    }
    var messages = CWReceiver.padded(UserDefaults.standard.stringArray(forKey: "messages") ?? []) {
        didSet { UserDefaults.standard.set(messages, forKey: "messages") }
    }

    /// Which messages to clear once sent.
    var clearsAfterSending = CWReceiver.padded(UserDefaults.standard.array(forKey: "clearsAfterSending") as? [Bool] ?? []) {
        didSet { UserDefaults.standard.set(clearsAfterSending, forKey: "clearsAfterSending") }
    }

    /// Puts back messages stored with a frequency.
    func recall(_ texts: [String], clearing: [Bool]) {
        guard !texts.isEmpty else { return }
        messageCount = min(texts.count, Self.mostMessages)
        messages = Self.padded(texts)
        clearsAfterSending = Self.padded(clearing)
    }

    private static func padded(_ flags: [Bool]) -> [Bool] {
        Array((flags + Array(repeating: false, count: mostMessages)).prefix(mostMessages))
    }

    private static func padded(_ texts: [String]) -> [String] {
        Array((texts + Array(repeating: "", count: mostMessages)).prefix(mostMessages))
    }

    /// Messages sent in full since the last contact was logged, each with what was received after it.
    private var sent: [Sent] = []

    struct Sent {
        let text: String
        let frequency: Int64?
        let date: Date
        /// What was decoded between this message and the next.
        var received = ""
        /// The end of that, which the decoder may still revise.
        var tentative = ""
        /// How much each station had sent before, in characters, by its id.
        var alreadyHeard: [Int: Int] = [:]
    }

    /// What has been received since the last message was sent. Nil if none was.
    var receivedSinceSending: String? {
        sent.last.map { Self.oneLine($0.received + $0.tentative) }
    }

    /// The present contact, to put in the log: what was sent and what came back, in order.
    /// - Parameter station: the station being logged. Only what it sent itself is included,
    ///   unless it sent nothing in reply to a message; then it is whatever was decoded.
    func contactText(with station: PileupDecoder.Station?) -> String {
        Self.contactText(sent, station: station, frequency: frequency, now: Date())
    }

    /// Only messages within 1 kHz of `frequency` count, and a pause of 10 minutes or calling CQ starts
    /// afresh. The CQ itself is left out, but the answer to it is not.
    static func contactText(_ sent: [Sent], station: PileupDecoder.Station?, frequency: Int64?, now: Date) -> String {
        guard let here = frequency else { return "" }
        var lines: [(isSent: Bool, text: String)] = []
        for (index, message) in sent.enumerated() {
            let next = index + 1 < sent.count ? sent[index + 1] : nil
            guard let there = message.frequency, abs(here - there) <= 1000,
                  (next?.date ?? now).timeIntervalSince(message.date) < 600 else {
                lines = []
                continue
            }
            if isCQ(message.text) {
                lines = []
            } else if lines.last?.isSent != true || lines.last?.text != message.text { // Not a mere repeat.
                lines.append((true, message.text))
            }
            var reply = station.map { reply(from: $0, to: message, before: next) } ?? ""
            if reply.isEmpty { reply = oneLine(message.received + message.tentative) }
            if !reply.isEmpty { lines.append((false, reply)) }
        }
        return lines.map { ($0.isSent ? "TX: " : "RX: ") + $0.text }.joined(separator: " / ")
    }

    /// What a station sent between two messages of ours.
    private static func reply(from station: PileupDecoder.Station, to message: Sent, before next: Sent?) -> String {
        let start = message.alreadyHeard[station.id] ?? 0
        let end = next.map { $0.alreadyHeard[station.id] ?? 0 } ?? station.text.count
        return oneLine(String(station.text.prefix(end).dropFirst(start)))
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whom the last message with a callsign was sent to, on this frequency. For a row where no callsign was recognised.
    var lastAddressed: String? {
        sent.last { message in
            guard let here = frequency, let there = message.frequency, abs(here - there) <= 1000 else { return false }
            return CWDecoder.addressee(of: message.text, own: Self.expectedCalls) != nil
        }.flatMap { CWDecoder.addressee(of: $0.text, own: Self.expectedCalls) }
    }

    /// Call when a contact has been logged, so that the next one starts afresh.
    func contactLogged() {
        sent = []
        ending?.sentIndex = nil
    }

    private static func isCQ(_ message: String) -> Bool {
        message.uppercased().split(whereSeparator: \.isWhitespace).contains("CQ")
    }

    private(set) var isSending = false
    /// Why the last message was not sent in full.
    private(set) var sendError: String?
    /// The radio's meters during the last message. Nil if they have not moved, or the radio was tuned since.
    private(set) var transmitReading: TransmitReading?
    /// When that message was sent.
    private(set) var transmitDate = Date()
    /// What was found, and put right, before the first message since connecting.
    private(set) var transmitAudit: TransmitAudit?

    /// Always running, so that doubtful copy can be checked afterwards. Nil if it could not be started.
    private var recorder: ReceiveRecorder?
    /// Why nothing is being recorded.
    private(set) var recordingError: String?

    private var radio: (any Transceiver)?
    /// The radio in use, or being looked for.
    private(set) var choice = RadioChoice.saved
    private var sending: Task<Bool, Never>?
    private var isRunning = false
    /// Pauses decoding, so the radio's own sending is not decoded.
    private let muted = Mute()

    private final class Mute: Sendable {
        let isOn = Atomic(false)
    }

    /// Set when the radio was tuned elsewhere, until the decoder has taken note.
    private let retuned = Mute()

    /// How the decoder tells when it is our turn to send.
    nonisolated private enum Turn { static let idle = 0, asked = 1, ours = 2 }
    private final class TurnState: Sendable {
        let value = Atomic(Turn.idle)
    }
    private let turn = TurnState()

    /// Counts blocks of audio, to notice when they stop coming.
    private final class AudioCount: Sendable {
        let blocks = Atomic(0)
    }

    /// Lets other programs on this Mac tune the radio.
    private var server: CATServer?

    private var signal = ""
    /// The end of the decoded text that the decoder may still revise.
    private var tentative = ""
    /// The end of `text` with the present turns, which are rewritten as it becomes clear who sent what.
    /// Nil after it was edited by hand.
    private var turns: String? = ""

    /// Receives until the task is cancelled, reconnecting if the radio goes away.
    func run() async {
        // Xcode previews must not take over the radio.
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        // A second window waits its turn.
        while isRunning, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
        guard !Task.isCancelled else { return }
        isRunning = true
        defer { isRunning = false }
        startServer()
        startRecorder()
        defer { recorder?.finish() }

        while !Task.isCancelled {
            do {
                choice = RadioChoice.saved
                let radio = try choice.makeRadio()
                self.radio = radio
                defer { self.radio = nil }
                do {
                    try await radio.connect()
                    status = ""
                    transmitAudit = nil
                    connection = .connected
                    try await receive(from: radio)
                } catch {
                    disconnected(error)
                    await radio.disconnect()
                    throw error
                }
                await radio.disconnect()
            } catch {
                disconnected(error)
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func disconnected(_ error: Error) {
        guard !Task.isCancelled else {
            connection = .searching
            return
        }
        // Keep the time of the first failure through later attempts.
        var since = Date()
        if case .disconnected(_, let earlier) = connection { since = earlier }
        connection = .disconnected(reason: error.localizedDescription, since: since)
        board.stopFollowing()
        frequency = nil
        mode = nil
    }

    /// Tunes the radio to a frequency in Hz, unless it is sending.
    func tune(to hertz: Int64, mode newMode: FTX1Mode?) async {
        guard let radio, isConnected, !isSending else { return }
        tuneError = nil
        do {
            try await radio.tune(to: Int(hertz), mode: newMode)
            if frequency != hertz { transmitReading = nil }
            frequency = hertz
            lastSpeed = nil
            retuned.isOn.store(true, ordering: .relaxed)
            if let newMode { mode = newMode }
        } catch {
            tuneError = error.localizedDescription
        }
    }

    /// The user's callsign, learned from what they send. Others send it often, so the decoder should expect it.
    nonisolated private static let ownCallKey = "ownCall"
    nonisolated private static var expectedCalls: Set<String> {
        Set([UserDefaults.standard.string(forKey: ownCallKey)].compactMap(\.self))
    }

    /// Waits until the station being received has stopped sending. Returns false if the message is not to be sent.
    private func takeTurn() async -> Bool {
        guard waitsForTurn else { return true }
        waits += 1
        let wait = waits, there = frequency, deadline = ContinuousClock.now + Self.longestWait
        isWaiting = true
        recorder?.note("TX WAITING")
        turn.value.store(Turn.asked, ordering: .relaxed)
        defer {
            if wait == waits {
                turn.value.store(Turn.idle, ordering: .relaxed)
                isWaiting = false
            }
        }
        while true {
            guard wait == waits, isWaiting, !Task.isCancelled else { return false }
            guard isConnected, frequency == there else {
                sendError = "The radio was tuned or disconnected while waiting."
                return false
            }
            if turn.value.load(ordering: .relaxed) == Turn.ours { return true }
            guard ContinuousClock.now < deadline else {
                sendError = "They are still sending. Press Send again."
                return false
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The text before a message being sent, which the decoder had yet to finish.
    private var ending: (shown: String?, sentLine: String, sentIndex: Int?)?

    /// Puts what was received just before sending in its final form.
    private func finishReceived(_ finished: String, turns lines: [String]) {
        guard let ending else { return }
        self.ending = nil
        if !finished.isEmpty { recorder?.note("RX FINAL \(finished)") }
        let final = lines.map { $0 + "\n" }.joined()
        if !final.isEmpty, let shown = ending.shown, text.hasSuffix(shown + ending.sentLine) {
            text = text.dropLast((shown + ending.sentLine).count) + final + ending.sentLine.drop { $0 == "\n" }
        }
        if !finished.isEmpty, let index = ending.sentIndex, sent.indices.contains(index) {
            sent[index].received += finished
            sent[index].tentative = ""
        }
    }

    /// Sends a message, once it is our turn. Returns true if all of it was sent.
    func send(_ message: String) async -> Bool {
        guard isConnected, !isSending, !isWaiting else { return false }
        sendError = nil
        guard await takeTurn(), let radio, isConnected, !isSending else { return false }
        let speed = sendSpeed(for: message)
        isSending = true
        sendError = nil
        transmitReading = nil
        transmitDate = Date()
        muted.isOn.store(true, ordering: .relaxed)
        let line = (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + "TX \(speed) WPM: \(message)\n"
        text += line
        ending = (turns, line, sent.indices.last)
        turns = ""
        recorder?.note("TX START \(speed) WPM: \(message)")
        if let call = CWDecoder.sender(of: message) { UserDefaults.standard.set(call, forKey: Self.ownCallKey) }
        tentative = ""

        let task = Task {
            do {
                try await radio.sendCW(message, wordsPerMinute: Double(speed), memory: 3, onAudit: { audit in
                    Task { @MainActor in self.transmitAudit = audit }
                }, onReading: { reading in
                    Task { @MainActor in self.transmitReading = reading }
                })
                return true
            } catch is CancellationError {
                sendError = "Stopped."
            } catch {
                sendError = error.localizedDescription
            }
            return false
        }
        sending = task
        let wasSent = await task.value
        recorder?.note("TX END" + (wasSent ? "" : ", not all sent: \(sendError ?? "unknown")"))
        if let reading = transmitReading {
            recorder?.note(String(format: "TX METERS power %.0f%%, SWR %.0f%%", reading.power * 100, reading.swr * 100)
                           + (reading.isHighSWR ? ", HIGH SWR" : ""))
        }
        if wasSent {
            let words = message.uppercased().split(whereSeparator: \.isWhitespace)
            // Decoding is paused, so nothing has been heard of the reply yet.
            let heard = stations.compactMap(\.heard).map { ($0.id, $0.text.count) }
            sent.append(Sent(text: words.joined(separator: " "), frequency: frequency, date: Date(),
                             alreadyHeard: Dictionary(heard) { first, _ in first }))
        }
        sending = nil
        try? await Task.sleep(for: .milliseconds(200)) // Lets the last of the sidetone pass.
        muted.isOn.store(false, ordering: .relaxed)
        isSending = false
        return wasSent
    }

    /// Also when the message is still waiting for its turn.
    func stopSending() {
        isWaiting = false
        sending?.cancel()
    }

    /// Switches to the radio just chosen. `run` connects to it after this disconnects the other.
    func radioChanged() async {
        stopSending()
        _ = await sending?.value
        choice = RadioChoice.saved
        connection = .searching
        await radio?.disconnect()
    }

    /// Returns the radio to receive and disconnects. Call before the app quits.
    func shutDown() async {
        stopSending()
        await radio?.disconnect()
        recorder?.finish()
    }

    private func receive(from radio: any Transceiver) async throws {
        let pitch = Double(try await radio.cwPitch())
        let audio = try await radio.startReceiving(channel: .left)
        signal = "listening"
        board.stopFollowing()
        tentative = ""
        turns = ""

        let received = AudioCount()
        retuned.isOn.store(false, ordering: .relaxed)
        let decoding = Task.detached { [weak self, muted, retuned, turn, recorder] in
            var decoder: CWDecoder?
            var isPaused = false
            var gate = TransmitGate()
            var lastReport = 0
            var shown = ""
            var shownStations: [PileupDecoder.Station] = []
            var awaited: Int?
            for await chunk in audio {
                received.blocks.add(1, ordering: .relaxed)
                recorder?.append(chunk)
                if muted.isOn.load(ordering: .relaxed) {
                    if !isPaused {
                        let finished = decoder?.pause() ?? ""
                        await self?.finishReceived(finished, turns: decoder?.finishedTurns ?? [])
                        // Shows each station's text in its final form, to tell the reply from it.
                        if let latestStations = decoder?.stations {
                            shownStations = latestStations
                            await self?.show(latestStations)
                        }
                    }
                    isPaused = true
                    gate.hold(chunk)
                    shown = ""
                    continue
                }
                let wasPaused = isPaused
                isPaused = false
                if decoder == nil {
                    decoder = CWDecoder(sampleRate: chunk.sampleRate, pitch: pitch,
                                        maxStations: await CWReceiver.stationCount)
                    decoder?.expectedCalls = Self.expectedCalls
                } else if wasPaused {
                    decoder?.expectedCalls = Self.expectedCalls
                }
                if retuned.isOn.exchange(false, ordering: .relaxed) {
                    let ended = decoder!.retune()
                    await self?.update(finished: ended, tentative: "", finishedTurns: decoder!.finishedTurns,
                                       turns: "", signal: Self.describe(decoder!))
                    shown = ""
                }
                // First whatever came in before the end of our own sending was noticed.
                let decoded = decoder!.process(gate.release() + chunk.samples)
                let current = decoder!
                if turn.value.load(ordering: .relaxed) == Turn.asked {
                    awaited = awaited ?? current.stationKeying // If they are silent already, the user has heard them stop.
                    if awaited.map(current.isSending) != true {
                        // Unless the message was withdrawn just now.
                        _ = turn.value.compareExchange(expected: Turn.asked, desired: Turn.ours, ordering: .relaxed)
                        awaited = nil
                    }
                } else {
                    awaited = nil
                }
                let latestStations = current.stations
                if latestStations != shownStations {
                    shownStations = latestStations
                    await self?.show(latestStations)
                }
                let reportDue = chunk.position - lastReport > Int(chunk.sampleRate / 2)
                let latest = current.tentativeText
                guard !decoded.isEmpty || latest != shown || reportDue else { continue }
                lastReport = chunk.position
                shown = latest
                await self?.update(finished: decoded, tentative: latest, finishedTurns: current.finishedTurns,
                                   turns: current.turns, signal: Self.describe(current),
                                   speed: current.hasSignal ? current.wordsPerMinute : nil)
            }
        }
        defer { decoding.cancel() }

        // Polling shows tuning changes and notices when the radio is unplugged or turned off.
        var failures = 0
        var blocks = 0, silentPolls = 0
        while !Task.isCancelled {
            do {
                let hertz = Int64(try await radio.frequency())
                let mode = try await radio.mode()
                if frequency != hertz || self.mode != mode {
                    recorder?.note("TUNED \(hertz) Hz \(mode)")
                    lastSpeed = nil
                    if frequency != hertz, !isSending { transmitReading = nil }
                    retuned.isOn.store(true, ordering: .relaxed)
                }
                frequency = hertz
                self.mode = mode
                status = String(format: "%@ MHz  %@  %@", hertz.megahertz, "\(mode)".uppercased(),
                                isSending ? "SENDING" : signal)
                failures = 0
            } catch {
                failures += 1
                if failures >= 3 { throw error }
            }
            let latest = received.blocks.load(ordering: .relaxed)
            silentPolls = latest == blocks && !isSending ? silentPolls + 1 : 0
            blocks = latest
            if silentPolls >= 4 { throw FTX1Error.audioStopped }
            try await Task.sleep(for: .seconds(1))
        }
    }

    private func startRecorder() {
        guard recorder == nil else { return }
        do {
            recorder = try ReceiveRecorder(folder: .applicationSupportDirectory.appending(path: "Recordings")) { error in
                Task { @MainActor in CWReceiver.shared.recordingError = error.localizedDescription }
            }
            recorder?.note("CWnow started")
        } catch {
            recordingError = error.localizedDescription
        }
    }

    private func startServer() {
        guard server == nil else { return }
        server = try? CATServer { [weak self] command in
            guard let radio = await self?.radio else { return "?;" }
            return (try? await radio.relay(command)) ?? "?;"
        } onFailure: { error in
            print("CAT network port \(CATServer.defaultPort) is not available: \(error)")
        }
    }

    private func show(_ latest: [PileupDecoder.Station]) {
        board.update(latest)
    }

    private func update(finished: String, tentative latest: String, finishedTurns: [String], turns latestTurns: String, signal: String,
                        speed: Double? = nil) {
        guard !isSending else { return }
        if let speed { lastSpeed = speed }
        self.signal = signal
        guard !finished.isEmpty || latest != tentative else { return }
        let turnsNow = finishedTurns.map { $0 + "\n" }.joined() + latestTurns
        if let shown = turns, text.hasSuffix(shown) {
            text = text.dropLast(shown.count) + turnsNow
            turns = latestTurns
        } else {
            // The end was edited by hand. Leave it, and carry on after it without sorting until the next line.
            if turns == nil, text.hasSuffix(tentative) { text.removeLast(tentative.count) }
            if !finishedTurns.isEmpty, let end = finished.lastIndex(of: "\n") {
                text += finished[...end] + latestTurns
                turns = latestTurns
            } else {
                text += finished + latest
                turns = nil
            }
        }
        // Final text comes well after it was sent; the rest shows what was on the screen meanwhile.
        if !finished.isEmpty { recorder?.note("RX FINAL \(finished)") }
        if !latest.isEmpty { recorder?.note("RX SHOWN \(latest)") }
        tentative = latest
        if !sent.isEmpty {
            sent[sent.count - 1].received += finished
            sent[sent.count - 1].tentative = latest
        }
    }

    nonisolated private static func describe(_ decoder: CWDecoder) -> String {
        guard decoder.hasSignal else { return "no signal" }
        let speed = decoder.wordsPerMinute.map { ", \(Int($0.rounded())) WPM" } ?? ""
        return "tone \(Int(decoder.toneFrequency)) Hz\(speed)"
    }
}
