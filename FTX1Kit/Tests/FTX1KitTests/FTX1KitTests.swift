import Foundation
import Synchronization
import Testing
@testable import FTX1Kit

@Suite struct CATTests {
    func radio(_ fake: FakeRadio, limit: TimeInterval = 60,
               onLimit: @escaping @Sendable () -> Void = {}) async throws -> FTX1 {
        let radio = try FTX1(device: FTX1Device(catPortPath: fake.path), transmitLimit: limit,
                             onTransmitLimit: onLimit)
        try await radio.connect()
        return radio
    }

    @Test func readsState() async throws {
        let radio = try await radio(FakeRadio())
        #expect(try await radio.frequency() == 7_035_000)
        #expect(try await radio.mode() == .cwL)
        #expect(try await radio.cwPitch() == 650)
        #expect(try await radio.isTransmitting() == false)
    }

    /// The same signal was heard at 649 Hz on 14.02893 MHz in USB and on 14.02958 MHz in CW-U.
    @Test func findsStationInCW() {
        #expect(FTX1Mode.usb.cw(dial: 14_028_930, tone: 650) == (.cwU, 14_029_580))
        #expect(FTX1Mode.lsb.cw(dial: 7_030_650, tone: 650) == (.cwL, 7_030_000))
        #expect(FTX1Mode.usb.cw(dial: 14_030_000, tone: nil) == (.cwU, 14_030_000))
        #expect(FTX1Mode.cwL.cw(dial: 7_030_000, tone: 700) == (.cwL, 7_030_000))
    }

    @Test func readsSMeter() async throws {
        #expect(SMeter.yaesu(0) == 0 && SMeter.yaesu(12) == 1 && SMeter.yaesu(130) == 9 && SMeter.yaesu(255) == 19)
        #expect(SMeter.icom(120) == 9 && SMeter.icom(60) == 4.5)
        #expect(try await radio(FakeRadio()).signalStrength() == 7)
    }

    @Test func rejectsOtherRadios() async throws {
        let fake = FakeRadio(id: "0761")
        await #expect(throws: FTX1Error.wrongRadio(id: "0761")) { _ = try await radio(fake) }
    }

    @Test func reportsRejectionAndTimeout() async throws {
        let radio = try await radio(FakeRadio())
        await #expect(throws: FTX1Error.rejected(command: "ZZ;")) { try await radio.query("ZZ") }
        await #expect(throws: FTX1Error.rejected(command: "ZZ1;")) { try await radio.send("ZZ1") }
        await #expect(throws: FTX1Error.timeout(command: "XX;")) { try await radio.query("XX") }
        #expect(try await radio.frequency() == 7_035_000)
    }

