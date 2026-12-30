import AVFoundation
import Foundation
import Testing
@testable import FTX1Kit

@Suite struct RecordingPlayerTests {
    /// A second of sound with 0.2 in the left channel and 0.4 in the right.
    private func makeRecording(seconds: Double = 1) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let count = AVAudioFrameCount(8000 * seconds)
        guard count > 0 else { return url }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        for frame in 0..<Int(count) { buffer.floatChannelData![0][frame] = 0.2; buffer.floatChannelData![1][frame] = 0.4 }
        try file.write(from: buffer)
        return url
    }

    @Test func deliversEverythingThenSilenceAgainAndAgain() async throws {
        let url = try makeRecording()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = try RecordingPlayer(url: url, isAudible: false, speed: 40)
        #expect(player.duration == 1)
        for _ in 0..<2 {
            var samples: [Float] = []
            for await chunk in try await player.start() {
                #expect(chunk.position == samples.count && chunk.sampleRate == 8000)
                samples += chunk.samples
            }
            #expect(samples.count == 7 * 8000)
            #expect(samples[..<8000].allSatisfy { abs($0 - 0.3) < 0.001 })
            #expect(samples[8000...].allSatisfy { $0 == 0 })
        }
    }

    @Test func keepsPaceAndStops() async throws {
        let url = try makeRecording(seconds: 5)
        defer { try? FileManager.default.removeItem(at: url) }
        let player = try RecordingPlayer(url: url, isAudible: false)
        let audio = try await player.start(), start = ContinuousClock.now
        var count = 0
        for await chunk in audio {
            count += chunk.samples.count
            if count >= 2400 { player.stop() }
        }
        #expect((ContinuousClock.now - start) >= .milliseconds(280))
        #expect(count < 5 * 8000)
    }

    @Test func refusesWhatIsNotSound() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
        try Data("not sound".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: (any Error).self) { try RecordingPlayer(url: url) }
    }
}
