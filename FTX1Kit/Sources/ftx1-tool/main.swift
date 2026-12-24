import AVFoundation
import FTX1Kit
import Foundation
import MorseKit
import Synchronization

let usage = """
usage: ftx1-tool status             show the radio's ports and settings
       ftx1-tool listen [seconds]   measure receive audio on both channels
       ftx1-tool decode [seconds]   print the Morse code being received
       ftx1-tool record <file.wav> [seconds]
       ftx1-tool decode-file <file.wav> [pitch]
       ftx1-tool survey <folder> <seconds> <from kHz> <to kHz> [step Hz]
                                    tune through CWnow, record each frequency, then tune back
       ftx1-tool ptt-test           TRANSMITS: key for one second in the current mode
"""

func decibels(_ value: Float) -> String { String(format: "%6.1f dBFS", 20 * log10(max(value, 1e-7))) }

func status(_ radio: FTX1) async throws {
    print("CAT port:   \(radio.device.catPortPath)")
    print("Audio:      \(radio.device.audioDeviceUID ?? "not found")")
    print("Frequency:  \(try await radio.frequency()) Hz")
    print("Mode:       \(try await radio.mode())")
    print("CW pitch:   \(try await radio.cwPitch()) Hz")
    print("Transmit:   \(try await radio.isTransmitting())")
    let timeout = Int(try await radio.query("EX030112")) ?? 0
    print("Radio TOT:  \(timeout == 0 ? "OFF" : "\(timeout) min")")
}

func listen(_ radio: FTX1, seconds: Double) async throws {
    for channel in [AudioChannel.left, .right] {
        var samples: [Float] = []
        var rate = 48000.0
        var gaps = 0
        for await chunk in try await radio.startReceiving(channel: channel) {
            if chunk.position != samples.count + gaps { gaps = chunk.position - samples.count }
            samples += chunk.samples
            rate = chunk.sampleRate
            if Double(samples.count) >= seconds * rate { break }
        }
        await radio.stopReceiving()
        let peak = samples.map(abs).max() ?? 0
        let rms = sqrt(samples.map { $0 * $0 }.reduce(0, +) / Float(max(samples.count, 1)))
        print("\(channel): \(samples.count) samples at \(Int(rate)) Hz, "
            + "rms \(decibels(rms)), peak \(decibels(peak)), dropped \(gaps)")
    }
}

func decode(_ radio: FTX1, seconds: Double) async throws {
    let pitch = Double(try await radio.cwPitch())
    var decoder: CWDecoder?
    for await chunk in try await radio.startReceiving() {
        if decoder == nil { decoder = CWDecoder(sampleRate: chunk.sampleRate, pitch: pitch) }
        let text = decoder!.process(chunk.samples)
        if !text.isEmpty {
            print(text, terminator: "")
            fflush(stdout)
        }
        if Double(chunk.position) >= seconds * chunk.sampleRate { break }
    }
    await radio.stopReceiving()
    if let decoder {
        print(decoder.tentativeText, terminator: "")
        let speed = decoder.wordsPerMinute.map { "\(Int($0.rounded())) WPM" } ?? "speed unknown"
        print("\n[tone \(Int(decoder.toneFrequency)) Hz, \(speed), signal: \(decoder.hasSignal)]")
    }
}

func record(_ radio: FTX1, path: String, seconds: Double) async throws {
    var file: AVAudioFile?
    var isComplete = false
    let audio = try await radio.startReceiving()
    let latest = Mutex(Date())
    // An unplugged radio delivers no more audio, but does not end the stream either.
    let watch = Task {
        while true {
            try await Task.sleep(for: .milliseconds(500))
            if latest.withLock({ $0.timeIntervalSinceNow }) < -3 { return await radio.stopReceiving() }
        }
    }
    defer { watch.cancel() }
    for await chunk in audio {
        latest.withLock { $0 = Date() }
        let format = AVAudioFormat(standardFormatWithSampleRate: chunk.sampleRate, channels: 1)!
        if file == nil { file = try AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: format.settings) }
        let count = AVAudioFrameCount(chunk.samples.count)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        buffer.floatChannelData![0].update(from: chunk.samples, count: chunk.samples.count)
        try file!.write(from: buffer)
        isComplete = Double(chunk.position) >= seconds * chunk.sampleRate
        if isComplete { break }
    }
    await radio.stopReceiving()
    guard isComplete else { throw FTX1Error.audioStopped }
}

/// CAT commands by way of a running CWnow, which holds the radio's port.
final class AppCAT: Sendable {
    private let socket: Int32