    @Test func keysAndUnkeys() async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        try await radio.setPTT(true)
        #expect(fake.transmit == "1")
        try await radio.setPTT(false)
        #expect(fake.transmit == "0")
    }

    @Test func unkeysWhenKeyingIsNotConfirmed() async throws {
        let fake = FakeRadio(ignoresPTT: true)
        let radio = try await radio(fake)
        await #expect(throws: FTX1Error.pttNotConfirmed) { try await radio.setPTT(true) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(fake.log.last == "TX0")
    }

    @Test func disconnectUnkeys() async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        try await radio.setPTT(true)
        await radio.disconnect()
        try await Task.sleep(for: .milliseconds(100))
        #expect(fake.transmit == "0")
        await #expect(throws: FTX1Error.notConnected) { try await radio.frequency() }
    }

    @Test func transmitLimitUnkeys() async throws {
        let fake = FakeRadio()
        try await confirmation { fired in
            let radio = try await radio(fake, limit: 0.2) { fired() }
            try await radio.setPTT(true)
            try await Task.sleep(for: .milliseconds(500))
            #expect(fake.transmit == "0")
        }
    }

    /// Text of exactly 50 characters, as on the air when the radio dropped the last one.
    @Test func sendsTextThatJustFillsMemory() async throws {
        let text = "EEEEE EE EEEEE EE EEE-E E/EEEE E EEEE EEE EEEEE EE"
        #expect(text.count == 50)
        let fake = FakeRadio()
        try await radio(fake).sendCW(text, wordsPerMinute: 60)
        #expect(fake.log.filter { $0.hasPrefix("KM3E") } == ["KM3" + text.dropLast(3), "KM3EE"])
    }

    @Test func sendsCW() async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        try await radio.sendCW("cq de\nw1aw")
        try await Task.sleep(for: .milliseconds(50))
        let steps = fake.log.filter { ["TX0", "TX1", "KY03", "KY00", "BI0", "BI1"].contains($0) || $0.hasPrefix("KM3") }
        #expect(steps == ["BI1", "KM3CQ DE W1AW", "KM3", "KY03", "TX0", "KY00", "TX0"])
        #expect(!fake.sentSteadyCarrier)
        #expect(fake.transmit == "0")
    }

    @Test(arguments: [(28.4, "KS028"), (99, nil), (2, "KS004")])
    func sendsAtRequestedSpeed(speed: Double, command: String?) async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        try await radio.sendCW("E", wordsPerMinute: speed)
        let steps = fake.log.filter { $0 == "KY03" || ($0.hasPrefix("KS") && $0.count == 5) }
        // The fake radio is set to 60 WPM, the fastest there is.
        #expect(steps == (command.map { [$0, "KY03", "KS060"] } ?? ["KY03"]))
    }

    @Test(arguments: [1, 1.03])
    func sendsWholeMessageAndNoLonger(slowness: Double) async throws {
        let fake = FakeRadio(slowness: slowness, meterSticks: true)
        let radio = try await radio(fake)
        let start = Date()
        try await radio.sendCW("CQ CQ W5GGW W5GGW")
        // 192 dits at 60 WPM.
        #expect(Date().timeIntervalSince(start) < 192 * 0.02 * 1.03 + 0.8)
        #expect(fake.transmit == "0")
        #expect(!fake.cutShort)
    }

    /// With `TX1` a steady carrier goes out, and with break-in off nothing does. Both sound right in the sidetone.
    @Test(arguments: [false, true])
    func keysThroughBreakIn(wasOn: Bool) async throws {
        let fake = FakeRadio(breakIn: wasOn)
        let radio = try await radio(fake)
        let sending = Task { try await radio.sendCW("CQ CQ DE W1AW") }
        try await Task.sleep(for: .milliseconds(400))
        #expect(fake.hasBreakIn && fake.transmit == "2")
        try await sending.value
        #expect(!fake.sentSteadyCarrier && !fake.log.contains("TX1"))
        #expect(fake.transmit == "0" && fake.hasBreakIn)
    }

    @Test func sendsNothingWithoutBreakIn() async throws {
        let fake = FakeRadio(ignoresBreakIn: true)
        let radio = try await radio(fake)
        await #expect(throws: FTX1Error.settingNotConfirmed("BK-IN")) { try await radio.sendCW("CQ") }
        #expect(!fake.log.contains("KY03") && !fake.log.contains("TX1") && fake.transmit == "0")
    }

    @Test func correctsSettingsBeforeFirstMessage() async throws {
        let fake = FakeRadio(settings: ["MX": "1", "EX020114": "2", "EX020208": "1"])
        let radio = try await radio(fake)
        let audits = Mutex<[TransmitAudit]>([])
        try await radio.sendCW("E", onAudit: { audit in audits.withLock { $0.append(audit) } })
        try await radio.sendCW("E", onAudit: { audit in audits.withLock { $0.append(audit) } })
        #expect(try await radio.powerSetting() == 5)
        let found = audits.withLock { $0 }
        #expect(found.count == 1) // Only the first message on a connection.
        #expect(found.first?.corrected == ["BK-IN on (was off)", "MOX off (was on)", "PC KEYING off (was on)",
                                           "CW MEMORY 3 to TEXT (was MESSAGE)"])
        #expect(found.first?.warnings == [] && found.first?.watts == 5)
        #expect(fake.setting("MX") == "0" && fake.setting("EX020114") == "0" && fake.setting("EX020208") == "0")
        // Everything is in order before the radio starts to send.
        #expect(fake.log.lastIndex { $0.hasPrefix("EX020208") }! < fake.log.firstIndex(of: "KY03")!)
        await radio.disconnect()
        #expect(await radio.transmitAudit == nil)
    }

    @Test func turnsBreakInOnAgain() async throws {
        let fake = FakeRadio(breakIn: true)
        let radio = try await radio(fake)
        try await radio.sendCW("E")
        try await radio.send("BI0") // As if switched off at the radio.
        try await radio.sendCW("E")
        #expect(fake.hasBreakIn && !fake.cutShort)
    }

    @Test func warnsAboutSplitAndClarifier() async throws {
        let radio = try await radio(FakeRadio(settings: ["ST": "1", "CF000": "01000", "CF001": "-0120"]))
        try await radio.sendCW("E")
        #expect(await radio.transmitAudit?.warnings == ["Split is on (14.250 MHz)", "TX clarifier is on (-120 Hz)"])
    }

    @Test func setsTheFilterWidth() async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        #expect(try await radio.cwFilterWidth() == 500)
        try await radio.setCWFilterWidth(250)
        #expect(fake.setting("SH0") == "005")
        #expect(try await radio.cwFilterWidth() == 250)
        await #expect(throws: FTX1Error.self) { try await radio.setCWFilterWidth(260) }
        // The same number means another width in SSB.
        try await radio.tune(to: 7_200_000, mode: .lsb)
        #expect(try await radio.cwFilterWidth() == nil)
        await #expect(throws: FTX1Error.self) { try await radio.setCWFilterWidth(500) }
        #expect(fake.setting("SH0") == "005")
    }

    @Test func tunes() async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        try await radio.tune(to: 14_023_000, mode: .cwU)
        #expect(try await radio.frequency() == 14_023_000)
        #expect(try await radio.mode() == .cwU)
        try await radio.tune(to: 7_035_000)
        #expect(try await radio.mode() == .cwU)
        await #expect(throws: FTX1Error.self) { try await radio.tune(to: 0) }
        #expect(try await radio.frequency() == 7_035_000)

        let sending = Task { try await radio.sendCW("CQ CQ CQ DE W1AW") }
        try await Task.sleep(for: .milliseconds(200))
        await #expect(throws: FTX1Error.alreadyTransmitting) { try await radio.tune(to: 7_040_000) }
        sending.cancel()
        _ = try? await sending.value
    }

    @Test func reportsMeters() async throws {
        let fake = FakeRadio(power: "102")
        let radio = try await radio(fake)
        let last = Mutex(TransmitReading())
        try await radio.sendCW("TEST", onReading: { reading in last.withLock { $0 = reading } })
        let reading = last.withLock { $0 }
        #expect(reading.power == 0.4 && reading.swr == 0.2 && reading.isHighSWR)
    }

    @Test func cancellingRestoresSpeed() async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        let sending = Task { try await radio.sendCW("CQ CQ CQ DE W1AW", wordsPerMinute: 20) }
        try await Task.sleep(for: .milliseconds(400))
        #expect(fake.transmit == "2")
        sending.cancel()
        await #expect(throws: CancellationError.self) { try await sending.value }
        #expect(fake.transmit == "0")
        #expect(fake.log.last { $0.hasPrefix("KS") && $0.count == 5 } == "KS060")
    }

    @Test func refusesToSendWhatItCannot() async throws {
        let fake = FakeRadio()
        let cw = try await radio(fake)
        await #expect(throws: FTX1Error.cannotSend(characters: ";é".uppercased())) { try await cw.sendCW("TX1; é") }
        let voice = FakeRadio(mode: "2")
        let usb = try await radio(voice)
        await #expect(throws: FTX1Error.notInCWMode) { try await usb.sendCW("CQ") }
        #expect(!fake.log.contains("KY03") && !voice.log.contains("KY03"))
    }

    @Test func reportsNoOutput() async throws {
        let fake = FakeRadio(power: "000")
        let radio = try await radio(fake)
        await #expect(throws: FTX1Error.noOutput) { try await radio.sendCW("CQ") }
        #expect(fake.transmit == "0")
    }

    /// Typed words are sent one at a time, and E is over before the meter can be read.
    @Test func sendsVeryShortWords() async throws {
        let radio = try await radio(FakeRadio(power: "000"))
        try await radio.sendCW("E", wordsPerMinute: 20)
    }

    @Test func cancellingStopsSending() async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        let sending = Task { try await radio.sendCW("CQ CQ CQ DE W1AW W1AW W1AW K") }
        try await Task.sleep(for: .milliseconds(400))
        #expect(fake.transmit == "2")
        sending.cancel()
        await #expect(throws: CancellationError.self) { try await sending.value }
        try await Task.sleep(for: .milliseconds(50))
        #expect(fake.transmit == "0")
        #expect(fake.log.contains("KY00"))
    }

    @Test func disconnectingStopsSending() async throws {
        let fake = FakeRadio()
        let radio = try await radio(fake)
        let sending = Task { try await radio.sendCW("CQ CQ CQ DE W1AW W1AW W1AW K") }
        try await Task.sleep(for: .milliseconds(400))
        #expect(fake.transmit == "2")
        await radio.disconnect()
        #expect(fake.transmit == "0")
        #expect(fake.log.contains("KY00"))
        await #expect(throws: (any Error).self) { try await sending.value }
    }

    @Test func dividesLongMessages() throws {
        #expect(try FTX1.messageParts("  one two  three ", longest: 7) == ["ONE TWO", "THREE"])
        #expect(try FTX1.messageParts("ABCDEFGHIJ K", longest: 4) == ["ABCD", "EFGH", "IJ K"])
        #expect(try FTX1.messageParts(" \n") == [])
    }

    @Test func releasingTheRadioUnkeys() async throws {
        let fake = FakeRadio()
        do {
            let radio = try await radio(fake)
            try await radio.setPTT(true)
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(fake.transmit == "0")
    }
}

