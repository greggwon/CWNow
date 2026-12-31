extension CWDecoder {
    /// A callsign without what is added to it, in capitals: `W5ABC` for `VE3/W5ABC` or `w5abc/p`.
    public static func baseCallsign(_ call: String) -> String {
        let parts = call.uppercased().filter { !$0.isWhitespace }.split(separator: "/").map(String.init)
        return parts.filter { CWLanguage.looksLikeCallsign($0) }.max { $0.count < $1.count } ?? parts.max { $0.count < $1.count } ?? ""
    }
}

/// What was heard on a frequency where a certain station is reported to be.
public enum SpotHearing: Sendable, Equatable {
    /// The callsign was sent, by the station itself or by somebody who calls it.
    case station
    /// Morse code, but not that callsign.
    case morse
    case nothing

    /// - Parameters:
    ///   - call: as reported, such as `W1AW/4`. What is added to a callsign is often left out on the air, and does not matter.
    ///   - texts: what was decoded from each station heard there. Small letters and spaces do not matter,
    ///     because the callsign is known beforehand and only has to be recognised.
    public init(of call: String, in texts: [String]) {
        let base = CWDecoder.baseCallsign(call)
        func plain(_ text: String) -> String { text.uppercased().filter { $0.isLetter || $0.isNumber } }
        if base.count >= 3, texts.contains(where: { plain($0).contains(base) }) {
            self = .station
        } else {
            self = texts.contains { CWDecoder.isWorthReading($0) } ? .morse : .nothing
        }
    }
}
