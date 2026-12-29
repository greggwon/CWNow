/// Works out from everything a station sent which of the callsigns in it is its own.
/// Any other is somebody it works or talks about, and must not be taken for it.
struct OwnCallsign {
    /// Nil if nothing tells.
    private(set) var call: String?
    /// The best guess if there is no `call`: from a single contact, or a callsign sent twice.
    private(set) var guess: String?
    private(set) var heard: Set<String> = []
    /// Whether it gives somebody a report without signing, as whoever works one after another does.
    private(set) var isRunning = false

    private static let openings: Set<String> = ["DE", "CQ", "POTA", "SOTA", "QRZ", "QRZ?"]
    /// May follow a callsign that is all there is to an over.
    private static let endings: Set<String> = ["K", "KN", "AR", "+", "E", "EE", "SK", "<SK>", "BK", "<BK>"]
    /// Send with one's own callsign instead of a CQ, or after it, as in `RAC VE7WO TEST` or `TU RAC N4TB`.
    static let contests: Set<String> = ["TEST", "RAC", "CWT", "SST", "MST", "NAQP", "WPX"]
    /// Not the name of a contest, though it follows a CQ.
    private static let notNames: Set<String> = ["TU", "TNX", "TKS", "BK", "KN", "SK", "AR", "EE", "TEST", "DX"]

    init(_ text: String) {
        var votes: [String: Int] = [:], hints: [String: Int] = [:]
        /// How often a callsign comes right after or before the name of a contest.
        var contests: [String: Int] = [:]
        /// Those that were all there was to a line.
        var alone: [String: Int] = [:]
        /// Whom a callsign comes right after, as in `DH2MS W3RJ`, `HA7SH 73 AI0Y` or `K1RIF 5NN MI TU W1AW/8`.
        /// Whoever works one after another often signs only so.
        var worked: [String: [String]] = [:]
        /// Those given a report.
        var reported: Set<String> = []

        for line in text.split(whereSeparator: \.isNewline) {
            let shown = line.split(whereSeparator: \.isWhitespace).map(String.init)
            let words = shown.map(CWLanguage.withoutDoubt), areCalls = words.map(CWLanguage.looksLikeCallsign)
            let last = words.lastIndex { !Self.endings.contains($0.uppercased()) } ?? -1
            let isOnlyCalls = last >= 0 && areCalls[...last].allSatisfy { $0 }
            /// How much it counts that a callsign comes now, how many more words may name a contest first,
            /// as in `CQ RAC K3TW`, and the callsign that came.
            var weight = 0, namesLeft = 0, opened: String?, isSigned = false
            for (index, word) in words.enumerated() {
                guard areCalls[index] else {
                    if Self.openings.contains(word) {
                        (weight, namesLeft, isSigned) = (word == "QRZ?" ? 1 : 3, word == "DE" ? 0 : 2, word == "DE")
                    } else if weight > 0, opened == nil, ["TEST", "DX"].contains(word) {
                    } else if weight > 0, opened == nil, namesLeft > 0, (2...5).contains(word.count), word.allSatisfy({ $0.isLetter }),
                              !Self.notNames.contains(word.uppercased()) {
                        (weight, namesLeft) = (2, namesLeft - 1)
                    } else {
                        weight = 0
                    }
                    opened = nil
                    continue
                }
                heard.insert(word)
                let trust = shown[index] == word ? 2 : 1
                let next = words[index...].firstIndex { $0 != word }
                let before = words[..<index].lastIndex { $0 != word }
                if next.map({ words[$0] == "DE" }) != true, !Self.givesReport(words, areCalls, after: index) {
                    // In `K3TW RAC VE3NNT`, it belongs to K3TW.
                    if index > 0, Self.isContest(words[index - 1]), index == 1 || !areCalls[index - 2] { contests[word, default: 0] += 1 }
                    if index + 1 < words.count, Self.isContest(words[index + 1]) { contests[word, default: 0] += 1 }
                }
                if weight > 0, opened == nil || opened == word {
                    opened = word
                    // Somebody answered may come after a CQ too.
                    if isSigned && before.map({ words[$0] == "DE" && $0 > 0 && areCalls[$0 - 1] }) == true
                        || !Self.givesReport(words, areCalls, after: index) {
                        votes[word, default: 0] += weight * trust
                        continue
                    }
                }
                weight = 0
                // The one spoken to.
                if let next, words[next] == "DE" { continue }
                if Self.givesReport(words, areCalls, after: index) {
                    // `F5JKQ W3RJ GM CHRIS UR 559` is from W3RJ, but `TU W1AW/4 K1RIF 5NN` is to K1RIF.
                    if before.map({ areCalls[$0] }) != true { reported.insert(word) }
                    continue
                }
                if isOnlyCalls { alone[word, default: 0] += trust }
                // `KD2FSH K` ends a call.
                if index == last, words[(index + 1)...].contains(where: { ["K", "KN"].contains($0) }) { hints[word, default: 0] += 2 * trust }
                if index > 0, words[index - 1] == word { hints[word, default: 0] += trust }
                if let before, areCalls[before] || ["73", "TU"].contains(words[before]),
                   let other = words.indices[..<index].last(where: { areCalls[$0] && words[$0] != word }), !Turns.isSame(words[other], word) {
                    worked[word, default: []].append(words[other])
                    hints[word, default: 0] += trust
                }
            }
        }
        isRunning = !reported.isEmpty
        // After `TU RAC N4TB`, a mere `KN6X` is whom N4TB answers.
        for (call, count) in alone where contests.keys.allSatisfy({ reported.contains($0) || Turns.isSame($0, call) }) { votes[call, default: 0] += count }
        // Once may be misread, or be talk about a contest.
        for (call, count) in contests where !reported.contains(call) {
            if count > 1 { votes[call, default: 0] += 3 * count } else { hints[call, default: 0] += 3 }
        }
        for (call, others) in worked where !reported.contains(call) {
            // It takes two contacts to tell, because `73 AI0Y` alone may be to AI0Y. One misread is still one.
            var different: [String] = []
            for other in others where !different.contains(where: { Turns.isSame($0, other) }) { different.append(other) }
            if different.count >= 2 { votes[call, default: 0] += 6 * different.count }
        }
        call = Self.best(votes)
        // Not `4A4A`, which is a state sent twice and misread. One doubtful word is not enough either.
        guess = Self.best(hints.filter { $0.value > 1 && !reported.contains($0.key) && $0.key.prefix($0.key.count / 2) != $0.key.suffix(($0.key.count + 1) / 2) })
    }

