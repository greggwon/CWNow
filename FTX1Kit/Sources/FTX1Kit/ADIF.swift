import Foundation

/// A log in the format that Logbook of The World, QRZ and other logging programs read.
public enum ADIF {
    public struct Contact: Sendable {
        /// By their names in ADIF. Empty ones are left out.
        public var fields: [(name: String, value: String)]

        /// - Parameters:
        ///   - band: such as `20m`.
        ///   - mode: as ADIF names it, such as `CW`.
        public init(callsign: String, date: Date, hertz: Int64, band: String, mode: String, submode: String = "",
                    more: [(name: String, value: String)] = []) {
            let time = ADIF.time(date)
            fields = [("CALL", callsign), ("QSO_DATE", String(time.prefix(8))), ("TIME_ON", String(time.suffix(6))),
                      ("BAND", band.uppercased()), ("FREQ", String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double(hertz) / 1_000_000)),
                      ("MODE", mode), ("SUBMODE", submode)] + more
        }
    }

    public static func file(of contacts: [Contact], version: String) -> String {
        "CWnow log\n" + field("ADIF_VER", "3.1.4") + field("PROGRAMID", "CWnow") + field("PROGRAMVERSION", version) + "<EOH>\n"
            + contacts.map { $0.fields.map { field($0.name, $0.value) }.joined() + "<EOR>\n" }.joined()
    }

    private static func field(_ name: String, _ value: String) -> String {
        let text = plain(value)
        return text.isEmpty ? "" : "<\(name):\(text.utf8.count)>\(text) "
    }

    /// ADIF allows only ASCII, on one line.
    private static func plain(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        return String(line.map { $0.isASCII ? $0 : "?" })
    }

    private static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter.string(from: date)
    }
}
