import Foundation

/// Places in a message that are filled in when it is sent, such as `<call>`. Case does not matter.
public enum MessageFields {
    public enum Field: String, CaseIterable, Sendable {
        /// The station being answered, and a report for it.
        case call, rst
        /// The number of the contact, as sent in some contests.
        case num
        /// The same, but the number goes up by one once the message is sent.
        case countingNum = "+num"
        /// The number sent last, to repeat it after the count went up.
        case lastNum = "lastnum"
        /// The hour now, such as `15UTC`.
        case time
        /// The user's own details.
        case mycall, name, qth, rig, antenna, powerout, state, zone, grid

        var place: String { "<\(rawValue)>" }
        public var isOwn: Bool { ![.call, .rst, .num, .countingNum, .lastNum, .time].contains(self) }
    }

    /// The fields in a message.
    public static func fields(in message: String) -> [Field] {
        Field.allCases.filter { message.range(of: $0.place, options: .caseInsensitive) != nil }
    }

    /// Leaves a field as it is if there is nothing to put there.
    public static func fill(_ message: String, with values: [Field: String]) -> String {
        values.reduce(message) { text, value in
            let words = value.value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return words.isEmpty ? text : text.replacingOccurrences(of: value.key.place, with: words, options: .caseInsensitive)
        }
    }

    /// Usual messages of a contact, in the order they are sent.
    public static let exchanges: [(name: String, text: String)] = [
        ("Call CQ", "CQ CQ CQ DE <mycall> <mycall> K"),
        ("Answer a CQ", "<call> DE <mycall> <mycall> K"),
        ("Short report", "TU <call> UR <rst> <rst> NM <name> QTH <qth> BK"),
        ("First over", "<call> DE <mycall> = TNX FER CALL = UR RST <rst> <rst> = NAME <name> <name> = QTH <qth> <qth> = HW? <call> DE <mycall> K"),
        ("Rig", "<call> DE <mycall> = RIG HR IS <rig> = <call> DE <mycall> K"),
        ("Goodbye", "<call> DE <mycall> = TNX FER QSO = 73 <call> DE <mycall> SK"),
    ]

    /// What to send for a contact's number as typed, such as `12` or `012`. Nil if it is not a number from 1 up.
    public static func number(_ text: String) -> String? {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(digits), value > 0 else { return nil }
        return digits
    }

    /// The number after this one, with as many digits: `013` after `012`. Nil if it is not a number.
    public static func number(after text: String) -> String? {
        guard let digits = number(text), let value = Int(digits), value < Int.max else { return nil }
        let next = String(value + 1)
        return String(repeating: "0", count: max(0, digits.count - next.count)) + next
    }

    /// What to send for the time: only the hour, which is quick to send and enough for a greeting or a log.
    public static func time(_ date: Date = Date()) -> String {
        String(format: "%02dUTC", Int(date.timeIntervalSince1970 / 3600) % 24)
    }

    /// A report such as `57N` or `5NN`, with N for 9 as is usual in Morse code.
    /// - Parameters:
    ///   - text: what the station sent. Its last over tells how readable it is.
    ///   - strength: in S units. Nil if the radio cannot tell; then it is given as 9, as in a contest.
    public static func report(on text: String, strength: Double?) -> String {
        let signal = min(9, max(1, Int((strength ?? 9).rounded())))
        return "\(readability(of: text))\(signal == 9 ? "N" : String(signal))N"
    }

    /// From 3 to 5, by how much of the last over was copied without doubt. Whoever is copied at all is no worse than 3.
    static func readability(of text: String) -> Int {
        var letters = 0, sure = 0
        for over in text.split(whereSeparator: \.isNewline).reversed() {
            for word in over.split(whereSeparator: \.isWhitespace) {
                let shown = CWLanguage.withoutDoubt(String(word))
                letters += shown.count
                if shown.count == word.count { sure += shown.count { !$0.isLowercase } }
            }
            // A mere BK tells too little.
            if letters >= 8 { break }
        }
        guard letters > 0 else { return 5 }
        let share = Double(sure) / Double(letters)
        return share >= 0.8 ? 5 : share >= 0.5 ? 4 : 3
    }
}

/// How strong each station was in its last over.
public struct StrengthLog {
    private var overs: [Int: (last: Date, readings: [Double])] = [:]
    /// Silence that ends an over, in seconds.
    private static let pause = 4.0

    public init() {}

    /// Strength in S units by ear. A meter often stays at the bottom for signals that are easy to copy on a quiet band.
    /// Set by recordings: 15 dB is weak, S3, and 27 dB fairly good, S6.
    /// - Parameter signalToNoise: in dB. See `CWDecoder.signalToNoise`.
    public static func units(signalToNoise: Double) -> Double { min(9, max(2, (signalToNoise - 3) / 4)) }

    /// - Parameters:
    ///   - station: whose key was down lately. See `CWDecoder.stationKeying`.
    ///   - strength: in S units.
    public mutating func add(_ strength: Double, for station: Int, at time: Date = Date()) {
        var over = overs[station] ?? (time, [])
        if time.timeIntervalSince(over.last) > Self.pause { over.readings = [] }
        over.last = time
        over.readings.append(strength)
        if over.readings.count > 1000 { over.readings.removeFirst(500) }
        overs[station] = over
    }

    /// With the key down, in S units. About half of the readings fall into gaps between dits and dahs, or into fades.
    public func strength(of station: Int) -> Double? {
        guard let readings = overs[station]?.readings.sorted(), readings.count >= 3 else { return nil }
        return readings[readings.count * 4 / 5]
    }
}
