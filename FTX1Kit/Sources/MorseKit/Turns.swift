import Foundation

/// Tells apart people who take turns on the same tone, by how they sign: DE and their callsign.
enum Turns {
    struct Part: Equatable {
        /// Nil for what nobody has signed.
        var sender: String?
        var text: String
        /// Whether this includes the newest text.
        var isLatest = false
    }

    private struct Word { var text: String, start: Int, end: Int }
    /// Some of the text, from one person.
    struct Segment {
        var start: Int, end: Int
        var sender: String?
        /// Whether it hands over to somebody else, and to whom.
        var isTurnOver = false
        var next: String?
    }

    /// Hands the turn to the other station.
    private static let handovers: Set<String> = ["K", "KN", "BK", "<BK>", "SK", "<SK>", "QRZ", "QRZ?", "CL"]
    /// May follow the signature that ends a turn.
    private static let closings = handovers.union(["+", "AR", "E", "EE", "GM", "GA", "GE", "GN", "GB", "73", "72", "TU"])
    /// Come before DE at the start of a call.
    private static let openings: Set<String> = ["CQ", "QRZ", "QRZ?", "TEST", "POTA", "SOTA", "CWT", "DX"]

    private static func callsign(_ shown: String) -> String? {
        let call = CWLanguage.withoutDoubt(shown)
        return CWLanguage.looksLikeCallsign(call) ? call : nil
    }

