import CoreAudio
import Foundation

/// Plays mono audio into the radio's USB modulation input.
///
/// `play` must not be called concurrently; `FTX1` allows one transmission at a time.
final class TransmitAudio: @unchecked Sendable {
    let sampleRate: Double
    private let ring: SampleRing
    private let io: AudioIO
    private let bufferFrames: Int

    init(deviceUID: String) throws {
        guard let device = AudioHardware.deviceID(uid: deviceUID) else { throw FTX1Error.codecNotFound }
        sampleRate = try AudioHardware.sampleRate(device)
        let ring = SampleRing(capacity: Int(sampleRate / 2))
        self.ring = ring

        var address = AudioHardware.address(kAudioDevicePropertyBufferFrameSize)
        var frames: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        try AudioHardware.check(
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, &frames), "buffer size query")
        bufferFrames = Int(frames)

        io = try AudioIO(device: device) { _, _, _, output, _ in
            // HAL output buffers arrive zeroed, so an empty ring plays silence.
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            guard let first = buffers.first, first.mNumberChannels > 0 else { return }
            let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * Int(first.mNumberChannels))
            _ = ring.read(count: frames) { frame, value in
                for buffer in buffers {
                    let channels = Int(buffer.mNumberChannels)
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    for channel in 0..<channels { data[frame * channels + channel] = value }
                }
            }
        }
    }

    /// Returns once the samples have been handed to the device and had time to play out.
    func play(_ samples: [Float]) async throws {
        var offset = 0
        while offset < samples.count {
            let start = offset
            offset += ring.write(count: samples.count - start) { max(-1, min(1, samples[start + $0])) }
            try await Task.sleep(for: .milliseconds(20))
        }
        // If the device disappears the ring never drains, so give up after its full length.
        let deadline = Date().addingTimeInterval(Double(ring.capacity) / sampleRate + 0.5)
        while ring.count > 0 {
            if Date() > deadline { throw FTX1Error.audio(operation: "playback", status: -1) }
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .seconds(Double(2 * bufferFrames) / sampleRate + 0.02))
    }

    func stop() { io.stop() }
}