@Suite struct SupportTests {
    @Test func matchesCodecToHub() {
        let uid = "AppleUSBAudioEngine:C-Media Electronics Inc.:USB Audio Device:2120000:2,1"
        #expect(FTX1Device.location(fromUID: uid) == 0x0212_0000)
        #expect(FTX1Device.parentHub(0x0212_0000) == 0x0210_0000)
        #expect(FTX1Device.parentHub(0x0211_0000) == 0x0210_0000)
        #expect(FTX1Device.parentHub(0x0110_0000) != 0x0210_0000)
    }

    @Test func ringWrapsAndRefusesOverflow() {
        let ring = SampleRing(capacity: 4)
        #expect(ring.write(count: 3) { Float($0) } == 3)
        var out: [Float] = []
        #expect(ring.read(count: 2) { out.append($1) } == 2)
        #expect(ring.write(count: 5) { Float(10 + $0) } == 3)
        #expect(ring.read(count: 9) { out.append($1) } == 4)
        #expect(out == [0, 1, 2, 10, 11, 12])
    }

    @Test func gateKeepsWhatFollowsTransmission() {
        var gate = TransmitGate()
        func hold(_ level: Float, _ blocks: Int) {
            for _ in 0..<blocks { gate.hold(AudioChunk(samples: Array(repeating: level, count: 480), sampleRate: 48000, position: 0)) }
        }
        hold(0.01, 3) // Before the radio has gone to transmit.
        hold(0.00006, 50)
        hold(0.02, 5) // Between two words.
        hold(0.00006, 50)
        #expect(gate.release().isEmpty)
        hold(0.00006, 10)
        hold(0.02, 90)
        #expect(gate.release() == Array(repeating: 0.02, count: 90 * 480))
        #expect(gate.release().isEmpty)
        hold(0.02, 1000)
        #expect(gate.release().count == 5 * 48000)
    }

