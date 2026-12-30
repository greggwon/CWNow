import Foundation

/// Keeps the last couple of hours of receive audio on disk, with a log of what happened when,
/// so that doubtful copy can be checked against what was really sent.
///
/// Audio is in one-minute WAV files of 12 kHz, 16-bit mono, 1.4 MB each, named after the UTC time
/// they start at. Everything else is in `log.txt`, one timed line per event.
public final class ReceiveRecorder: @unchecked Sendable {
    public let folder: URL
    private let queue = DispatchQueue(label: "FTX1Kit.recorder", qos: .utility)
    private let filesKept: Int
    private let samplesPerFile: Int
    private static let rate = 12000
    private static let headerSize = 44
    private static let mostLog = 2_000_000

    // Everything below is only used on `queue`.
    private var file: FileHandle?
    private var written = 0
    private var pending: [Int16] = []
    /// Input samples not yet averaged into one of the output.
    private var sum: Float = 0
    private var summed = 0
    /// How much of the next output sample has come in.
    private var phase = 0.0
    private var keepsAudio = true
    /// The newest audio, only in memory, for `session(minutes:about:)`.
    private var recent: [Int16] = []
    private var recentEnd = Date.distantPast
    private static let mostRecent = 10 * 60 * rate
    private var hasFailed = false
    private let onFailure: @Sendable (Error) -> Void

    public init(folder: URL, minutesKept: Int = 120, secondsPerFile: Int = 60,
                onFailure: @escaping @Sendable (Error) -> Void = { _ in }) throws {
        self.folder = folder
        self.onFailure = onFailure
        filesKept = max(1, minutesKept * 60 / secondsPerFile)
        samplesPerFile = secondsPerFile * Self.rate
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? close() }

    /// - Parameter isPrivate: keeps it in memory only, as for a microphone, which may pick up people talking.
    public func append(_ chunk: AudioChunk, isPrivate: Bool = false) {
        let now = Date()
        queue.async { [self] in
            // CW audio lies far below the new limit of 6 kHz, so averaging is filter enough.
            let step = Double(Self.rate) / chunk.sampleRate
            var new: [Int16] = []
            for sample in chunk.samples {
                sum += sample
                summed += 1
                phase += step
                guard phase > 1 - 1e-6 else { continue }
                let value = Int16(max(-1, min(1, sum / Float(summed))) * 32767)
                while phase > 1 - 1e-6 { new.append(value); phase -= 1 }
                sum = 0
                summed = 0
            }
            // What was heard before a pause has nothing to do with this.
            if now.timeIntervalSince(recentEnd) > 5 { recent.removeAll() }
            recentEnd = now
            recent += new
            // Now and then, as it moves everything.
            if recent.count > Self.mostRecent + 60 * Self.rate { recent.removeFirst(recent.count - Self.mostRecent) }
            guard keepsAudio, !isPrivate else { return }
            pending += new
            if pending.count >= Self.rate { attempt(flush) } // Every second.
        }
    }

    /// Adds a line to the log, with the time.
    public func note(_ text: String) {
        let now = Date()
        queue.async { [self] in
            attempt { try log(Self.stamp(now, "yyyy-MM-dd HH:mm:ss.SSS") + "  " + text.replacingOccurrences(of: "\n", with: "⏎") + "\n") }
        }
    }

    /// Whether audio is written to the folder. What was written before stays.
    public func setKeepsAudio(_ keeps: Bool) {
        queue.async { [self] in
            if !keeps { attempt { try flush(); try close() } }
            keepsAudio = keeps
        }
    }

    /// Starts afresh, as what comes next is from somewhere else.
    public func forgetRecent() { queue.async { [self] in recent.removeAll() } }

    /// Deletes the recordings and the log, also what is only in memory.
    public func deleteAll() throws {
        try queue.sync {
            pending.removeAll()
            recent.removeAll()
            try close()
            for name in try recordings() + ["log.txt"] {
                let url = folder.appending(path: name)
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            }
        }
    }

