/// Operating modes, with raw values from the CAT `MD` command.
public enum FTX1Mode: Character, Sendable, CaseIterable {
    case lsb = "1", usb = "2", cwU = "3", fm = "4", am = "5"
    case rttyL = "6", cwL = "7", dataL = "8", rttyU = "9"
    case dataFM = "A", fmN = "B", dataU = "C", amN = "D", psk = "E", dataFMN = "F"
    case c4fmDN = "H", c4fmVW = "I"

    public var isCW: Bool { self == .cwU || self == .cwL }

    /// The CW mode and frequency to answer a station heard in this mode.
    ///
    /// In SSB the dial shows the suppressed carrier, and in CW the frequency of the signal itself. Tried on the FTX-1:
    /// it does not change its frequency along with the mode.
    /// - Parameters:
    ///   - dial: in Hz.
    ///   - tone: of the station in the audio, in Hz. Nil to stay on the frequency shown.
    public func cw(dial: Int, tone: Double?) -> (mode: FTX1Mode, dial: Int) {
        let shift = Int((tone ?? 0).rounded())
        switch self {
        case .cwU, .cwL: return (self, dial)
        case .lsb, .dataL: return (.cwL, dial - shift)
        case .usb, .dataU: return (.cwU, dial + shift)
        default: return (.cwU, dial)
        }
    }
}
