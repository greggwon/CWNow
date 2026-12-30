import Foundation

/// A key-down period and the key-up period after it, in hops.
struct KeyingElement: Sendable {
    var mark: Double
    var gap: Double
    /// How plainly the key was down, then up, on average: evidence per hop.
    var markSupport: Float = 4
    var gapSupport: Float = 4
    /// Evidence against the key having been down and then up, and all the evidence there.
    var against: Float = 0, evidence: Float = 0
}

/// One operator's habits: typical lengths of each element, and how much they vary.
struct Fist: Sendable {
    var dit, dah, elementGap, letterGap, wordGap: Double
    var markSpread = 0.2, gapSpread = 0.3
    /// How much the spaces between letters and words vary. Many operators form each letter
    /// perfectly, above all with a keyer, but pause to think between letters.
    var spaceSpread = 0.3

    /// Textbook proportions, optionally with stretched spaces between letters and words.
    init(unit: Double, stretch: Double = 1) {
        (dit, dah, elementGap) = (unit, 3 * unit, unit)
        (letterGap, wordGap) = (3 * unit * stretch, 7 * unit * stretch)
    }

    var unit: Double { (dit * elementGap).squareRoot() }
    var letterBoundary: Double { (elementGap * letterGap).squareRoot() }
    var wordBoundary: Double { (letterGap * wordGap).squareRoot() }
}

/// Candidate words, numbered so that each is judged only once.
struct WordTable: Sendable {
    private var texts = [""]
    private var startCosts = [0.0]
    private var wordCosts = [0.0] // NaN until needed.
    /// The word reached by adding each letter, or -1: `letters.count` entries per word.
    private var next: [Int32]
    private let letters: [String]
    static let empty = 0
    /// What callsigns heard before cost. They are likely to be sent again.
    private let familiar: [String: Double]
    private let familiarStarts: Set<String>

    init(letters: [String], familiar: [String: Double] = [:]) {
        self.familiar = familiar
        familiarStarts = Set(familiar.keys.flatMap { word in (1...word.count).map { String(word.prefix($0)) } })
        self.letters = letters
        next = [Int32](repeating: -1, count: letters.count)
    }

    var count: Int { texts.count }
    func startCost(_ word: Int) -> Double { startCosts[word] }

    /// Cost of a complete word.
    func cost(of text: String) -> Double {
        let cost = min(CWLanguage.shared.cost(ofWord: text), familiar[text] ?? .infinity)
        guard let (call, place) = runTogether(text), CWLanguage.shared.isListed(place, atLeast: 2) else { return cost }
        return min(cost, self.cost(of: call) + 1 + CWLanguage.shared.cost(ofWord: place))
    }

    /// Divides a known callsign from what follows without a space, as in `W1AW/8MI`.
    private func runTogether(_ text: String) -> (call: String, rest: String)? {
        guard let slash = text.firstIndex(of: "/") else { return nil }
        let number = text.index(after: slash)
        guard number < text.endIndex, text[number].isNumber else { return nil }
        let call = String(text[...number]), rest = String(text[text.index(after: number)...])
        guard !rest.isEmpty, familiar[call] != nil || CWLanguage.shared.isListed(call) else { return nil }
        return (call, rest)
    }

    mutating func wordCost(_ word: Int) -> Double {
        if wordCosts[word].isNaN {
            wordCosts[word] = cost(of: texts[word])
        }
        return wordCosts[word]
    }

    func isListed(_ word: Int) -> Bool { CWLanguage.shared.isListed(texts[word]) }
    func mayBeListed(_ word: Int) -> Bool { CWLanguage.shared.startsListedWord(texts[word]) }

