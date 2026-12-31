import Foundation

/// What was exchanged in a contact, as far as its text tells. Only a suggestion: the user checks it.
public struct ContactDetails: Equatable, Sendable {
    /// Reports such as `599`, or empty.
    public var reportSent = "", reportReceived = ""
    /// What came with the report: a number, or the abbreviation of a state.
    public var exchangeSent = "", exchangeReceived = ""
    /// The other station's, such as `SC`.
    public var state = ""

    /// - Parameter text: overs that begin with `TX: ` or `RX: `, separated by ` / `.
    public init(text: String) {
        for over in text.components(separatedBy: " / ") {
            // A later report corrects one before, or was the first meant for the user.
            guard let found = Self.exchange(in: over.dropFirst(4)) else { continue }
            if over.hasPrefix("TX: ") {
                (reportSent, exchangeSent) = found
            } else if over.hasPrefix("RX: ") {
                (reportReceived, exchangeReceived) = found
                state = Self.states.contains(found.exchange) ? found.exchange : ""
            }
        }
    }

    private static func exchange(in over: Substring) -> (report: String, exchange: String)? {
        let words = over.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.firstIndex(where: isReport) else { return nil }
        var rest = words[first...].drop(while: isReport)
        if rest.first == "IN", let next = rest.dropFirst().first, states.contains(next) { rest = rest.dropFirst() }
        return (digits(words[first]), rest.first.flatMap { value($0, before: rest.dropFirst().first) } ?? "")
    }

    /// Doubtful letters are small, and do not count.
    static func isReport(_ word: String) -> Bool {
        let signs = Array(word)
        return signs.count == 3 && "12345".contains(signs[0]) && "123456789N".contains(signs[1]) && "9N".contains(signs[2])
    }

    private static func value(_ word: String, before next: String?) -> String? {
        if word.count <= 4, word.contains(where: { "123456789".contains($0) }), word.allSatisfy({ "0123456789NT".contains($0) }) { return digits(word) }
        guard states.contains(word) else { return nil }
        // These are words too, such as NM for name, unless they end what is said.
        guard ["IN", "OK", "OR", "ME", "HI", "DE", "NM"].contains(word) else { return word }
        return next.map { ["BK", "K", "KN", "TU", "DE", "R", "73"].contains($0) } ?? true ? word : nil
    }

    /// With cut numbers written out.
    private static func digits(_ word: String) -> String { word.replacingOccurrences(of: "N", with: "9").replacingOccurrences(of: "T", with: "0") }

    private static let states = Set("""
        AL AK AZ AR CA CO CT DE FL GA HI ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD \
        TN TX UT VT VA WA WV WI WY DC
        """.split(separator: " ").map(String.init))
}