    @Test func recorderKeepsNewestAudio() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CWnowTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: folder.appending(path: "a.wav")) // Not the recorder's.
        // Two files of 30 s are kept.
        let recorder = try ReceiveRecorder(folder: folder, minutesKept: 1, secondsPerFile: 30)
        for second in 0..<100 {
            recorder.append(AudioChunk(samples: Array(repeating: Float(second) / 200, count: 48000), sampleRate: 48000, position: 0))
            if second % 30 == 29 { Thread.sleep(forTimeInterval: 0.05) } // Names go by the clock.
        }
        recorder.note("TX START\nCQ")
        recorder.finish()
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        let recordings = names.filter { $0.hasSuffix("Z.wav") }
        #expect(names.count == 4 && recordings.count == 2 && names.contains("a.wav") && names.contains("log.txt"))
        // Seconds 60 to 90, then the last 10.
        let full = try Data(contentsOf: folder.appending(path: recordings[0])), last = try Data(contentsOf: folder.appending(path: recordings[1]))
        #expect(full.count == 44 + 30 * 24000 && last.count == 44 + 10 * 24000)
        func sample(_ data: Data, _ index: Int) -> Int16 { Int16(data[44 + 2 * index]) | Int16(data[45 + 2 * index]) << 8 }
        #expect(sample(full, 0) == Int16(Float(0.3) * 32767) && sample(last, 0) == Int16(Float(0.45) * 32767))
        #expect(try String(contentsOf: folder.appending(path: "log.txt"), encoding: .utf8).hasSuffix("  TX START⏎CQ\n"))
    }
}
