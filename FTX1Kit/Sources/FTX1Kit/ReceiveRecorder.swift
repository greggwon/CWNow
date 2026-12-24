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

    public func append(_ chunk: AudioChunk) {
        queue.async { [self] in
            // CW audio lies far below the new limit of 6 kHz, so averaging is filter enough.
            let factor = max(1, Int((chunk.sampleRate / Double(Self.rate)).rounded()))
            for sample in chunk.samples {
                sum += sample
                summed += 1
                if summed >= factor {
                    pending.append(Int16(max(-1, min(1, sum / Float(summed))) * 32767))
                    sum = 0
                    summed = 0
                }
            }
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

    /// Deletes only recordings of its own.
    private func removeOldest() throws {
        let recordings = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.wholeMatch(of: /\d{8}T\d{6}\.\d{3}Z\.wav/) != nil }.sorted()
        for name in recordings.dropLast(filesKept) {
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