    init?(port: UInt16 = CATServer.defaultPort) {
        socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var limit = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        guard result == 0 else { close(socket); return nil }
    }

    deinit { close(socket) }

    /// Sends commands, each with its semicolon, and returns one reply.
    func ask(_ commands: String) -> String? {
        _ = commands.withCString { write(socket, $0, strlen($0)) }
        var reply = "", byte: UInt8 = 0
        while read(socket, &byte, 1) == 1 {
            reply.append(Character(UnicodeScalar(byte)))
            if byte == UInt8(ascii: ";") { return reply }
        }
        return nil
    }

    /// Tunes and returns true once the radio confirms it.
    func tune(_ hertz: Int) -> Bool {
        let command = String(format: "FA%09d;", hertz)
        return ask(command + "FA;") == command
    }
}

/// Where `survey` may tune: the CW ends of 40 m and 20 m, clear of FT8.
func maySurvey(_ hertz: Int) -> Bool {
    let isFT8 = (7_073_500...7_077_500).contains(hertz) || (14_073_500...14_077_500).contains(hertz)
    return !isFT8 && ((7_000_000...7_100_000).contains(hertz) || (14_000_000...14_150_000).contains(hertz))
}

func survey(_ radio: FTX1, _ app: AppCAT, folder: String, seconds: Double, from: Int, to: Int, step: Int) async throws {
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    guard let start = app.ask("FA;"), let home = Int(start.dropFirst(2).dropLast()),
          let mode = app.ask("MD0;"), mode.hasPrefix("MD0") else { return print("The radio did not answer through CWnow") }
    print("Starting from \(home) Hz")
    // However this ends, go back to where the operator was.
    @Sendable func restore() {
        let done = (0..<3).contains { _ in app.tune(home) }
        print(done ? "Back on \(home) Hz" : "WARNING: could not return to \(home) Hz")
    }
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    let sources = [SIGINT, SIGTERM].map { DispatchSource.makeSignalSource(signal: $0, queue: .global()) }
    for source in sources {
        source.setEventHandler { restore(); exit(130) }
        source.resume()
    }
    defer {
        for source in sources { source.cancel() }
        restore()
    }
    for hertz in stride(from: from, through: to, by: step) where maySurvey(hertz) {
        var isTuned = app.tune(hertz)
        if !isTuned {
            try await Task.sleep(for: .seconds(1))
            isTuned = app.tune(hertz)
        }
        let nowIn = app.ask("MD0;")
        guard isTuned, nowIn == mode else {
            return print("Stopped at \(hertz) Hz: tuned \(isTuned), mode \(nowIn ?? "unknown")")
        }
        try await Task.sleep(for: .milliseconds(150)) // Lets the receiver settle.
        let path = "\(folder)/\(hertz).wav"
        do {
            try await record(radio, path: path, seconds: seconds)
        } catch {
            try? FileManager.default.removeItem(atPath: path)
            return print("Stopped at \(hertz) Hz: \(error.localizedDescription)")
        }
        guard app.ask("FA;") == String(format: "FA%09d;", hertz) else {
            try? FileManager.default.removeItem(atPath: path)
            return print("Stopped at \(hertz) Hz: someone turned the dial")
        }
    }
}

func decodeFile(path: String, pitch: Double) throws {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: buffer)
    let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    var decoder = CWDecoder(sampleRate: file.processingFormat.sampleRate, pitch: pitch)
    var turns: [String] = []
    // In short steps, as live, because only the turns completed last are kept.
    for start in stride(from: 0, to: samples.count, by: 4800) {
        _ = decoder.process(Array(samples[start..<min(start + 4800, samples.count)]))
        turns += decoder.finishedTurns
    }
    _ = decoder.pause()
    print((turns + decoder.finishedTurns).joined(separator: "\n"))
    print("[tone \(Int(decoder.toneFrequency)) Hz, \(decoder.wordsPerMinute.map { Int($0.rounded()) } ?? 0) WPM]")
    for station in decoder.stations {
        print(String(format: "  %.1f Hz: ", station.toneFrequency) + (station.sender.map { $0 + ": " } ?? "") + station.text)
    }
}

func pttTest(_ radio: FTX1) async throws {
    print("Keying in \(try await radio.mode()) on \(try await radio.frequency()) Hz")
    try await radio.setPTT(true)
    print("Transmit:   \(try await radio.isTransmitting())")
    try? await Task.sleep(for: .seconds(1))
    try await radio.setPTT(false)
    print("Transmit:   \(try await radio.isTransmitting())")
}

let arguments = CommandLine.arguments.dropFirst()
guard let command = arguments.first, ["status", "listen", "decode", "record", "decode-file", "rows", "overs", "survey", "ptt-test"].contains(command) else {
    print(usage)
    exit(2)
}

