/// How a radio is told the width of its receive filter in CW, as its manufacturer documents.
enum CWFilterCommand: Equatable {
    /// `SH0` and the place of the width in a list, counted from 1.
    /// `hasNarrow`: up to 500 Hz need `NA01`, more than that `NA00`. 0 is then 500 or 2400 Hz.
    case yaesu(widths: [Int], hasNarrow: Bool)
    /// A command and the place of the width in a list, counted from 0, in two digits.
    case kenwoodList(command: String, widths: [Int])
    /// `FW` and the width in Hz, in four digits.
    case kenwoodHertz(widths: [Int])
    /// `BW` and the width in tens of Hz, in four digits.
    case elecraft
    /// `1A` and `sub`, then the place in `icomWidths`, counted from 0.
    case icom(sub: UInt8)

    static let icomWidths = Array(stride(from: 50, through: 500, by: 50)) + Array(stride(from: 600, through: 3600, by: 100))
}

extension RadioModel {
    private static let newerYaesu = [50, 100, 150, 200, 250, 300, 350, 400, 450, 500, 600, 800, 1200, 1400, 1700, 2000, 2400, 3000]
    private static let olderYaesu = [50, 100, 150, 200, 250, 300, 350, 400, 450, 500, 800, 1200, 1400, 1700, 2000, 2400]

    /// Nil if no command to set it is documented.
    var cwFilterCommand: CWFilterCommand? {
        switch self {
        case .ftx1: .yaesu(widths: Self.newerYaesu + [3200, 3500, 4000], hasNarrow: false)
        case .ft710, .ftdx10, .ftdx101: .yaesu(widths: Self.newerYaesu, hasNarrow: false)
        case .ft991a, .ft991, .ft891: .yaesu(widths: Self.olderYaesu + [3000], hasNarrow: true)
        case .ftdx3000: .yaesu(widths: Self.olderYaesu, hasNarrow: true)
        case .ts590s, .ts590sg: .kenwoodHertz(widths: [50, 80, 100, 150, 200, 250, 300, 400, 500, 600, 1000, 1500, 2000, 2500])
        case .ts480: .kenwoodHertz(widths: [50, 80, 100, 150, 200, 300, 400, 500, 600, 1000, 2000])
        case .ts890s: .kenwoodList(command: "SL0", widths: [50, 80, 100, 150, 200, 250, 300, 350, 400, 450, 500, 600, 700, 800, 900, 1000, 1500, 2000, 2500])
        case .ts990s: .kenwoodList(command: "SL0", widths: [50, 80, 100, 150, 200, 250, 300, 400, 500, 600, 1000, 1500, 2000])
        case .elecraftK3, .elecraftK4, .elecraftKX2: .elecraft
        case .ic7200: .icom(sub: 0x02)
        case .ic7300, .ic7300mk2, .ic705, .ic7610, .ic9700, .ic7100, .ic7600, .ic7850: .icom(sub: 0x03)
        // The QMX only tells its width. No command was found for the others.
        case .qmx, .xieguX6100, .xieguX6200, .xieguG90, .xieguX5105: nil
        }
    }

    /// The narrow, medium and wide filter to offer in CW, in Hz: near 250, 500 and 800, as far as the radio has them.
    /// Nil if it cannot be set from here.
    public var cwFilters: (narrow: Int, medium: Int, wide: Int)? {
        switch cwFilterCommand {
        case nil: nil
        case .kenwoodHertz(let widths), .kenwoodList(_, let widths), .yaesu(let widths, _):
            (widths.contains(250) ? 250 : 300, 500, widths.contains(800) ? 800 : 1000)
        case .elecraft, .icom: (250, 500, 800)
        }
    }
}