    mutating func adding(_ letter: Int, to word: Int) -> Int {
        let slot = word * letters.count + letter
        if next[slot] >= 0 { return Int(next[slot]) }
        let text = texts[word] + letters[letter]
        next[slot] = Int32(texts.count)
        next.append(contentsOf: repeatElement(-1, count: letters.count))
        texts.append(text)
        let cost = CWLanguage.shared.cost(ofStart: text)
        if let (call, rest) = runTogether(text), CWLanguage.shared.startsListedWord(rest) {
            startCosts.append(min(cost, self.cost(of: call) + 1 + CWLanguage.shared.cost(ofStart: rest)))
        } else {
            startCosts.append(familiarStarts.contains(text) ? min(cost, 3 + 0.4 * Double(text.count)) : cost)
        }
        wordCosts.append(.nan)
        return texts.count - 1
    }
}

/// Reads recorded keying by weighing two kinds of evidence: how well each length fits
/// the operator's timing, and whether the result looks like language. It then revises
/// the timing to suit the best reading, so each improves the other.
struct KeyingReader: Sendable {
    struct Letter {
        var text: String
        var end: Int
        var spaceAfter: Bool
        /// Which mark of the character was left out, if any. See `dropped`.
        var missing: Int?
        /// Which mark is a dit too many, if any.
        var extra: Int?
    }

    struct Reading {
        var letters: [Letter] = []
        var cost = Double.infinity
        var fist: Fist

        var text: String { letters.map { $0.text + ($0.spaceAfter ? " " : "") }.joined() }
    }

    /// How many times longer than within letters this sender's gaps between letters were so far. Nil if not known yet.
    var usualSpacing: Double?

    /// Every readable character, then `*` for marks that match none.
    private static let letters = MorseCode.allPatterns.map(\.text) + ["*"]
    /// Characters by number of marks. Bit n of `dahs` is set if mark n is a dah.
    private static let byLength: [[(letter: Int, dahs: UInt)]] = (0...8).map { length in
        MorseCode.allPatterns.enumerated().filter { $1.pattern.count == length }
            .map { letter, character in
                let dahs = character.pattern.enumerated().reduce(UInt(0)) { bits, mark in
                    mark.element == "-" ? bits | 1 << mark.offset : bits
                }
                return (letter, dahs)
            }
    }
    /// The same, for characters sent with one dit left out: a gap about three times as long as usual
    /// shows where it should have been. `missing` is the number of marks before it.
    private static let dropped: [[(letter: Int, dahs: UInt, missing: Int)]] = (0...8).map { length in
        MorseCode.allPatterns.enumerated().filter { $1.pattern.count == length + 1 && $1.text.first!.isLetter }
            .flatMap { letter, character in
                (1..<max(1, length)).compactMap { missing in
                    var pattern = Array(character.pattern)
                    guard pattern.remove(at: missing) == "." else { return nil }
                    let dahs = pattern.enumerated().reduce(UInt(0)) { $1.element == "-" ? $0 | 1 << $1.offset : $0 }
                    return (letter, dahs, missing)
                }
            }
    }
    private static let droppedCost = 7.0
    var words = WordTable(letters: Self.letters)
    /// How often each callsign has been read, and those read often enough to be believed.
    private var calls: [String: Int] = [:]
    private var familiar: [String: Double] = [:]
    /// Callsigns read once with confidence, by this reader.
    private(set) var sureCalls: Set<String> = []
    /// The same, from any station heard. The others in a contact send them too.
    var overheardCalls: Set<String> = [] {
        didSet { if overheardCalls != oldValue { updateFamiliar() } }
    }
    /// What a callsign costs that is expected or was read twice, and one that was read once.
    private static let familiarCost = 6.0, overheardCost = 8.0
    /// Callsigns likely to be sent, above all the user's own.
    var expectedCalls: Set<String> = [] {
        didSet { if expectedCalls != oldValue { updateFamiliar() } }
    }
    private static let beamWidth = 12
    /// Words less likely than this to be right are not shown. In simulated contacts, 9 in 10 of
    /// the words above it were right.
    private static let leastConfidence = 0.32
    /// Doubtful words are shown in small letters, unless there is so little evidence for their marks and gaps
    /// that they are probably noise. One or two marks are easily noise, so they need more.
    private static let leastDoubtfulSupport = 0.5, leastShortSupport = 0.9
    /// Callsigns less likely than this to be right are marked. Of new calls above it in simulated
    /// contacts nearly 9 in 10 were right; of those below, about half.
    private static let sureCall = 0.6
    static let languageWeight = 0.8

