import AVFoundation
import Foundation

/// Something to listen to without controlling a radio.
public protocol AudioSource: Sendable {
    /// Ends after `stop()`, or once there is no more.
    func start() async throws -> AsyncStream<AudioChunk>
    func stop()
}

/// A microphone or other audio input of the Mac.
public final class AudioInput: AudioSource, @unchecked Sendable {
    private let uid: String
    private let lock = NSLock()
    private var receiver: ReceiveAudio?

    /// - Parameter uid: as listed by `FTX1Device.audioInputs()`.
    public init(uid: String) { self.uid = uid }

    public func start() async throws -> AsyncStream<AudioChunk> {
        try await ReceiveAudio.requestAccess()
        guard AudioHardware.deviceID(uid: uid) != nil else { throw FTX1Error.inputNotFound }
        let new = try ReceiveAudio(deviceUID: uid, channel: .left)
        lock.withLock { receiver?.stop(); receiver = new }
        return new.stream
    }

    public func stop() { lock.withLock { receiver?.stop(); receiver = nil } }
}

/// Plays a recording aloud and delivers it at the same pace.
public final class RecordingPlayer: AudioSource, @unchecked Sendable {
    /// In seconds.
    public let duration: Double
    private let file: AVAudioFile
    private let player: AVAudioPlayer?
    private let speed: Double
    private let lock = NSLock()
    private var delivery: Task<Void, Never>?

    /// Silence added at the end, so that the last words are finished as after any over.
    private static let quiet = 6.0

    /// - Parameter speed: how many times faster than real time. Only at 1 can it be heard.
    public init(url: URL, isAudible: Bool = true, speed: Double = 1) throws {
        file = try AVAudioFile(forReading: url)
        guard file.length > 0 else { throw FTX1Error.emptyRecording }
        duration = Double(file.length) / file.processingFormat.sampleRate
        // Without a loudspeaker it can still be read.
        player = isAudible && speed == 1 ? try? AVAudioPlayer(contentsOf: url) : nil
        self.speed = speed
    }

    public func start() async throws -> AsyncStream<AudioChunk> {
        stop()
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        file.framePosition = 0
        player?.currentTime = 0
        player?.play()
        let new = Task.detached(priority: .userInitiated) { [self] in
            defer { continuation.finish() }
            let rate = file.processingFormat.sampleRate, length = Int(file.length), end = length + Int(Self.quiet * rate)
            let clock = ContinuousClock(), start = clock.now
            var position = 0
            while position < end, !Task.isCancelled {
                try? await clock.sleep(for: .milliseconds(20))
                let elapsed = (clock.now - start) / .seconds(1)
                let target = min(end, Int(elapsed * speed * rate))
                while position < target, !Task.isCancelled {
                    let count = min(4096, target - position)
                    let samples = position < length ? read(min(count, length - position)) : [Float](repeating: 0, count: count)
                    // A damaged file may end early.
                    guard !samples.isEmpty else { position = max(position, length); break }
                    continuation.yield(AudioChunk(samples: samples, sampleRate: rate, position: position))
                    position += samples.count
                }
            }
        }
        lock.withLock { delivery = new }
        return stream
    }

    public func stop() {
        lock.withLock { delivery?.cancel(); delivery = nil }
        player?.stop()
    }

    /// The next frames, with all channels mixed into one.
    private func read(_ count: Int) -> [Float] {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
              (try? file.read(into: buffer, frameCount: AVAudioFrameCount(count))) != nil,
              let data = buffer.floatChannelData else { return [] }
        let channels = Int(file.processingFormat.channelCount)
        return (0..<Int(buffer.frameLength)).map { frame in
            (0..<channels).reduce(Float(0)) { $0 + data[$1][frame] } / Float(channels)
        }
    }

    deinit { stop() }
}
