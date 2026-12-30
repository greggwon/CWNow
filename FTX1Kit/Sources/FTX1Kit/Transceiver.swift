import Foundation

/// A radio the app can listen to, tune and send Morse code with.
public protocol Transceiver: Actor {
    func connect() async throws
    func disconnect()
    /// In Hz.
    func frequency() async throws -> Int
    func mode() async throws -> FTX1Mode
    func tune(to hertz: Int, mode: FTX1Mode?) async throws
    /// The tone a zero-beat signal has in the receive audio, in Hz.
    func cwPitch() async throws -> Int
    /// The width of the receive filter in Hz. Nil in other modes than CW, or if this radio does not tell.
    func cwFilterWidth() async throws -> Int?
    /// Sets the receive filter to one of the model's `cwFilters`. Only in CW.
    func setCWFilterWidth(_ hertz: Int) async throws
    /// The S-meter now, in S units; 10 dB over S9 is 9 + 10/6. Nil if this radio's meter is not known.
    func signalStrength() async throws -> Double?
    func startReceiving(channel: AudioChannel) async throws -> AsyncStream<AudioChunk>
    /// Passes on a command from another program. Only for radios with text commands.
    func relay(_ command: String) async throws -> String
    func sendCW(_ text: String, wordsPerMinute: Double?, memory: Int,
                onAudit: @escaping @Sendable (TransmitAudit) -> Void,
                onReading: @escaping @Sendable (TransmitReading) -> Void) async throws
}

extension FTX1: Transceiver {}

enum SMeter {
    /// What Yaesu's meter reads at S0, S1 and so on up to S9, and at 20, 40 and 60 dB more.
    private static let yaesu: [(reading: Double, units: Double)] = [
        (0, 0), (12, 1), (27, 2), (40, 3), (55, 4), (65, 5), (80, 6), (95, 7), (112, 8), (130, 9),
        (172, 9 + 20.0 / 6), (220, 9 + 40.0 / 6), (255, 19),
    ]

    static func yaesu(_ reading: Int) -> Double {
        let value = Double(min(max(reading, 0), 255))
        let next = max(1, yaesu.firstIndex { $0.reading >= value } ?? 1)
        let low = yaesu[next - 1], high = yaesu[next]
        return low.units + (value - low.reading) / (high.reading - low.reading) * (high.units - low.units)
    }

    /// Icom gives S9 as 120, and 60 dB more as 241.
    static func icom(_ reading: Int) -> Double {
        let value = Double(reading)
        return value <= 120 ? value / 120 * 9 : 9 + (value - 120) / 121 * 10
    }
}

