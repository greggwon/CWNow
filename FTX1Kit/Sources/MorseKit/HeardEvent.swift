/// Recognises a contest or other event by how stations call in it, as in `CQ MST N6CHU` or `RAC VE7WO TEST`.
public enum HeardEvent {
    private static let names: Set<String> = ["SST", "MST", "CWT", "NAQP", "RAC", "WPX", "WW", "TEST", "POTA"]
    /// These mean something else unless they follow CQ.
    private static let onlyAfterCQ: Set<String> = ["WW"]

    /// The name as sent, such as `MST`. `TEST` if it is a contest that nobody names. Nil if there seems to be none.
    /// Takes two clear calls, because one may be misread or be talk about an event.
    public static func name(in text: String) -> String? {
        var counts: [String: Int] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            // A doubtful word is in small letters, so it is none of these.
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            for (index, word) in words.enumerated() where names.contains(word) {
                let isCalled = words[..<index].suffix(2).contains("CQ")
                var after = index + 1
                if after < words.count, words[after] == "DE" { after += 1 }
                let isSigned = after < words.count && CWLanguage.looksLikeCallsign(words[after]) || index > 0 && CWLanguage.looksLikeCallsign(words[index - 1])
                if isCalled || isSigned && !onlyAfterCQ.contains(word) { counts[word, default: 0] += 1 }
            }
        }
        let sure = counts.filter { $0.value > 1 }
        // `RAC VE7WO TEST` is RAC.
        return sure.filter { $0.key != "TEST" }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? (sure.isEmpty ? nil : "TEST")
    }
}
