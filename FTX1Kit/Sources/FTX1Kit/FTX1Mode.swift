/// Operating modes, with raw values from the CAT `MD` command.
public enum FTX1Mode: Character, Sendable, CaseIterable {
    case lsb = "1", usb = "2", cwU = "3", fm = "4", am = "5"
    case rttyL = "6", cwL = "7", dataL = "8", rttyU = "9"
    case dataFM = "A", fmN = "B", dataU = "C", amN = "D", psk = "E", dataFMN = "F"
    case c4fmDN = "H", c4fmVW = "I"

    public var isCW: Bool { self == .cwU || self == .cwL }
}