    /// Divides what was heard on one tone into turns, by signatures such as `N8AI DE K8JPM K`. One at the start of
    /// a turn tells who is sending. One at the end also tells that whatever comes next is from somebody else,
    /// probably the one it names. A signature covers the whole turn, also what came before it.
    /// - Parameter pauses: where in the text a pause came that was long enough for a change of sender.
    static func segments(_ text: String, pauses: [Int]) -> [Segment] {
        guard text.contains("DE ") else { return text.isEmpty ? [] : [Segment(start: 0, end: text.count)] }
        let characters = Array(text)
        var segments: [Segment] = [], signers: [[String: Int]] = []
        var counts: [Substring: Int] = [:]
        for word in text.split(whereSeparator: \.isWhitespace) { counts[word, default: 0] += 1 }
        /// Who signed with DE, and who called CQ last.
        var deSigners: Set<String> = [], runner: String?

        /// Which person a signature is from, as a number. Two stations on one tone whose callsigns are nearly the same
        /// are one station, misread; W1AW and W1AW/4 too.
        func signer(_ shown: String) -> String? {
            guard let call = callsign(shown) else { return nil }
            let index = signers.firstIndex { $0.keys.contains { isSame($0, call) } } ?? signers.count
            if index == signers.count { signers.append([:]) }
            signers[index][call, default: 0] += call == shown ? 2 : 1
            return String(index)
        }

        func isSigner(_ signer: String, _ shown: String) -> Bool {
            guard let call = callsign(shown) else { return false }
            return signers[Int(signer)!].keys.contains { isSame($0, call) }
        }

        /// Whether DE and a callsign are from that station. `DE KD9TWA TU 5NN 68` is to it, from somebody whose
        /// first words were misread. While that may still come, somebody known to call CQ here keeps the turn.
        func isSignature(_ words: [Word], at index: Int) -> Bool {
            if index > 0, callsign(words[index - 1].text) != nil || openings.contains(words[index - 1].text) { return true }
            let texts = words.map { CWLanguage.withoutDoubt($0.text) }
            if OwnCallsign.givesReport(texts, texts.map(CWLanguage.looksLikeCallsign), after: index + 1) { return false }
            guard let runner, !isSigner(runner, words[index + 1].text) else { return true }
            return words[(index + 2)...].contains { !["TU", "R", "GM", "GA", "GE", "FB", "UR"].contains($0.text) } || characters[words[index + 1].end...].contains(where: \.isNewline)
        }

        /// Where the callsign of somebody calling CQ is, if they start to here, as in `CQ RAC K3TW` or `RAC VE7WO TEST`.
        func ownInCQ(_ words: [Word], at index: Int) -> Int? {
            let isContestCall = index + 2 < words.count && OwnCallsign.isContest(words[index].text) && callsign(words[index + 1].text) != nil
                && OwnCallsign.isContest(words[index + 2].text) && (index == 0 || callsign(words[index - 1].text) == nil)
            guard words[index].text == "CQ" || isContestCall else { return nil }
            let texts = words.map { CWLanguage.withoutDoubt($0.text) }, areCalls = texts.map(CWLanguage.looksLikeCallsign)
            guard let own = texts.indices.dropFirst(index + 1).prefix(4).first(where: { areCalls[$0] }), words[own].end < characters.count,
                  texts[(index + 1)..<own].allSatisfy({ (2...5).contains($0.count) && $0.allSatisfy(\.isLetter) && $0 != "DE" && !closings.contains($0) }),
                  !OwnCallsign.givesReport(texts, areCalls, after: own),
                  // Clear, and not just once.
                  words[own].text == texts[own], counts[texts[own][...], default: 0] > 1 else { return nil }
            return own
        }

        /// Adds what was sent without a long pause.
        func add(_ words: [Word], from start: Int, to end: Int) {
            var turn = Segment(start: start, end: end), first = 0, signed = 0, index = 0
            func finish(before word: Int) {
                turn.end = words[word].start
                turn.isTurnOver = true
                segments.append(turn)
                turn = Segment(start: turn.end, end: end)
                first = word
            }
            while index < words.count {
                // Until a space follows a callsign, more letters may.
                // `CQ RAC K3TW` is as good as a signature. It neither ends a turn nor names the other.
                if let own = ownInCQ(words, at: index), let call = signer(words[own].text) {
                    if let sender = turn.sender, sender != call, index > first { finish(before: index) }
                    turn.sender = call
                    runner = call
                    signed = own - 1
                    index = own + 1
                    continue
                }
                guard words[index].text == "DE", index + 1 < words.count, words[index + 1].end < characters.count,
                      isSignature(words, at: index), let call = signer(words[index + 1].text) else { index += 1; continue }
                deSigners.insert(call)
                // The callsign of the other comes before DE.
                var opening = index
                while opening > first, openings.contains(words[opening - 1].text) || callsign(words[opening - 1].text) != nil,
                      turn.sender == nil || opening - 1 > signed + 1 { opening -= 1 }
                if let sender = turn.sender, sender != call { finish(before: opening) } // Answered without a pause.
                turn.sender = call
                turn.next = index > opening ? callsign(words[index - 1].text) : nil
                signed = index

                var after = index + 2
                while after < words.count, closings.contains(words[after].text) || isSigner(call, words[after].text),
                      after + 1 == words.count || words[after + 1].text != "DE" { after += 1 }
                let isEnd = words[(index + 2)..<after].contains { handovers.contains($0.text) } 
                    || opening - first > 4 && !words[first..<index].contains { $0.text == "CQ" }
                    || opening > first && ["+", "AR"].contains(words[opening - 1].text)
                if isEnd, after < words.count { finish(before: after) }
                index = after
            }
            turn.isTurnOver = endsTurn(words[first...].map(\.text))
            segments.append(turn)
        }

        var words: [Word] = [], from = 0, first: Int?, stops = pauses[...]
        func endWord(_ index: Int) {
            if let start = first { words.append(Word(text: String(characters[start..<index]), start: start, end: index)) }
            first = nil
        }
        func endPiece(_ index: Int) {
            guard !words.isEmpty else { return }
            add(words, from: from, to: index)
            words = []
            from = index
        }
        for (index, character) in characters.enumerated() {
            if let stop = stops.first, index >= stop {
                stops.removeFirst()
                endWord(index)
                endPiece(index)
            }
            if character.isWhitespace {
                endWord(index)
                if character.isNewline { endPiece(index + 1) }
            } else if first == nil { first = index }
        }
        endWord(characters.count)
        endPiece(characters.count)

        // Nobody but the one who calls CQ: then all of it is theirs, as if unsigned.
        if deSigners.isEmpty { return [Segment(start: 0, end: characters.count)] }

        // What nobody signed may still tell whose it is, as in `KD9TWA TU 5NN 68` or `TU K3TW`.
        if let runner {
            for index in segments.indices where segments[index].sender == nil {
                let own = OwnCallsign(String(characters[segments[index].start..<segments[index].end]))
                if let call = own.call ?? own.guess, let known = signers.firstIndex(where: { $0.keys.contains { isSame($0, call) } }) {
                    segments[index].sender = String(known)
                } else if own.isRunning {
                    segments[index].sender = runner
                }
            }
        }

        // Whoever has the turn keeps it until handing over, and may sign only at its end.
        for index in segments.indices.dropFirst() where segments[index].sender == nil && !segments[index - 1].isTurnOver {
            segments[index].sender = segments[index - 1].sender
        }
        for index in segments.indices.dropLast().reversed() where segments[index].sender == nil && !segments[index].isTurnOver {
            segments[index].sender = segments[index + 1].sender
        }
        // Until somebody signs, it is probably the one just called, if that is somebody heard on this tone. Otherwise
        // it is whoever signed last: hardly anybody else has exactly the same tone. But a callsign alone is a call.
        for index in segments.indices.dropFirst() where segments[index].sender == nil {
            guard let last = segments[..<index].last(where: { $0.sender != nil }) else { continue }
            let words = String(characters[segments[index].start..<segments[index].end]).split(whereSeparator: \.isWhitespace).map(String.init)
            if segments[index - 1].isTurnOver, words.allSatisfy({ callsign($0) != nil }) { continue }
            let next = segments[index - 1].isTurnOver ? last.next.flatMap { next in
                signers.firstIndex { $0.keys.contains { isSame($0, next) } }.map { String($0) }
            } : nil
            segments[index].sender = next ?? last.sender
        }
        // Give everybody the callsign read most often, and rather the whole of it.
        let names = signers.map { calls in calls.max { ($0.value, $0.key.count, $1.key) < ($1.value, $1.key.count, $0.key) }!.key }
        let full = zip(names, signers).map { name, calls in
            calls.filter { $0.key.hasPrefix(name + "/") }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? name
        }
        for index in segments.indices { segments[index].sender = segments[index].sender.map { full[Int($0)!] } }
        return segments
    }