    /// Reads `elements`, trying each starting guess at the operator's timing.
    /// - Parameter wordEnded: whether the silence after the last element is already a word space.
    mutating func read(_ elements: [KeyingElement], startingFrom guesses: [Fist], wordEnded: Bool) -> Reading {
        if words.count > 20_000 { words = WordTable(letters: Self.letters, familiar: familiar) }
        var best = Reading(fist: guesses[0])
        for guess in guesses {
            let reading = search(elements, guess, wordEnded, &words)
            if reading.cost < best.cost { best = reading }
        }
        // With one guess the timing is already settled, so a single revision keeps up with drift.
        for _ in 0..<(guesses.count > 1 ? 3 : 1) {
            let fist = revise(best.fist, from: elements, best.letters)
            let revised = search(elements, fist, wordEnded, &words)
            if revised.cost >= best.cost - 0.01 { break }
            best = revised
        }
        return best
    }

    /// Takes note of callsigns in text that is settled. One heard twice is probably right.
    mutating func remember(_ text: String) {
        for word in text.split(separator: " ").map({ CWLanguage.withoutDoubt(String($0)) })
        where CWLanguage.looksLikeCallsign(word) {
            calls[word, default: 0] += 1
        }
        // Those marked as doubtful do not look like callsigns.
        sureCalls.formUnion(text.split(separator: " ").map(String.init).filter(CWLanguage.looksLikeCallsign))
        updateFamiliar()
    }

    private mutating func updateFamiliar() {
        var known: [String: Double] = [:]
        for call in overheardCalls.union(sureCalls) { known[call] = Self.overheardCost }
        for call in expectedCalls.union(calls.filter { $0.value >= 2 }.keys) { known[call] = Self.familiarCost }
        guard known != familiar else { return }
        familiar = known
        words = WordTable(letters: Self.letters, familiar: familiar)
    }

    // MARK: Finding the best text for given timing

    private struct Hypothesis {
        var cost: Double // Timing plus finished words.
        var total: Double // Also counts the unfinished word.
        var word: Int
        var position = -1, index = -1 // Where it continued from.
        var letter = 0
        var spaceAfter = false
        var missing: Int?
        /// The unfinished word has a character with a dit left out, so it has to be one that is known.
        var isRepaired = false
    }