    static func isContest(_ word: String) -> Bool { contests.contains(word.uppercased()) }

    /// The one with most votes. Misread ones count for the one they are nearly the same as.
    private static func best(_ votes: [String: Int]) -> String? {
        func total(_ call: String) -> Int { votes.reduce(0) { $0 + (Turns.isSame($1.key, call) ? $1.value : 0) } }
        guard let most = votes.map({ (total: total($0.key), own: $0.value, call: $0.key) })
            .max(by: { ($0.total, $0.own, $1.call) < ($1.total, $1.own, $0.call) }) else { return nil }
        // The whole of it, if it is sometimes sent or read without the /4.
        let whole = votes.filter { $0.key.hasPrefix(most.call + "/") && $0.value * 4 >= most.own }
        return whole.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? most.call
    }

    /// Whether a report comes within a few words, before anything else begins.
    static func givesReport(_ words: [String], _ areCalls: [Bool], after index: Int) -> Bool {
        for next in words[(index + 1)...].indices.prefix(4) where words[next] != words[index] {
            let word = words[next]
            if areCalls[next] || openings.contains(word) || word == "73" { return false }
            if word == "UR" { return true }
            let signs = Array(word)
            if signs.count == 3, "2345".contains(signs[0]), "123456789N".contains(signs[1]), "9N".contains(signs[2]) { return true }
        }
        return false
    }
}