    /// What each person sent, in the order they were first heard. A line break ends each over.
    /// - Parameter overs: where in the text somebody stopped sending for long.
    static func split(_ text: String, pauses: [Int], overs: [Int] = []) -> [Part] {
        let segments = segments(text, pauses: pauses), characters = Array(text)
        var parts: [Part] = []
        for (index, segment) in segments.enumerated() {
            let at = parts.firstIndex { $0.sender == segment.sender } ?? parts.count
            if at == parts.count { parts.append(Part(sender: segment.sender, text: "")) }
            // Somebody else has sent since.
            if let last = parts[at].text.last, !last.isNewline, segments[index - 1].sender != segment.sender { parts[at].text += "\n" }
            var start = segment.start
            for over in overs where over > segment.start && over <= segment.end {
                parts[at].text += String(characters[start..<over])
                if parts[at].text.last?.isNewline == false { parts[at].text += "\n" }
                start = over
            }
            parts[at].text += String(characters[start..<segment.end])
            parts[at].isLatest = index == segments.count - 1
        }
        return parts
    }

    /// The turns in order, each on a line that starts with who sent it, if that is known.
    /// - Parameter start: where in the text to start.
    /// - Parameter unsigned: what to call somebody who did not sign.
    static func lines(_ text: String, pauses: [Int], from start: Int, unsigned: String? = nil) -> String {
        let characters = Array(text)
        var lines: [(sender: String?, text: String)] = []
        for segment in segments(text, pauses: pauses) where segment.end > start {
            let words = String(characters[max(start, segment.start)..<segment.end])
            if let last = lines.last, last.sender == segment.sender {
                lines[lines.count - 1].text += words
            } else {
                lines.append((segment.sender, words))
            }
        }
        return lines.map { (($0.sender ?? unsigned).map { $0 + ": " } ?? "") + $0.text }.joined(separator: "\n")
    }

    /// Whether these words hand over to the other station.
    private static func endsTurn(_ words: [String]) -> Bool {
        guard let last = words.last else { return false }
        if handovers.contains(last) { return true }
        guard let de = words.lastIndex(of: "DE"), de + 1 < words.count else { return false }
        return words[(de + 1)...].allSatisfy { ["E", "EE", "+", "AR", "73"].contains($0) || callsign($0) != nil }
    }

    /// Whether two callsigns on the same tone are likely to be the same, with one character misread or lost at most.
    static func isSame(_ a: String, _ b: String) -> Bool {
        let a = Array(a.prefix { $0 != "/" }), b = Array(b.prefix { $0 != "/" })
        if a.count == b.count { return zip(a, b).count(where: { $0 != $1 }) <= 1 }
        return abs(a.count - b.count) == 1 && (a.starts(with: b) || b.starts(with: a))
    }
}