    private func search(_ elements: [KeyingElement], _ fist: Fist, _ wordEnded: Bool,
                        _ words: inout WordTable) -> Reading {
        let count = elements.count
        func misfit(_ length: Double, _ typical: Double, _ spread: Double) -> Double {
            // Heavy-tailed: sloppy elements are unlikely but never impossible.
            let z = log(length / typical) / spread
            return 3 * log(1 + z * z / 5) + log(spread)
        }
        let dit = elements.map { misfit($0.mark, fist.dit, fist.markSpread) }
        let dah = elements.map { misfit($0.mark, fist.dah, fist.markSpread) }
        let inside = elements.map { misfit($0.gap, fist.elementGap, fist.gapSpread) }
        let between = elements.map { misfit($0.gap, fist.letterGap, fist.spaceSpread) }
        let word = elements.map {
            $0.gap > fist.wordGap ? log(fist.spaceSpread) : misfit($0.gap, fist.wordGap, fist.spaceSpread)
        }

        var beams = [[Hypothesis]](repeating: [], count: count + 1)
        beams[0] = [Hypothesis(cost: 0, total: 0, word: WordTable.empty)]
        for position in 0..<count {
            prune(&beams[position])
            let sources = beams[position]
            guard !sources.isEmpty else { continue }
            var gapCost = 0.0, gapExcess = 0.0, floor = 0.0
            var worst = 0.0, worstAt = 0 // The gap that is longest for one inside a character.
            for length in 1...min(8, count - position) {
                let end = position + length
                floor += min(dit[end - 1], dah[end - 1])
                if length > 1 {
                    gapCost += inside[end - 2]
                    let excess = inside[end - 2] - min(inside[end - 2], between[end - 2], word[end - 2])
                    gapExcess += excess
                    if excess > worst { worst = excess; worstAt = end - 2 }
                    if gapExcess - worst > 14 { break }
                }
                let isJoined = gapExcess <= 14
                // Characters whose marks are a tolerable fit, or a placeholder if none are.
                var options: [(letter: Int, cost: Double, missing: Int?)] = []
                for character in Self.byLength[length] where isJoined {
                    var cost = 0.0
                    for offset in 0..<length {
                        cost += character.dahs >> offset & 1 == 1 ? dah[position + offset] : dit[position + offset]
                    }
                    if cost - floor < 10 { options.append((character.letter, cost, nil)) }
                }
                if options.isEmpty, isJoined { options = [(Self.letters.count - 1, floor, nil)] }

                if worst > 0 {
                    let missing = worstAt - position + 1
                    let misfit = misfit(elements[worstAt].gap, 2 * fist.elementGap + fist.dit, fist.gapSpread)
                    for character in Self.dropped[length] where character.missing == missing {
                        var cost = misfit - inside[worstAt] + Self.droppedCost
                        for offset in 0..<length {
                            cost += character.dahs >> offset & 1 == 1 ? dah[position + offset] : dit[position + offset]
                        }
                        if cost - floor < 14 { options.append((character.letter, cost, missing)) }
                    }
                }

                let last = end == count
                let spaceCost = last ? (wordEnded ? 0 : .infinity) : word[end - 1]
                let joinCost = last ? (wordEnded ? .infinity : 0) : between[end - 1]
                for option in options {
                    for (index, from) in sources.enumerated() {
                        let text = words.adding(option.letter, to: from.word)
                        let base = from.cost + option.cost + gapCost
                        if from.isRepaired && option.missing != nil { continue }
                        let isRepaired = from.isRepaired || option.missing != nil
                        if isRepaired, !words.mayBeListed(text) { continue }
                        if spaceCost < joinCost + 12, !isRepaired || words.isListed(text) {
                            let cost = base + spaceCost + Self.languageWeight * words.wordCost(text)
                            beams[end].append(Hypothesis(
                                cost: cost, total: cost, word: WordTable.empty, position: position,
                                index: index, letter: option.letter, spaceAfter: true, missing: option.missing))
                        }
                        if joinCost < spaceCost + 12 {
                            let cost = base + joinCost
                            beams[end].append(Hypothesis(
                                cost: cost, total: cost + Self.languageWeight * words.startCost(text),
                                word: text, position: position, index: index, letter: option.letter,
                                missing: option.missing, isRepaired: isRepaired))
                        }
                    }
                }
            }
        }

        var reading = Reading(fist: fist)
        guard let best = beams[count].min(by: { $0.total < $1.total }) else { return reading }
        reading.cost = best.total + implausibility(of: fist)
        var step = best
        var position = count
        while step.position >= 0 {
            reading.letters.append(Letter(text: Self.letters[step.letter], end: position,
                                          spaceAfter: step.spaceAfter, missing: step.missing))
            position = step.position
            step = beams[position][step.index]
        }
        reading.letters.reverse()
        return reading
    }

    /// Keeps the best way to reach each unfinished word, and only the most promising of those.
    private func prune(_ beam: inout [Hypothesis]) {
        guard let lowest = beam.lazy.map(\.total).min() else { return }
        var kept: [Hypothesis] = []
        for hypothesis in beam where hypothesis.total < lowest + 14 {
            if let same = kept.firstIndex(where: { $0.word == hypothesis.word && $0.isRepaired == hypothesis.isRepaired }) {
                if hypothesis.total < kept[same].total { kept[same] = hypothesis }
            } else {
                kept.append(hypothesis)
            }
        }
        kept.sort { $0.total < $1.total }
        beam = Array(kept.prefix(Self.beamWidth))
    }

