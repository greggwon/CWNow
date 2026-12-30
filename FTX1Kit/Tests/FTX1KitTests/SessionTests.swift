import AVFoundation
import Foundation
import Testing
@testable import FTX1Kit

@Suite struct SessionTests {
    private func unzip(_ url: URL) throws -> URL {
        let place = url.deletingLastPathComponent(), task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        task.arguments = ["-x", "-k", url.path, place.path]
        try task.run()
        task.waitUntilExit()
        return place.appending(path: url.deletingPathExtension().lastPathComponent)
    }

    /// The tone and length must survive, whatever the rate of the input.
    @Test(arguments: [8000.0, 24000, 44100, 48000])
    func keepsPrivateAudioInMemoryOnly(rate: Double) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = try ReceiveRecorder(folder: folder)
        #expect(throws: FTX1Error.emptyRecording) { try recorder.session(minutes: 2, about: "") }
        recorder.note("RX FINAL CQ DE K5XYZ")
        let count = Int(3 * rate)
        let tone = (0..<count).map { Float(0.5 * sin(2 * .pi * 600 * Double($0) / rate)) }
        for start in stride(from: 0, to: count, by: 480) {
            recorder.append(AudioChunk(samples: Array(tone[start..<min(start + 480, count)]), sampleRate: rate, position: start), isPrivate: true)
        }
        recorder.finish()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["log.txt"])

        let zip = try recorder.session(minutes: 2, about: "S sent as I E")
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        let files = try unzip(zip)
        let audio = try AVAudioFile(forReading: files.appending(path: "audio.wav"))
        #expect(abs(Double(audio.length) / 12000 - 3) < 0.01)
        let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
        try audio.read(into: buffer)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        let crossings = zip2(samples).count { $0 < 0 && $1 >= 0 }
        #expect(abs(crossings - 1800) <= 5)
        #expect(try String(contentsOf: files.appending(path: "decoded.txt"), encoding: .utf8).hasSuffix("RX FINAL CQ DE K5XYZ"))
        #expect(try String(contentsOf: files.appending(path: "about.txt"), encoding: .utf8).hasPrefix("S sent as I E\n"))
    }

    private func zip2(_ samples: UnsafeBufferPointer<Float>) -> [(Float, Float)] { Array(Swift.zip(samples, samples.dropFirst())) }

    @Test func keepsOrDeletesAsAsked() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = try ReceiveRecorder(folder: folder)
        let chunk = AudioChunk(samples: [Float](repeating: 0.1, count: 48000), sampleRate: 48000, position: 0)
        recorder.setKeepsAudio(false)
        recorder.append(chunk)
        recorder.finish()
        #expect(recorder.size() == 0)
        recorder.setKeepsAudio(true)
        recorder.append(chunk)
        recorder.finish()
        #expect(recorder.size() == 24044)
        let other = folder.appending(path: "mine.wav")
        try Data([1]).write(to: other)
        try recorder.deleteAll()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["mine.wav"])
        #expect(throws: FTX1Error.emptyRecording) { try recorder.session(minutes: 2, about: "") }
    }
}