let parameters = Array(arguments.dropFirst())
if ["record", "decode-file"].contains(command) && parameters.isEmpty || command == "survey" && parameters.count < 4 {
    print(usage)
    exit(2)
}

do {
    if command == "rows" {
        // How steady the rows are: how often text that was shown leaves its row, other than the newest 40 characters.
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: parameters[0]))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        var decoder = CWDecoder(sampleRate: file.processingFormat.sampleRate, pitch: 650), board = StationBoard(count: 8)
        var shown = board.slots.map(\.line), jumps = 0
        // Further parameters: when the radio was tuned, in seconds.
        var tunings = parameters.dropFirst(2).compactMap(Double.init)
        for start in stride(from: 0, to: samples.count, by: 1200) {
            if let next = tunings.first, Double(start) / file.processingFormat.sampleRate >= next {
                tunings.removeFirst()
                _ = decoder.retune()
            }
            _ = decoder.process(Array(samples[start..<min(start + 1200, samples.count)]))
            board.update(decoder.stations)
            for slot in board.slots {
                let old = shown[slot.num], new = slot.line
                if old.count > 8, !new.hasPrefix(old.dropLast(min(40, old.count - 4))) {
                    jumps += 1
                    if parameters.count > 1 { print(String(format: "%.1f row %d", Double(start) / file.processingFormat.sampleRate, slot.num + 1), "\n   ", old.suffix(90), "\n   ", new.suffix(90)) }
                }
                shown[slot.num] = new
            }
        }
        print("jumps", jumps)
        for slot in board.slots where slot.heard != nil { print(slot.num + 1, slot.heard?.callsign ?? "-", Int(slot.heard!.toneFrequency), "|", slot.line) }
        exit(0)
    }
    if command == "overs" {
        // When the decoder takes each over to have ended, for "send when they stop".
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: parameters[0]))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        let rate = file.processingFormat.sampleRate
        var decoder = CWDecoder(sampleRate: rate, pitch: 650), sending: Int?, ended = 0.0
        for start in stride(from: 0, to: samples.count, by: Int(rate / 50)) {
            _ = decoder.process(Array(samples[start..<min(start + Int(rate / 50), samples.count)]))
            let now = Double(start) / rate
            if let station = sending {
                if !decoder.isSending(station) {
                    let text = decoder.stations.first { $0.toneID == station }.map { _ in
                        decoder.stations.filter { $0.toneID == station }.max { !$0.isHeard && $1.isHeard }!.text } ?? ""
                    print(String(format: "%7.2f stopped  ", now) + text.suffix(40).replacingOccurrences(of: "\n", with: "|"))
                    (sending, ended) = (nil, now)
                }
            } else if let station = decoder.stationSending {
                sending = station
                print(String(format: "%7.2f sending  (%.2f s later)", now, now - ended))
            }
        }
        exit(0)
    }
    if command == "decode-file" {
        try decodeFile(path: parameters[0], pitch: parameters.dropFirst().first.flatMap(Double.init) ?? 650)
        exit(0)
    }
    let radio = try FTX1(transmitLimit: 5)
    if command == "survey" {
        let numbers = parameters.dropFirst().compactMap(Double.init)
        guard numbers.count >= 3, numbers[0] > 0, numbers.count < 4 || numbers[3] >= 10 else { print(usage); exit(2) }
        guard let app = AppCAT() else { print("Start CWnow first: the survey tunes through it."); exit(1) }
        try await survey(radio, app, folder: parameters[0], seconds: numbers[0], from: Int((numbers[1] * 1000).rounded()),
                         to: Int((numbers[2] * 1000).rounded()), step: numbers.count > 3 ? Int(numbers[3]) : 400)
        exit(0)
    }
    // Ctrl-C must not leave the transmitter keyed.
    signal(SIGINT, SIG_IGN)
    let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    interrupt.setEventHandler { Task { await radio.disconnect(); exit(130) } }
    interrupt.resume()

    try await radio.connect()
    do {
        switch command {
        case "status": try await status(radio)
        case "listen": try await listen(radio, seconds: arguments.dropFirst().first.flatMap(Double.init) ?? 3)
        case "decode": try await decode(radio, seconds: arguments.dropFirst().first.flatMap(Double.init) ?? 60)
        case "record": try await record(radio, path: parameters[0],
                                        seconds: parameters.dropFirst().first.flatMap(Double.init) ?? 60)
        default: try await pttTest(radio)
        }
    } catch {
        await radio.disconnect()
        throw error
    }
    await radio.disconnect()
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