    /// What tells whether a word was read correctly.
    struct Clues {
        var elements = 0, letters = 0
        /// Mean and least evidence for its marks and gaps.
        var support = 0.0, leastSupport = 0.0
        /// How far its lengths are from the operator's usual ones, on average and at worst.
        var misfit = 0.0, worstMisfit = 0.0
        /// The share of the evidence that speaks against it.
        var contradiction = 0.0
        /// Language cost per letter.
        var language = 0.0

        /// Words can be forced onto keying too garbled to read, by supposing many marks lost and gaps filled.
        /// In simulated contacts, 99 in 100 of the words that were right are below this. Two overlapping
        /// stations on 40 m, read as TOGUES and FISHING, were mostly above it.
        /// - Parameter around: the same for everything the station sent lately. In a garbled passage, a word
        /// that happens to fit is not to be trusted either.
        func isForced(around: Double) -> Bool { contradiction > 0.035 || around > 0.035 && contradiction > 0.01 }

        /// Every mark and gap was heard clearly, with no great surprise in the timing. Then it was sent that way,
        /// whether or not it is a word.
        var isPlain: Bool { elements > 3 && support > 1.5 && leastSupport > 0.8 && worstMisfit < 2.5 }

        /// Probability that the word was read correctly, fitted to simulated contacts with known text.
        /// Clear keying is believed whatever it says; doubtful keying only if it makes sense.
        var confidence: Double {
            let least = min(max(leastSupport, -0.5), 2), language = min(max(language, 1), 6)
            let worst = min(worstMisfit, 5)
            let sum = 6.282 - 0.353 * least + 1.19 * min(max(support, 0), 2) - 0.293 * min(misfit, 1.5)
                - 1.435 * worst - 1.125 * language + (letters == 1 ? 2.121 : 0) - 0.032 * Double(min(letters, 10))
                - 0.332 * language * (2 - max(least, 0)) + 0.112 * language * worst
            return 1 / (1 + exp(-sum))
        }
    }

    /// Text for `letters`, which start at `elements[0]`, with doubtful words in small letters.
    /// - Parameter isEnded: whether the last word is complete.
    func text(_ letters: [Letter], in elements: [KeyingElement], _ fist: Fist, isEnded: Bool) -> String {
        var text = "", from = 0, start = 0, previous = ""
        let around = Self.contradiction(in: elements[...])
        for index in letters.indices where letters[index].spaceAfter || index == letters.count - 1 {
            let word = letters[from...index]
            let isWhole = letters[index].spaceAfter || isEnded
            let clues = clues(word, from: start, in: elements, fist)
            if !clues.isForced(around: around), clues.confidence >= (isWhole ? Self.leastConfidence : Self.leastConfidence / 2) || clues.isPlain {
                var shown = Self.divide(word, in: elements)
                if isWhole, clues.confidence < Self.sureCall {
                    shown = shown.split(separator: " ").map { word in
                        let isDoubtful = CWLanguage.looksLikeCallsign(String(word)) && calls[String(word)] == nil
                        return word + (isDoubtful ? CWLanguage.doubt : "")
                    }.joined(separator: " ")
                }
                text += shown + (letters[index].spaceAfter ? " " : "")
            } else if clues.support >= (clues.elements > 2 ? Self.leastDoubtfulSupport : Self.leastShortSupport) {
                let shown = Self.divide(word, in: elements)
                // What follows DE is surely meant as a callsign.
                let isCall = isWhole && previous == "DE" && CWLanguage.looksLikeCallsign(shown)
                text += (isCall ? shown + CWLanguage.doubt : shown.lowercased()) + (letters[index].spaceAfter ? " " : "")
            }
            previous = word.map(\.text).joined()
            from = index + 1
            start = letters[index].end
        }
        return text
    }

