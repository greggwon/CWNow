import CoreAudio
import Foundation

/// Thin wrappers over CoreAudio HAL properties.
enum AudioHardware {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func deviceIDs() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func deviceID(uid: String) -> AudioObjectID? {
        deviceIDs().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    static func sampleRate(_ id: AudioObjectID) throws -> Double {
        var address = address(kAudioDevicePropertyNominalSampleRate)
        var rate = 0.0
        var size = UInt32(MemoryLayout<Double>.size)
        try check(AudioObjectGetPropertyData(id, &address, 0, nil, &size, &rate), "sample rate query")
        return rate
    }

    static func check(_ status: OSStatus, _ operation: String) throws {
        if status != noErr { throw FTX1Error.audio(operation: operation, status: status) }
    }
}

/// A running HAL IO callback on one device.
final class AudioIO {
    private let device: AudioObjectID
    private var procID: AudioDeviceIOProcID?

    /// `block` runs on CoreAudio's realtime thread: it must not lock, allocate or block.
    init(device: AudioObjectID, block: @escaping AudioDeviceIOBlock) throws {
        self.device = device
        try AudioHardware.check(
            AudioDeviceCreateIOProcIDWithBlock(&procID, device, nil, block), "setup")
        let status = AudioDeviceStart(device, procID)
        if status != noErr {
            stop()
            throw FTX1Error.audio(operation: "start", status: status)
        }
    }

    func stop() {
        guard let procID else { return }
        AudioDeviceStop(device, procID)
        AudioDeviceDestroyIOProcID(device, procID)
        self.procID = nil
    }

    deinit { stop() }
}
