import CoreAudio
import Foundation
import IOKit
import IOKit.serial

/// The USB endpoints of one connected FTX-1.
///
/// The radio contains a USB hub with a CP2105 dual UART and a C-Media audio codec.
/// CAT uses the UART's "Enhanced" port. The "Standard" port carries hardware
/// PTT/keying on RTS/DTR, and is never opened by this library, because opening
/// a port can raise those lines.
public struct FTX1Device: Sendable, Equatable {
    /// CAT-1, for example `/dev/cu.usbserial-01A98A6C0`.
    public let catPortPath: String
    /// CAT-2, if present. For reference only.
    public let standardPortPath: String?
    /// CoreAudio UID of the codec, or nil if it was not found.
    public let audioDeviceUID: String?

    public init(catPortPath: String, standardPortPath: String? = nil, audioDeviceUID: String? = nil) {
        self.catPortPath = catPortPath
        self.standardPortPath = standardPortPath
        self.audioDeviceUID = audioDeviceUID
    }

    /// Finds candidate radios by USB identity. `FTX1.connect()` confirms the model over CAT.
    public static func discover() -> [FTX1Device] {
        let ports = cp2105Ports()
        let codecs = codecUIDs()
        return ports.filter { $0.interface == 0 }.map { cat in
            let standard = ports.first { $0.interface == 1 && $0.location == cat.location }
            // Prefer the codec on the radio's own hub, so another C-Media dongle is not picked.
            let codec = codecs.first { codec in
                codec.location.map { parentHub($0) == parentHub(cat.location) } ?? false
            }
            return FTX1Device(catPortPath: cat.path, standardPortPath: standard?.path,
                              audioDeviceUID: codec?.uid)
        }
    }

    /// Serial ports that may lead to a radio. A Yaesu radio's "Standard" port is left out, because
    /// opening it can key the transmitter.
    public static func serialPorts() -> [String] {
        let hazards = Set(cp2105Ports().filter { $0.interface != 0 }.map(\.path))
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var paths: [String] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let path = IORegistryEntryCreateCFProperty(service, kIOCalloutDeviceKey as CFString, nil, 0)?.takeRetainedValue() as? String {
                paths.append(path)
            }
        }
        return paths.filter { path in !hazards.contains(path) && !["Bluetooth", "debug-console", "wlan"].contains { path.contains($0) } }.sorted()
    }

    /// Audio devices that can be listened to.
    public static func audioInputs() -> [(uid: String, name: String)] {
        AudioHardware.deviceIDs().compactMap { id in
            var address = AudioHardware.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0,
                  let uid = AudioHardware.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return (uid, AudioHardware.string(id, kAudioObjectPropertyName) ?? uid)
        }
    }

    // MARK: USB matching

    struct Port { let path: String; let interface: Int; let location: UInt32 }

    private static func cp2105Ports() -> [Port] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching(kIOSerialBSDServiceValue),
                                           &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [Port] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntrySearchCFProperty(
                    service, kIOServicePlane, key as CFString, nil,
                    IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            }
            guard property("idVendor") as? Int == 0x10C4,
                  property("idProduct") as? Int == 0xEA70,
                  let path = property(kIOCalloutDeviceKey) as? String,
                  let interface = property("bInterfaceNumber") as? Int,
                  let location = property("locationID") as? Int else { continue }
            result.append(Port(path: path, interface: interface,
                               location: UInt32(truncatingIfNeeded: location)))
        }
        return result.sorted { $0.path < $1.path }
    }

    private static func codecUIDs() -> [(uid: String, location: UInt32?)] {
        AudioHardware.deviceIDs().compactMap { id in
            guard AudioHardware.string(id, kAudioDevicePropertyModelUID)?
                    .uppercased().hasSuffix(":0D8C:0016") == true,
                  let uid = AudioHardware.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return (uid, location(fromUID: uid))
        }
    }

    /// UIDs look like `AppleUSBAudioEngine:<maker>:<product>:<hex location>:<interfaces>`
    /// for devices without a serial number, such as this codec.
    static func location(fromUID uid: String) -> UInt32? {
        let parts = uid.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        return UInt32(parts[parts.count - 2], radix: 16)
    }

    /// A location ID is a bus byte followed by one nibble per hub port; clearing
    /// the last non-zero nibble gives the parent hub.
    static func parentHub(_ location: UInt32) -> UInt32 {
        for shift in stride(from: UInt32(0), to: 24, by: 4) where (location >> shift) & 0xF != 0 {
            return location & ~(0xF << shift)
        }
        return location
    }
}
