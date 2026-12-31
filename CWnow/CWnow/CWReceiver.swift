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

    /// What was last cleared, for views that show something about a station.
    struct Clearing: Equatable {
        /// Nil if everything was.
        let call: String?
        let date = Date()
    }
    private(set) var clearing: Clearing?

    func clear(_ slot: Slot) {
        let call = Self.call(of: slot.heard)
        board.clear(slot.num)
        if picked == slot.num { picked = nil }
        if let call { clearing = Clearing(call: call) }
    }

    /// Clears the decoded text and every row, as if CLR was pressed in each.
    func clearAll() {
        text = ""
        Speaker.shared.stop()
        for slot in stations { clear(slot) }
        clearing = Clearing(call: nil)
    }

    // MARK: Whom to answer

    /// The row the user picked to answer. Nil to answer whoever sent last.
    private var picked: Int?
    /// When each station last sent something, by its id.
    private var lastActive: [Int: Date] = [:]
    private var textLengths: [Int: Int] = [:]
    private var strengths = StrengthLog()
    /// The tone of a zero-beat signal, in Hz.
    private var pitch = 650.0

    /// The row whose station `<call>` and `<rst>` stand for: the one picked, or else of those
    /// with a callsign the one that calls the user, or that calls CQ, or that sent last.
    var answering: Slot? {
        if let picked { return stations.first { $0.num == picked && $0.heard != nil } }
        let heard = stations.compactMap { slot in
            slot.heard.flatMap { station in lastActive[station.id].map { (slot: slot, station: station, date: $0) } }
        }.filter { Self.call(of: $0.station) != nil }
        // Rather whoever calls the user or CQ than somebody else who answers that CQ.
        guard let latest = heard.map(\.date).max() else { return nil }
        let own = Set(Self.expectedCalls)
        return heard.filter { latest.timeIntervalSince($0.date) < 60 }
            .map { ($0.slot, $0.station.priority(for: own), $0.date) }
            .max { ($0.1, $0.2) < ($1.1, $1.2) }?.0
    }

    /// The callsign of that station, once known.
    var answeringCall: String? { Self.call(of: answering?.heard) }

    /// Picks a row to answer, or if it was picked, goes back to whoever sends last.
    func pick(_ slot: Slot) { picked = picked == slot.num ? nil : slot.num }

    private static func call(of station: PileupDecoder.Station?) -> String? { station?.callsign ?? station?.likelyCallsign }

    private func report(on station: PileupDecoder.Station?) -> String? {
        station.map { MessageFields.report(on: $0.text, strength: strengths.strength(of: $0.toneID)) }
    }

    /// What the fields in a message stand for now, to show beside it. Nil if it has none.
    func fieldValues(in message: String) -> (text: String, isComplete: Bool)? {
        let fields = MessageFields.fields(in: message)
        guard !fields.isEmpty else { return nil }
        let missing = MessageFields.fields(in: filled(message))
        guard missing.isEmpty else {
            return (missing.map { $0 == .lastNum ? "no number sent yet" : [.num, .countingNum].contains($0) ? "no QSO#" : $0.isOwn ? "no \($0.rawValue): see Settings" : "no \($0.rawValue) yet" }.joined(separator: ", "), false)
        }
        let theirs = fields.filter { !$0.isOwn }
        return (theirs.isEmpty ? "ready" : MessageFields.fill(theirs.map { "<\($0.rawValue)>" }.joined(separator: " "), with: values(for: answering?.heard)), true)
    }

    /// Fills in the fields of a message.
    func filled(_ message: String) -> String { MessageFields.fill(message, with: values(for: answering?.heard)) }

    private func values(for station: PileupDecoder.Station?) -> [MessageFields.Field: String] {
        var values = ownDetails
        values[.call] = Self.call(of: station)
        values[.rst] = report(on: station)
        values[.num] = MessageFields.number(contactNumber)
        values[.countingNum] = values[.num]
        values[.lastNum] = lastNumber
        values[.time] = MessageFields.time()
        if values[.powerout]?.allSatisfy(\.isWhitespace) != false { values[.powerout] = radioWatts.map { "\($0)W" } }
        return values
    }

    /// What `<num>` stands for, as typed. Kept between launches.
    var contactNumber = UserDefaults.standard.string(forKey: "contactNumber") ?? "1" {
        didSet { UserDefaults.standard.set(contactNumber, forKey: "contactNumber") }
    }

    /// The radio's power setting, for `<powerout>` unless the user has given another. Nil if the radio cannot tell.
    private(set) var radioWatts: Int?

    /// The number that was sent last. Kept between launches.
    private var lastNumber = UserDefaults.standard.string(forKey: "lastNumber") {
        didSet { UserDefaults.standard.set(lastNumber, forKey: "lastNumber") }
    }

    /// The user's own callsign, name and so on. Kept between launches.
    var ownDetails: [MessageFields.Field: String] = CWReceiver.savedDetails {
        didSet {
            for field in MessageFields.Field.allCases where field.isOwn && ownDetails[field] != oldValue[field] {
                UserDefaults.standard.set(ownDetails[field], forKey: Self.key(for: field))
            }
        }
    }

    /// Where the user is, by the grid square in the settings.
    var ownPlace: Place? { ownDetails[.grid].flatMap { Place(grid: $0) } }
    private var hasSoughtGrid = false

    /// Fills in the grid square of the user's callsign if there is none. Asks once at most.
    func findOwnGrid() async {
        guard !hasSoughtGrid, ownDetails[.grid]?.isEmpty != false, let call = ownDetails[.mycall], !call.isEmpty else { return }
        hasSoughtGrid = true
        guard let grid = try? await QRZAccount.shared.station(call)?.grid, Place(grid: grid) != nil,
              ownDetails[.grid]?.isEmpty != false else { return }
        ownDetails[.grid] = grid
    }

    private static func key(for field: MessageFields.Field) -> String { field == .mycall ? ownCallKey : "own.\(field.rawValue)" }

    private static var savedDetails: [MessageFields.Field: String] {
        var details: [MessageFields.Field: String] = [:]
        for field in MessageFields.Field.allCases where field.isOwn { details[field] = UserDefaults.standard.string(forKey: key(for: field)) }
        // The radio is known already: "FTX-1" rather than "Yaesu FTX-1".
        details[.rig] = details[.rig] ?? RadioChoice.saved.model.name.split(separator: " ").dropFirst().joined(separator: " ")
        return details
    }

    /// Puts one of the usual messages in the first empty row, or in a new one. Never replaces a message.
    func addMessage(_ text: String) {
        guard let row = messages.firstIndex(where: { $0.allSatisfy(\.isWhitespace) }) else { return }
        messages[row] = text
        messageCount = max(messageCount, row + 1)
    }

    var hasRoomForMessage: Bool { messages.contains { $0.allSatisfy(\.isWhitespace) } }

    // MARK: Events

    /// The event chosen, whose prompts may be in the rows. Kept between launches.
    var event = UserDefaults.standard.string(forKey: "event").flatMap { CWEvent(rawValue: $0) } ?? CWEvent.none {
        didSet { UserDefaults.standard.set(event.rawValue, forKey: "event") }
    }

    /// The user's own messages, set aside while the rows hold the prompts of an event. Nil if they are in the rows.
    /// Kept between launches.
    private var ownMessages = UserDefaults.standard.dictionary(forKey: "ownMessages") {
        didSet { UserDefaults.standard.set(ownMessages, forKey: "ownMessages") }
    }

    /// Empties the rows for the prompts of an event. The user's own messages are set aside first.
    func beginEventPrompts() {
        if ownMessages == nil {
            // An earlier version put prompts among them.
            let added = Self.padded(UserDefaults.standard.stringArray(forKey: "eventPrompts") ?? [])
            UserDefaults.standard.removeObject(forKey: "eventPrompts")
            let own = zip(messages, added).map { $0 == $1 ? "" : $0 }
            ownMessages = ["messages": own, "count": messageCount, "clears": clearsAfterSending]
        }
        messages = Self.padded([String]())
        clearsAfterSending = Self.padded([Bool]())
        messageCount = 1
    }

    /// Puts a prompt in exactly that row, counted from 0.
    func setEventPrompt(_ num: Int, _ prompt: String) {
        guard messages.indices.contains(num) else { return }
        messages[num] = prompt
        messageCount = max(messageCount, num + 1)
    }

    /// Puts the user's own messages back as they were before the first event. Does nothing if they are in the rows.
    func restoreOwnMessages() {
        guard let own = ownMessages else { return }
        ownMessages = nil
        messages = Self.padded(own["messages"] as? [String] ?? [])
        clearsAfterSending = Self.padded(own["clears"] as? [Bool] ?? [])
        messageCount = own["count"] as? Int ?? 3
    }

    /// The event that is being called on this frequency, as sent, such as `MST`. First by the station to answer, then by any other.
    var heardEvent: String? {
        let others = stations.filter { $0.num != answering?.num }
            .sorted { (lastActive[$0.heard?.id ?? -1] ?? .distantPast) > (lastActive[$1.heard?.id ?? -1] ?? .distantPast) }
        return ([answering].compactMap(\.self) + others).lazy.compactMap { HeardEvent.name(in: String($0.text.suffix(400))) }.first
    }

    private func forgetWhoSent() {
        picked = nil
        lastActive = [:]
        strengths = StrengthLog()
    }

    /// The tone of the station that a message is for, in Hz, or nil if it calls anybody.
    private func tone(for message: String) -> Double? {
        guard !Self.isCQ(message) else { return nil }
        let words = Set(message.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)).subtracting(Self.expectedCalls)
        let station = stations.lazy.compactMap(\.heard).first { station in
            self.lastActive[station.id] != nil && Self.call(of: station).map(words.contains) == true
        } ?? stations.lazy.compactMap(\.heard).filter { self.lastActive[$0.id] != nil }.max { self.lastActive[$0.id]! < self.lastActive[$1.id]! }
        // Whoever is tuned in by ear is near the usual pitch.
        return station?.toneFrequency ?? pitch
    }

    /// Switches from SSB or another mode to CW, on the frequency of the station that the message is for.
    private func changeToCW(_ radio: any Transceiver, for message: String) async throws {
        let mode = try await radio.mode()
        guard !mode.isCW else { return }
        let dial = try await radio.frequency()
        let cw = mode.cw(dial: dial, tone: tone(for: message))
        recorder?.note("TX CHANGES \(dial) Hz \(mode) TO \(cw.dial) Hz \(cw.mode)")
        try await radio.tune(to: cw.dial, mode: cw.mode)
        frequency = Int64(cw.dial)
        self.mode = cw.mode
        // The station is on another tone now.
        retuned.isOn.store(true, ordering: .relaxed)
    }

    enum Connection: Equatable {
        case searching
        case connected
        /// To an audio input or a recording, by name. There is no radio to tune or send with.
        case listening(String)
        /// The recording is over.
        case ended(String)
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

    /// A save that waits because the radio is on the sideband that is not customary there.
    struct ModeWarning {
        let mode: RadioMode
        let usual: RadioMode
        let band: String
        let save: () -> Void
    }
    var modeWarning: ModeWarning?

    /// The mode customary on this frequency, if the radio is in the opposite one.
    var usualModeIfOther: RadioMode? {
        guard let frequency, let mode = mode.flatMap({ RadioMode($0) }),
              let usual = Band.usualMode(like: mode, at: frequency), usual != mode else { return nil }
        return usual
    }

    /// Saves at once, or asks first if the mode is not the customary one.
    func checkMode(then save: @escaping () -> Void) {
        if let usual = usualModeIfOther, let frequency, let mode = mode.flatMap({ RadioMode($0) }) {
            modeWarning = ModeWarning(mode: mode, usual: usual, band: Band.fullName(for: frequency), save: save)
        } else {
            save()
        }
    }

    /// Puts the radio in another mode on the same frequency. False if that failed.
    func change(to newMode: RadioMode) async -> Bool {
        guard let frequency, let wanted = newMode.radio else { return false }
        await tune(to: frequency, mode: wanted)
        return mode == wanted && tuneError == nil
    }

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
        // These are the user's own from now on.
        ownMessages = nil
        event = CWEvent.none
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
        var text: String
        let frequency: Int64?
        var date: Date
        /// What was decoded between this message and the next.
        var received = ""
        /// The end of that, which the decoder may still revise.
        var tentative = ""
        /// How much each station had sent before, in characters, by its id.
        var alreadyHeard: [Int: Int] = [:]
        /// Sent as it was typed.
        var isTyped = false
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

    /// Whom the user called last, and when, so that calling the same station again counts too.
    struct Called: Equatable { let call: String, date: Date }
    private(set) var lastCalled: Called?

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

    /// What to listen to.
    enum Listening: Equatable {
        case radio
        /// A microphone or other audio input, by its id.
        case input(String)
        case recording(URL)
    }
    /// An input is kept between launches. A recording is not.
    private(set) var listening = UserDefaults.standard.string(forKey: "listeningInput").map { Listening.input($0) } ?? .radio {
        didSet {
            switch listening {
            case .radio: UserDefaults.standard.removeObject(forKey: "listeningInput")
            case .input(let uid): UserDefaults.standard.set(uid, forKey: "listeningInput")
            case .recording: break
            }
        }
    }
    private var source: (any AudioSource)?
    /// How often the user chose what to listen to, the same recording again included.
    private var changes = 0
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

    /// The station whose key was down lately, or -1.
    private final class KeyingState: Sendable {
        let station = Atomic(-1)
        /// How far it stands above the noise, in tenths of a dB.
        let signalToNoise = Atomic(0)
    }
    private let keying = KeyingState()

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
            let used = listening, change = changes
            guard used == .radio else {
                await listen(to: used, change)
                await pause(unless: change)
                continue
            }
            guard !isChecking else {
                try? await Task.sleep(for: .milliseconds(200))
                continue
            }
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
            await pause(unless: change)
        }
    }

    /// Before trying again. Not if something else was chosen meanwhile.
    private func pause(unless change: Int) async {
        for _ in 0..<15 where changes == change && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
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

    /// The width of the radio's receive filter in Hz. Nil if unknown, as in other modes than CW.
    private(set) var filterWidth: Int?
    private(set) var filterError: String?

    func setFilterWidth(_ hertz: Int) async {
        guard let radio, isConnected, !isSending else { return }
        filterError = nil
        do {
            try await radio.setCWFilterWidth(hertz)
            // What the radio made of it.
            filterWidth = try await radio.cwFilterWidth()
            recorder?.note("FILTER \(filterWidth.map(String.init) ?? "?") Hz")
        } catch {
            filterError = error.localizedDescription
        }
    }

    /// Tunes the radio to a frequency in Hz, unless it is sending.
    func tune(to hertz: Int64, mode newMode: FTX1Mode?) async {
        guard let radio, isConnected, !isSending else { return }
        tuneError = nil
        do {
            try await radio.tune(to: Int(hertz), mode: newMode)
            if frequency != hertz {
                transmitReading = nil
                forgetWhoSent()
            }
            frequency = hertz
            heardHere = []
            lastSpeed = nil
            retuned.isOn.store(true, ordering: .relaxed)
            if let newMode { mode = newMode }
        } catch {
            tuneError = error.localizedDescription
        }
    }

    /// Whether the last `listen` ended early because the radio was tuned elsewhere, such as by the user.
    private(set) var wasTunedAway = false

    /// Tunes the radio to a frequency, listens there, and returns every character that was read, even if it makes no sense.
    /// It only receives, and leaves the radio on that frequency.
    ///
    /// Ends early if the radio is tuned elsewhere or disconnected, or if something is to be sent.
    /// - Parameters:
    ///   - freq: in Hz.
    ///   - timeInterval: in seconds.
    ///   - isEnough: is given what has been read so far, five times a second. Return true to stop listening.
    /// - Returns: What was read, with ` / ` between signals on different tones. Empty if there was nothing, or if the radio could not be
    ///   tuned: see `tuneError`.
    func listen(_ freq: Double, timeInterval: Int, until isEnough: (String) -> Bool = { _ in false }) async -> String {
        let hertz = Int64(freq.rounded()), clock = ContinuousClock()
        wasTunedAway = false
        guard isConnected, !isSending, !isWaiting else { return "" }
        let newMode = mode?.isCW == true ? mode : Band.usualMode(like: .CWU, at: hertz)?.radio ?? .cwU
        await tune(to: hertz, mode: newMode)
        guard tuneError == nil, frequency == hertz else { return "" }
        let end = clock.now + .seconds(timeInterval)
        var elsewhere: ContinuousClock.Instant?
        /// By tone. The decoder soon forgets those that sent only a little.
        var heard: [Int: String] = [:]
        var text: String { heard.sorted { $0.key < $1.key }.map(\.value).joined(separator: " / ") }
        // The decoder first has to notice that the radio was tuned.
        try? await Task.sleep(for: .milliseconds(500))
        while isConnected, !isSending, !isWaiting, !Task.isCancelled {
            // One reading may be from before the radio was tuned.
            if frequency == hertz {
                elsewhere = nil
                for fragment in heardHere { heard[fragment.id] = fragment.text }
            } else {
                elsewhere = elsewhere ?? clock.now
                if let elsewhere, clock.now - elsewhere > .milliseconds(1500) {
                    wasTunedAway = true
                    break
                }
            }
            if isEnough(text) || clock.now >= end { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return text
    }

    /// The user's callsign, learned from what they send. Others send it often, so the decoder should expect it.
    nonisolated private static let ownCallKey = "ownCall"
    nonisolated private static var expectedCalls: Set<String> {
        Set([UserDefaults.standard.string(forKey: ownCallKey)?.uppercased()].compactMap(\.self)).subtracting([""])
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

    /// Ends a search for signals before sending. Returns false if the radio is no longer where it was when Send was pressed,
    /// or if something else is being sent by now.
    private func endSearch() async -> Bool {
        guard SignalFinder.shared.isSearching else { return true }
        let there = frequency
        await SignalFinder.shared.stop(returning: false)
        guard frequency == there else {
            sendError = "The radio was just being tuned to another station. Check the frequency and press Send again."
            return false
        }
        return isConnected && !isSending && !isWaiting
    }

    /// Sends a message, once it is our turn. Returns true if all of it was sent.
    ///
    /// Fields such as `<call>` are filled in first. If the radio is not in a CW mode, it is changed to one.
    func send(_ template: String) async -> Bool {
        guard isConnected, !isSending, !isWaiting, await endSearch() else { return false }
        sendError = nil
        // For whoever was shown when Send was pressed, even if somebody else sends meanwhile.
        let station = answering, call = Self.call(of: station?.heard), number = MessageFields.number(contactNumber)
        guard await takeTurn(), let radio, isConnected, !isSending else { return false }
        // Their callsign may have come at the end of the over, and the report is on all of it.
        let row = call == nil ? answering : stations.first { $0.num == station?.num } ?? station
        var values = values(for: row?.heard)
        values[.call] = call ?? values[.call]
        values[.num] = number
        values[.countingNum] = number
        guard let message = fill(template, with: values) else { return false }
        return await transmit(Outgoing(message: message, template: template, number: number), with: radio)
    }

    /// Sends words as they are typed, without waiting for a turn. Returns true if all of them were sent.
    ///
    /// - Parameter next: takes the words that are ready, or returns nil if there are none. It is asked again
    ///   each time some have been sent, and the radio returns to receive once it has no more.
    func sendTyped(next: @escaping () -> String?) async -> Bool {
        guard isConnected, !isSending, !isWaiting, await endSearch(), let radio else { return false }
        sendError = nil
        let outgoing = { () -> Outgoing? in
            guard let template = next() else { return nil }
            let number = MessageFields.number(self.contactNumber)
            guard let message = self.fill(template, with: self.values(for: self.answering?.heard)) else { return nil }
            return Outgoing(message: message, template: template, number: number)
        }
        guard let first = outgoing() else { return false }
        return await transmit(first, with: radio, next: outgoing) && sendError == nil
    }

    /// A message with its fields filled in.
    private struct Outgoing {
        let message: String
        let template: String
        /// What `<num>` stood for.
        let number: String?
    }

    /// The last line of typed words, and where it was sent. More words go on the same line if nothing came between.
    private var typedLine: (text: String, frequency: Int64?)?

    /// Nil, with the reason in `sendError`, if there is nothing to put in for a field.
    private func fill(_ template: String, with values: [MessageFields.Field: String]) -> String? {
        let message = MessageFields.fill(template, with: values)
        guard let missing = MessageFields.fields(in: message).first else { return message }
        sendError = missing == .lastNum ? "No number has been sent yet for <lastnum>."
            : [.num, .countingNum].contains(missing) ? "There is no number for <\(missing.rawValue)>. Enter it in the QSO# box."
            : missing.isOwn ? "There is nothing for <\(missing.rawValue)>. Fill it in under CWnow > Settings…, My Station."
            : "No station to answer yet for <\(missing.rawValue)>. Click the number of its row, or type it."
        return nil
    }

    /// Sends `first`, and then whatever `next` returns until that is nil. Returns true if all of it was sent.
    private func transmit(_ first: Outgoing, with radio: any Transceiver, next: (() -> Outgoing?)? = nil) async -> Bool {
        isSending = true
        Speaker.shared.stop()
        sendError = nil
        transmitReading = nil
        transmitDate = Date()
        muted.isOn.store(true, ordering: .relaxed)
        var line = "", gap = "", speed = maxSpeed
        if next != nil, let typedLine, typedLine.frequency == frequency, text.hasSuffix(typedLine.text) {
            speed = sendSpeed(for: typedLine.text + first.message)
            line = typedLine.text.dropLast() + " " + first.message + "\n"
            text.removeLast(typedLine.text.count)
        } else {
            speed = sendSpeed(for: first.message)
            gap = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
            line = "TX \(speed) WPM: \(first.message)\n"
        }
        text += gap + line
        ending = (turns, gap + line, sent.indices.last)
        turns = ""
        typedLine = next == nil ? nil : (line, frequency)
        recorder?.note("TX START \(speed) WPM: \(first.message)")
        tentative = ""

        var started = "", done: [String] = []
        /// Learns from what is being sent whom it is for, and who the user is.
        func note(_ message: String) {
            started += (started.isEmpty ? "" : " ") + message
            if let call = CWDecoder.addressee(of: started, own: Self.expectedCalls.union([CWDecoder.sender(of: started)].compactMap(\.self))) {
                lastCalled = Called(call: call, date: transmitDate)
            }
            if ownDetails[.mycall]?.isEmpty != false, let call = CWDecoder.sender(of: started) { ownDetails[.mycall] = call }
        }
        func send(_ outgoing: Outgoing) async throws {
            try await radio.sendCW(outgoing.message, wordsPerMinute: Double(speed), memory: 3, onAudit: { audit in
                Task { @MainActor in self.transmitAudit = audit }
            }, onReading: { reading in
                Task { @MainActor in self.transmitReading = reading }
            })
            done.append(outgoing.message)
            let fields = MessageFields.fields(in: outgoing.template)
            guard let number = outgoing.number, !Set(fields).isDisjoint(with: [.num, .countingNum]) else { return }
            lastNumber = number
            // Not if it was changed by hand meanwhile.
            if fields.contains(.countingNum), number == MessageFields.number(contactNumber),
               let next = MessageFields.number(after: number) { contactNumber = next }
        }

        note(first.message)
        let task = Task {
            do {
                try await changeToCW(radio, for: first.message)
                if next != nil { typedLine?.frequency = frequency }
                try Task.checkCancellation()
                try await send(first)
                while !Task.isCancelled, let more = next?() {
                    let longer = line.dropLast() + " " + more.message + "\n"
                    if text.hasSuffix(line) {
                        text.removeLast(line.count)
                        line = String(longer)
                    } else { // Cleared or edited meanwhile.
                        line = "TX \(speed) WPM: \(more.message)\n"
                    }
                    text += line
                    ending?.sentLine = gap + line
                    typedLine = (line, frequency)
                    recorder?.note("TX MORE: \(more.message)")
                    note(more.message)
                    try await send(more)
                }
                try Task.checkCancellation()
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
        if !done.isEmpty {
            let words = done.joined(separator: " ").uppercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if next != nil, let last = sent.last, last.isTyped, last.frequency == frequency, last.received.isEmpty, last.tentative.isEmpty {
                sent[sent.count - 1].text += " " + words
                sent[sent.count - 1].date = Date()
            } else {
                // Decoding is paused, so nothing has been heard of the reply yet.
                let heard = stations.compactMap(\.heard).map { ($0.id, $0.text.count) }
                sent.append(Sent(text: words, frequency: frequency, date: Date(),
                                 alreadyHeard: Dictionary(heard) { first, _ in first }, isTyped: next != nil))
            }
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

    /// Listens to something else from now on. `run` starts with it after this stops the other.
    func change(listeningTo new: Listening) async {
        stopSending()
        _ = await sending?.value
        listening = new
        changes += 1
        connection = .searching
        source?.stop()
        await radio?.disconnect()
    }

    /// Reads an audio input or a recording until it ends or something else is chosen.
    private func listen(to used: Listening, _ change: Int) async {
        do {
            let name: String, new: any AudioSource
            switch used {
            case .radio: return
            case .input(let uid):
                name = FTX1Device.audioInputs().first { $0.uid == uid }?.name ?? "audio input"
                new = AudioInput(uid: uid)
            case .recording(let url):
                name = url.lastPathComponent
                // Chosen by the user, which is what allows the app to read it.
                let isOpen = url.startAccessingSecurityScopedResource()
                defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                new = try RecordingPlayer(url: url)
            }
            source = new
            defer { new.stop(); source = nil }
            let audio = try await new.start()
            guard changes == change else { return }
            (frequency, mode, tuneError) = (nil, nil, nil)
            status = ""
            connection = .listening(name)
            recorder?.note("LISTENING TO \(name)")
            let received = AudioCount(), isInput = if case .input = used { true } else { false }
            // The pitch may be anything: it is not set by a radio in a CW mode.
            let decoding = decode(audio, pitch: 700, searchWidth: 400, isKept: false, received)
            let watching = Task {
                var blocks = 0, silentPolls = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    status = signal
                    let latest = received.blocks.load(ordering: .relaxed)
                    silentPolls = latest == blocks ? silentPolls + 1 : 0
                    blocks = latest
                    if isInput, silentPolls >= 4 { new.stop() }
                }
            }
            await withTaskCancellationHandler { await decoding.value } onCancel: { decoding.cancel(); new.stop() }
            watching.cancel()
            guard changes == change, !Task.isCancelled else { return }
            guard !isInput else { throw FTX1Error.audioStopped }
            status = ""
            connection = .ended(name)
            await waitForChange(change)
        } catch {
            guard changes == change else { return }
            disconnected(error)
            // What cannot be read now will not be readable later.
            if case .recording = used { await waitForChange(change) }
        }
    }

    private func waitForChange(_ change: Int) async {
        while changes == change, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
    }

    /// Returns the radio to receive and disconnects. Call before the app quits.
    func shutDown() async {
        stopSending()
        await radio?.disconnect()
        recorder?.finish()
    }

    /// Starts to read the audio and show what was sent.
    ///
    /// - Parameter isKept: whether the audio is recorded for later checks. Not from a microphone, which may pick up
    ///   people talking.
    private func decode(_ audio: AsyncStream<AudioChunk>, pitch: Double, searchWidth: Double, isKept: Bool,
                        _ received: AudioCount) -> Task<Void, Never> {
        signal = "listening"
        recorder?.forgetRecent()
        self.pitch = pitch
        forgetWhoSent()
        textLengths = [:]
        board.stopFollowing()
        tentative = ""
        turns = ""

        retuned.isOn.store(false, ordering: .relaxed)
        return Task.detached { [weak self, muted, retuned, turn, keying, recorder] in
            var decoder: CWDecoder?
            var isPaused = false
            var gate = TransmitGate()
            var lastReport = 0
            var shown = ""
            var shownStations: [PileupDecoder.Station] = []
            var shownFragments: [PileupDecoder.Fragment] = []
            var awaited: Int?
            for await chunk in audio {
                received.blocks.add(1, ordering: .relaxed)
                recorder?.append(chunk, isPrivate: !isKept)
                if muted.isOn.load(ordering: .relaxed) {
                    keying.station.store(-1, ordering: .relaxed)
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
                    decoder = CWDecoder(sampleRate: chunk.sampleRate, pitch: pitch, searchWidth: searchWidth,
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
                let keyed = current.stationKeying
                keying.signalToNoise.store(Int(10 * (keyed.flatMap(current.signalToNoise) ?? 0)), ordering: .relaxed)
                keying.station.store(keyed ?? -1, ordering: .relaxed)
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
                let fragments = current.fragments
                if fragments != shownFragments {
                    shownFragments = fragments
                    await self?.hear(fragments)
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
    }

    private func receive(from radio: any Transceiver) async throws {
        let pitch = Double(try await radio.cwPitch())
        let audio = try await radio.startReceiving(channel: .left)
        let received = AudioCount()
        let decoding = decode(audio, pitch: pitch, searchWidth: 250, isKept: true, received)
        defer { decoding.cancel() }

        // Often enough to catch dits and dahs, but only while somebody sends.
        let metering = Task { [weak self, keying] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                let station = keying.station.load(ordering: .relaxed)
                guard station >= 0, let self, !self.isSending else { continue }
                let byEar = StrengthLog.units(signalToNoise: Double(keying.signalToNoise.load(ordering: .relaxed)) / 10)
                let meter = (try? await radio.signalStrength()) ?? 0
                guard keying.station.load(ordering: .relaxed) == station else { continue }
                self.strengths.add(max(meter, byEar), for: station)
            }
        }
        defer { metering.cancel() }

        // Polling shows tuning changes and notices when the radio is unplugged or turned off.
        var failures = 0
        var blocks = 0, silentPolls = 0, polls = 0
        radioWatts = nil
        filterWidth = nil
        defer { filterWidth = nil }
        while !Task.isCancelled {
            do {
                let hertz = Int64(try await radio.frequency())
                let mode = try await radio.mode()
                if frequency != hertz || self.mode != mode {
                    recorder?.note("TUNED \(hertz) Hz \(mode)")
                    lastSpeed = nil
                    if frequency != hertz, !isSending {
                        transmitReading = nil
                        forgetWhoSent()
                    }
                    retuned.isOn.store(true, ordering: .relaxed)
                }
                frequency = hertz
                self.mode = mode
                if polls % 10 == 0, !isSending { radioWatts = (try? await (radio as? FTX1)?.powerSetting()) ?? nil }
                // It may be changed on the radio too.
                if !isSending, polls % (radio is FTX1 ? 1 : 3) == 0 {
                    // One missed answer should not hide the choice.
                    do { filterWidth = try await radio.cwFilterWidth() } catch {}
                }
                polls += 1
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

    /// Whether what the radio receives is kept on disk for two hours.
    var keepsRecordings = UserDefaults.standard.object(forKey: "keepsRecordings") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepsRecordings, forKey: "keepsRecordings")
            recorder?.setKeepsAudio(keepsRecordings)
        }
    }
    var recordingsFolder: URL? { recorder?.folder }
    var recordingsSize: Int { recorder?.size() ?? 0 }
    func deleteRecordings() throws { try recorder?.deleteAll() }

    /// Whether the window for checking the radio is open.
    var isCheckingRadio = false
    /// Whether the port is lent to the check.
    private(set) var isChecking = false

    /// Asks the chosen radio what it can tell, without changing anything in it, and returns that as text.
    func checkRadio() async throws -> String {
        guard !isSending, !isChecking else { throw FTX1Error.alreadyTransmitting }
        isChecking = true
        defer { isChecking = false; changes += 1 }
        let used = RadioChoice.saved
        let port = used.port.isEmpty && used.model == .ftx1 ? FTX1Device.discover().first?.catPortPath ?? "" : used.port
        guard !port.isEmpty else { throw FTX1Error.noPortChosen }
        // Only one program part can use the port.
        if listening == .radio {
            connection = .searching
            changes += 1
            await radio?.disconnect()
            for _ in 0..<50 where radio != nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        let audio = FTX1Device.audioInputs().first { $0.uid == used.audio }?.name ?? (used.model == .ftx1 ? "found automatically" : "not found")
        return await RadioCheck.run(model: used.model, port: port, baud: used.baud) + "\nAudio input: \(audio)"
    }

    /// Whether the window for sending a session is open.
    var isSendingSession = false

    /// A zip file with the last minutes of audio and what was read from it.
    func session(minutes: Double, note: String) async throws -> URL {
        guard let recorder else { throw FTX1Error.emptyRecording }
        let source = switch listening {
        case .radio: "\(choice.model.name), \(frequency.map { $0.megahertz + " MHz" } ?? "not connected") \(mode.flatMap { RadioMode($0) }?.rawValue ?? "")"
        case .input(let uid): "audio input: " + (FTX1Device.audioInputs().first { $0.uid == uid }?.name ?? "not found")
        case .recording(let url): "recording: \(url.lastPathComponent)"
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let about = """
            \(note.trimmingCharacters(in: .whitespacesAndNewlines))

            CWnow \(version) (\(build)), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
            From \(source)
            """
        return try await Task.detached { try recorder.session(minutes: minutes, about: about) }.value
    }

    private func startRecorder() {
        guard recorder == nil else { return }
        do {
            recorder = try ReceiveRecorder(folder: .applicationSupportDirectory.appending(path: "Recordings")) { error in
                Task { @MainActor in CWReceiver.shared.recordingError = error.localizedDescription }
            }
            recorder?.setKeepsAudio(keepsRecordings)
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

    /// What was read since the radio was tuned here, however little, also from those cleared from the rows.
    private(set) var heardHere: [PileupDecoder.Fragment] = []
    /// How far the station sending right now stands above the noise, in dB. Nil if nobody is.
    var signalNow: Double? {
        keying.station.load(ordering: .relaxed) < 0 ? nil : Double(keying.signalToNoise.load(ordering: .relaxed)) / 10
    }
    /// Adds a line to the log that is kept with the recordings.
    func note(_ line: String) { recorder?.note(line) }
    /// Shows a reason again that tuning back has removed.
    func keepTuneError(_ reason: String) { tuneError = reason }

    private func hear(_ fragments: [PileupDecoder.Fragment]) { heardHere = fragments }

    private func show(_ latest: [PileupDecoder.Station]) {
        board.update(latest)
        for station in latest where station.text.count != textLengths[station.id] ?? 0 {
            if station.text.count > textLengths[station.id] ?? 0 { lastActive[station.id] = Date() }
            textLengths[station.id] = station.text.count
        }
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
        // What passes by during a search is neither read aloud nor part of a contact.
        let isSearching = SignalFinder.shared.isSearching
        if !isSearching { Speaker.shared.hear(finished) }
        // Final text comes well after it was sent; the rest shows what was on the screen meanwhile.
        if !finished.isEmpty { recorder?.note("RX FINAL \(finished)") }
        if !latest.isEmpty { recorder?.note("RX SHOWN \(latest)") }
        tentative = latest
        if !sent.isEmpty, !isSearching {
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