    /// Bytes used by the recordings and the log.
    public func size() -> Int {
        queue.sync {
            (((try? recordings()) ?? []) + ["log.txt"]).reduce(0) { total, name in
                total + ((try? folder.appending(path: name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
    }

    /// Puts the newest audio, and the log of that time, into one zip file to send to somebody.
    ///
    /// - Parameter about: text to go with it.
    public func session(minutes: Double, about: String) throws -> URL {
        let (samples, end, log) = queue.sync {
            (Array(recent.suffix(Int(minutes * 60) * Self.rate)), recentEnd,
             (try? String(contentsOf: folder.appending(path: "log.txt"), encoding: .utf8)) ?? "")
        }
        guard !samples.isEmpty else { throw FTX1Error.emptyRecording }
        let start = end.addingTimeInterval(-Double(samples.count) / Double(Self.rate))
        let name = "CWnow " + Self.stamp(start, "yyyy-MM-dd HHmm'Z'")
        // Text comes some time after the audio it was read from.
        let from = Self.stamp(start, "yyyy-MM-dd HH:mm:ss"), to = Self.stamp(end.addingTimeInterval(20), "yyyy-MM-dd HH:mm:ss")
        let lines = log.split(separator: "\n").filter { $0.prefix(19) >= from && $0.prefix(19) <= to }

        let place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let files = place.appending(path: name)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: files) }
        try (Self.header(samples: samples.count) + samples.withUnsafeBytes { Data($0) }).write(to: files.appending(path: "audio.wav"))
        try Data(lines.joined(separator: "\n").utf8).write(to: files.appending(path: "decoded.txt"))
        try Data("\(about)\nAudio from \(Self.stamp(start, "yyyy-MM-dd HH:mm:ss.SSS")) UTC\n".utf8).write(to: files.appending(path: "about.txt"))

        // The system makes a zip file of a folder that is to be uploaded.
        let zip = place.appending(path: name + ".zip")
        var problem: NSError?, copying: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(readingItemAt: files, options: .forUploading, error: &problem) { url in
            copying = Result { try FileManager.default.copyItem(at: url, to: zip) }
        }
        if let problem { throw problem }
        try copying.get()
        return zip
    }

    /// Writes out what is left and closes the file. Recording starts a new one if more arrives.
    public func finish() {
        queue.sync { attempt { try flush(); try close() } }
    }

    private func attempt(_ work: () throws -> Void) {
        guard !hasFailed else { return pending.removeAll() }
        do { try work() } catch {
            hasFailed = true // A full disk will not get better by trying a hundred times a second.
            pending.removeAll()
            onFailure(error)
        }
    }

    private func flush() throws {
        while !pending.isEmpty {
            if file == nil { try open() }
            let count = min(pending.count, samplesPerFile - written)
            try file?.write(contentsOf: pending.prefix(count).withUnsafeBytes { Data($0) })
            pending.removeFirst(count)
            written += count
            if written >= samplesPerFile { try close() }
        }
    }

    private func open() throws {
        let start = Date().addingTimeInterval(-Double(pending.count) / Double(Self.rate))
        let url = folder.appending(path: Self.stamp(start, "yyyyMMdd'T'HHmmss.SSS'Z'") + ".wav")
        try Self.header(samples: 0).write(to: url)
        file = try FileHandle(forWritingTo: url)
        try file?.seekToEnd()
        written = 0
        try removeOldest()
    }

    private func close() throws {
        guard let open = file else { return }
        file = nil
        try open.seek(toOffset: 0)
        try open.write(contentsOf: Self.header(samples: written))
        try open.close()
    }

    /// Only recordings of its own, the oldest first.
    private func recordings() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.wholeMatch(of: /\d{8}T\d{6}\.\d{3}Z\.wav/) != nil }.sorted()
    }

    private func removeOldest() throws {
        for name in try recordings().dropLast(filesKept) {
            try FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    private func log(_ line: String) throws {
        let url = folder.appending(path: "log.txt")
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        if try handle.seekToEnd() > Self.mostLog {
            // Keep the newer half.
            let kept = try Data(contentsOf: url).suffix(Self.mostLog / 2)
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: kept)
        }
        try handle.write(contentsOf: Data(line.utf8))
    }

    private static func stamp(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    private static func header(samples: Int) -> Data {
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: text.utf8) }
        func add32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
        func add16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
        add("RIFF"); add32(36 + samples * 2); add("WAVEfmt "); add32(16)
        add16(1); add16(1); add32(rate); add32(rate * 2); add16(2); add16(16)
        add("data"); add32(samples * 2)
        return data
    }
}