/// The kinds of radio that can be chosen.
public enum RadioModel: String, CaseIterable, Sendable, Codable, Identifiable {
    case ftx1, ft710, ft991a, ft991, ft891, ftdx10, ftdx101, ftdx3000
    case ic7300, ic7300mk2, ic705, ic7610, ic9700, ic7100, ic7600, ic7850, ic7200
    case xieguX6100, xieguX6200, xieguG90, xieguX5105
    case ts590s, ts590sg, ts890s, ts990s, ts480
    case elecraftK3, elecraftK4, elecraftKX2, qmx

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .ftx1: "Yaesu FTX-1"
        case .ft710: "Yaesu FT-710"
        case .ft991a: "Yaesu FT-991A"
        case .ft991: "Yaesu FT-991"
        case .ft891: "Yaesu FT-891"
        case .ftdx10: "Yaesu FTDX10"
        case .ftdx101: "Yaesu FTDX101D/MP"
        case .ftdx3000: "Yaesu FTDX3000"
        case .ic7300: "Icom IC-7300"
        case .ic7300mk2: "Icom IC-7300MK2"
        case .ic705: "Icom IC-705"
        case .ic7610: "Icom IC-7610"
        case .ic9700: "Icom IC-9700"
        case .ic7100: "Icom IC-7100"
        case .ic7600: "Icom IC-7600"
        case .ic7850: "Icom IC-7850/7851"
        case .ic7200: "Icom IC-7200"
        case .xieguX6100: "Xiegu X6100"
        case .xieguX6200: "Xiegu X6200"
        case .xieguG90: "Xiegu G90"
        case .xieguX5105: "Xiegu X5105"
        case .ts590s: "Kenwood TS-590S"
        case .ts590sg: "Kenwood TS-590SG"
        case .ts890s: "Kenwood TS-890S"
        case .ts990s: "Kenwood TS-990S"
        case .ts480: "Kenwood TS-480"
        case .elecraftK3: "Elecraft K3/K3S"
        case .elecraftK4: "Elecraft K4"
        case .elecraftKX2: "Elecraft KX2/KX3"
        case .qmx: "QRP Labs QMX"
        }
    }

    enum Language: Equatable {
        /// `digits`: how many follow FA. `hasStop`: `KY` takes two digits and `KY00` ends a message.
        /// The others take one, and no way to stop them is documented.
        case yaesu(digits: Int, hasStop: Bool)
        case icom(address: UInt8, sendsText: Bool, slowest: Int, fastest: Int)
        /// `stop`: what ends a message. `padded`: text always takes 24 characters.
        case kenwood(stop: String, padded: Bool, breakIn: String?, mode: String)
    }

    var language: Language {
        switch self {
        case .ftx1, .ft710: .yaesu(digits: 9, hasStop: true)
        case .ft991a, .ft991, .ft891, .ftdx10, .ftdx101: .yaesu(digits: 9, hasStop: false)
        case .ftdx3000: .yaesu(digits: 8, hasStop: false)
        case .ic7300: .icom(address: 0x94, sendsText: true, slowest: 6, fastest: 48)
        case .ic7300mk2: .icom(address: 0xB6, sendsText: true, slowest: 6, fastest: 48)
        case .ic705: .icom(address: 0xA4, sendsText: true, slowest: 6, fastest: 48)
        case .ic7610: .icom(address: 0x98, sendsText: true, slowest: 6, fastest: 48)
        case .ic9700: .icom(address: 0xA2, sendsText: true, slowest: 6, fastest: 48)
        case .ic7100: .icom(address: 0x88, sendsText: true, slowest: 6, fastest: 48)
        case .ic7600: .icom(address: 0x7A, sendsText: true, slowest: 6, fastest: 48)
        case .ic7850: .icom(address: 0x8E, sendsText: true, slowest: 6, fastest: 48)
        case .ic7200: .icom(address: 0x76, sendsText: false, slowest: 6, fastest: 60)
        case .xieguX6100, .xieguX6200: .icom(address: 0xA4, sendsText: false, slowest: 5, fastest: 50)
        case .xieguG90: .icom(address: 0x88, sendsText: false, slowest: 5, fastest: 50)
        case .xieguX5105: .icom(address: 0x70, sendsText: false, slowest: 5, fastest: 50)
        case .ts590s, .ts590sg: .kenwood(stop: "KY0", padded: true, breakIn: "VX", mode: "MD")
        case .ts890s, .ts990s: .kenwood(stop: "KY0", padded: true, breakIn: "BI", mode: "OM0")
        case .ts480: .kenwood(stop: "KY " + String(repeating: " ", count: 24), padded: true, breakIn: "VX", mode: "MD")
        case .elecraftK3: .kenwood(stop: "RX", padded: false, breakIn: "VX", mode: "MD")
        // Break-in cannot be set, or takes a different command, so it is left to the operator.
        case .elecraftK4, .elecraftKX2, .qmx: .kenwood(stop: "RX", padded: false, breakIn: nil, mode: "MD")
        }
    }

    /// What `ID;` answers, to make sure that commands go to the kind of radio they are meant for.
    var ids: Set<String> {
        switch self {
        case .ftx1: ["0840"]
        case .ft710: ["0800"]
        case .ft991a: ["0670"]
        case .ft991: ["0570"]
        case .ft891: ["0650"]
        case .ftdx10: ["0761"]
        case .ftdx101: ["0681", "0682"]
        case .ftdx3000: ["0462"]
        case .ts590s: ["021"]
        case .ts590sg: ["023"]
        case .ts890s: ["024"]
        case .ts990s: ["022"]
        case .ts480, .qmx: ["020"]
        case .elecraftK3, .elecraftK4, .elecraftKX2: ["017"]
        default: []
        }
    }

    /// Whether the radio can be given text to send.
    public var canSendText: Bool {
        if case .icom(_, let sendsText, _, _) = language { return sendsText }
        return true
    }

    /// Whether a message can be cut short at once. Otherwise it is sent a word or so at a time,
    /// and stopping takes until the end of the word.
    public var canStopAtOnce: Bool {
        if case .yaesu(_, let hasStop) = language { return hasStop }
        return true
    }

    /// Only the FTX-1 has been tried. The rest follows the manufacturers' documents.
    public var isTested: Bool { self == .ftx1 }

    public static let bauds = [4800, 9600, 19200, 38400, 57600, 115200]
    public var usualBaud: Int {
        switch self {
        case .ftx1, .ft710, .ft991a, .ft991, .ftdx10, .ftdx101, .elecraftK3, .elecraftK4, .elecraftKX2, .qmx: 38400
        case .ft891, .ftdx3000: 4800
        case .ts590s, .ts590sg, .ts890s, .ts990s: 115200
        case .ts480: 9600
        default: 19200
        }
    }

    /// Yaesu's CAT port and the TS-480 may answer only while RTS is on. On Icom and Xiegu radios
    /// RTS or DTR may be set up to key the transmitter, so there both stay off.
    var raisesRTS: Bool {
        switch language {
        case .yaesu: true
        case .icom: false
        case .kenwood: self == .ts480
        }
    }
}