    /// Divides words that were run together, such as `5NNNY`, at the longest gap between letters
    /// that leaves words that are known.
    private static func divide(_ letters: ArraySlice<Letter>, in elements: [KeyingElement]) -> String {
        let text = letters.map(\.text).joined()
        // A break stands alone.
        if letters.count > 1, let first = letters.firstIndex(where: { $0.text == "=" }) {
            return [divide(letters[..<first], in: elements), "=", divide(letters[(first + 1)...], in: elements)]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        guard letters.count >= 4, !CWLanguage.shared.isKnown(text) else { return text }
        let gaps = letters.dropLast().map { elements[$0.end - 1].gap }.sorted()
        // Every part has to make sense; of the ways to do that, take the one with the longest gap.
        var best: (gap: Double, text: String)?
        for cut in letters.indices.dropFirst(2).dropLast() {
            let first = letters[..<cut].map(\.text).joined(), gap = elements[letters[cut - 1].end - 1].gap
            // Nothing but another word can follow a call such as W1AW/9, however short the gap.
            let isCallComplete = first.contains("/") && first.last!.isNumber
            // Nor can anything but a call follow the DE of DEW1AW.
            let isCallNext = first == "DE" && CWLanguage.looksLikeCallsign(letters[cut...].map(\.text).joined())
            // Plain words need a clear gap, or PATRICK becomes PAT and RICK.
            let least = isCallNext ? 0.6 : isCallComplete ? 0.8 : text.allSatisfy(\.isLetter) ? 1.25 : 1
            guard gap >= least * gaps[gaps.count / 2], gap > best?.gap ?? 0,
                  CWLanguage.shared.isKnown(first) else { continue }
            let rest = divide(letters[cut...], in: elements)
            guard rest.count > 1, rest.split(separator: " ").allSatisfy({ CWLanguage.shared.isKnown(String($0)) })
            else { continue }
            best = (gap, first + " " + rest)
        }
        return best?.text ?? text
    }

    /// The share of all evidence that speaks against these marks and gaps.
    private static func contradiction(in elements: ArraySlice<KeyingElement>) -> Double {
        var against: Float = 0, evidence: Float = 0
        for element in elements { against += element.against; evidence += element.evidence }
        return evidence > 0 ? Double(against / evidence) : 0
    }

    /// Clues about the word made of `letters[range]`.
    func clues(_ letters: ArraySlice<Letter>, from start: Int, in elements: [KeyingElement], _ fist: Fist) -> Clues {
        var clues = Clues()
        var position = start, supports: [Double] = [], misfits: [Double] = []
        // Even a sender with perfect timing hesitates at times, which casts no doubt on the word.
        let gapSpread = max(0.3, fist.gapSpread), spaceSpread = max(0.3, fist.spaceSpread)
        for letter in letters {
            var pattern = Array(MorseCode.anyPattern(for: letter.text) ?? "")
            if let missing = letter.missing { pattern.remove(at: missing) }
            if let extra = letter.extra { pattern.insert(".", at: extra) }
            for (offset, symbol) in pattern.enumerated() where position + offset < letter.end {
                let element = elements[position + offset], isLast = position + offset == letter.end - 1
                misfits.append(abs(log(element.mark / (symbol == "-" ? fist.dah : fist.dit))) / fist.markSpread)
                supports.append(Double(element.markSupport))
                guard position + offset + 1 < elements.count else { continue }
                supports.append(Double(element.gapSupport))
                if isLast, letter.spaceAfter {
                    misfits.append(max(0, log(fist.wordGap / element.gap)) / spaceSpread)
                } else {
                    let isDropped = letter.missing == offset + 1
                    let typical = isLast ? fist.letterGap : isDropped ? 2 * fist.elementGap + fist.dit : fist.elementGap
                    misfits.append(abs(log(element.gap / typical)) / (isLast ? spaceSpread : gapSpread))
                }
            }
            position = letter.end
        }
        clues.elements = position - start
        clues.contradiction = Self.contradiction(in: elements[start..<max(start, min(position, elements.count))])
        clues.letters = letters.count
        clues.support = supports.reduce(0, +) / Double(max(1, supports.count))
        clues.leastSupport = supports.min() ?? 0
        clues.misfit = misfits.reduce(0, +) / Double(max(1, misfits.count))
        clues.worstMisfit = misfits.max() ?? 0
        let text = letters.map(\.text).joined()
        clues.language = words.cost(of: text) / Double(letters.count)
        return clues
    }

    // MARK: Revising the timing

    private func implausibility(of fist: Fist) -> Double {
        func off(_ ratio: Double, _ normal: Double, _ spread: Double) -> Double {
            pow(log(ratio / normal) / spread, 2) / 2
        }
        // Unusual spacing is no surprise from somebody who was using it a moment ago.
        let ratio = fist.letterGap / fist.elementGap, spacing = off(ratio, 3.3, 0.4)
        let usual = usualSpacing.map { off(ratio, $0, 0.4) + 1 } ?? .infinity
        return off(fist.dah / fist.dit, 3, 0.25) + off(fist.elementGap / fist.dit, 1, 0.3)
            + min(spacing, usual) + off(fist.wordGap / fist.letterGap, 2.4, 0.3)
    }

    func revise(_ guess: Fist, from elements: [KeyingElement], _ letters: [Letter]) -> Fist {
        var dits: [Double] = [], dahs: [Double] = []
        var inside: [Double] = [], between: [Double] = [], words: [Double] = []
        var start = 0
        for letter in letters {
            defer { start = letter.end }
            guard var pattern = MorseCode.anyPattern(for: letter.text) else { continue }
            if let extra = letter.extra { pattern.insert(".", at: pattern.index(pattern.startIndex, offsetBy: extra)) }
            guard pattern.count == letter.end - start else { continue }
            for (offset, symbol) in pattern.enumerated() {
                let element = elements[start + offset]
                if symbol == "-" { dahs.append(element.mark) } else { dits.append(element.mark) }
                guard start + offset + 1 < elements.count else { continue } // Still running.
                if start + offset + 1 < letter.end {
                    inside.append(element.gap)
                } else if letter.spaceAfter {
                    words.append(element.gap)
                } else {
                    between.append(element.gap)
                }
            }
        }

        /// The typical length, held near `expected` until there is enough to go on.
        func typical(_ lengths: [Double], _ expected: Double) -> Double {
            guard !lengths.isEmpty else { return expected }
            let logs = lengths.map { log($0) }.sorted()
            let median = logs[logs.count / 2]
            let weight = Double(logs.count)
            return exp((median * weight + log(expected) * 2) / (weight + 2))
        }
        var fist = guess
        fist.dit = typical(dits, guess.dit)
        fist.dah = typical(dahs, guess.dah * fist.dit / guess.dit)
        fist.elementGap = typical(inside, guess.elementGap)
        fist.letterGap = typical(between, guess.letterGap)
        // A pause for thought is not a sign of wide spacing.
        fist.wordGap = typical(words.map { min($0, 4 * fist.letterGap) }, guess.wordGap)

        func spread(_ groups: [([Double], Double)], prior: Double, within limits: ClosedRange<Double>) -> Double {
            var total = 6 * prior * prior, count = 6.0
            for (lengths, typical) in groups {
                for length in lengths { total += min(pow(log(length / typical), 2), 0.4); count += 1 }
            }
            return min(max((total / count).squareRoot(), limits.lowerBound), limits.upperBound)
        }
        fist.markSpread = spread([(dits, fist.dit), (dahs, fist.dah)], prior: 0.2, within: 0.1...0.35)
        fist.gapSpread = spread([(inside, fist.elementGap)], prior: 0.3, within: 0.15...0.45)
        fist.spaceSpread = spread([(between, fist.letterGap)], prior: 0.3, within: 0.15...0.6)
        return fist
    }
}
