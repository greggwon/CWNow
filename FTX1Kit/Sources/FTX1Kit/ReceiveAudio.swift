import AVFoundation
import CoreAudio
import Synchronization

/// A block of mono receive audio.
public struct AudioChunk: Sendable {
    /// Samples in -1...1.
    public let samples: [Float]
    public let sampleRate: Double
    /// Index of the first sample since the stream started. A jump means samples were dropped.
    public let position: Int
}

/// Which codec channel to take receive audio from.
public enum AudioChannel: Int, Sendable { case left = 0, right = 1 }

/// Captures receive audio and delivers it in roughly 10 ms chunks.
final class ReceiveAudio: @unchecked Sendable {
    let stream: AsyncStream<AudioChunk>
    private let io: AudioIO
    private let timer: DispatchSourceTimer
    private let continuation: AsyncStream<AudioChunk>.Continuation

    private final class State: @unchecked Sendable {
        let ring: SampleRing
        let dropped = Atomic<Int>(0)
        var position = 0 // Only used on the delivery queue.
        init(capacity: Int) { ring = SampleRing(capacity: capacity) }
    }

    static func requestAccess() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw FTX1Error.microphoneAccessDenied
        }
    }

    init(deviceUID: String, channel: AudioChannel) throws {
        guard let device = AudioHardware.deviceID(uid: deviceUID) else { throw FTX1Error.codecNotFound }
        let rate = try AudioHardware.sampleRate(device)
        let state = State(capacity: Int(rate))
        // About ten seconds; if the consumer stalls longer, the oldest audio is lost.
        let (stream, continuation) = AsyncStream.makeStream(
            of: AudioChunk.self, bufferingPolicy: .bufferingNewest(1000))
        self.stream = stream
        self.continuation = continuation

        let wanted = channel.rawValue
        io = try AudioIO(device: device) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            var first = 0
            for buffer in buffers {
                let channels = Int(buffer.mNumberChannels)
                defer { first += channels }
                guard wanted >= first, wanted < first + channels,
                      let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
                let offset = wanted - first
                let accepted = state.ring.write(count: frames) { data[$0 * channels + offset] }
                if accepted < frames { state.dropped.add(frames - accepted, ordering: .relaxed) }
            }
        }

        timer = DispatchSource.makeTimerSource(
            queue: DispatchQueue(label: "FTX1Kit.receive", qos: .userInitiated))
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        timer.setEventHandler {
            let count = state.ring.count
            guard count > 0 else { return }
            var samples = [Float](repeating: 0, count: count)
            _ = state.ring.read(count: count) { samples[$0] = $1 }
            continuation.yield(AudioChunk(samples: samples, sampleRate: rate, position: state.position))
            state.position += count + state.dropped.exchange(0, ordering: .relaxed)
        }
        timer.resume()
    }

    func stop() {
        io.stop()
        timer.cancel()
        continuation.finish()
    }

    deinit { stop() }
}
