import Foundation

/// The characters as a tree of marks.
struct MarkTree: Sendable {
    struct Node: Sendable {
        var parent: Int, isDah: Bool, letter: Int
        /// Characters sent with a dit too many, and which mark is the extra one.
        var stretched: [(letter: Int, extra: Int)] = []
    }
    private(set) var nodes = [Node(parent: -1, isDah: false, letter: -1)]
    /// Parents come before their children. - Parameter patterns: what each letter number is made of.
    init(patterns: [String]) {
        var found: [String: Int] = ["": 0]
        func add(_ pattern: String) -> Int {
            for length in 1...pattern.count {
                let start = String(pattern.prefix(length))
                if found[start] == nil {
                    found[start] = nodes.count
                    nodes.append(Node(parent: found[String(pattern.prefix(length - 1))]!, isDah: start.last == "-", letter: -1))
                }
            }
            return found[pattern]!
        }
        for (letter, pattern) in patterns.enumerated() { nodes[add(pattern)].letter = letter }
        // A paddle held too long adds a dit to a run of them.
        for (letter, pattern) in patterns.enumerated() where pattern.count < 6 {
            let marks = Array(pattern)
            for index in marks.indices.dropFirst() where marks[index] == "." && marks[index - 1] == "."
                && (index + 1 == marks.count || marks[index + 1] == "-") {
                let longer = String(marks[...index]) + "." + String(marks[(index + 1)...])
                nodes[add(longer)].stretched.append((letter, index + 1))
            }
        }
    }
}

extension KeyingReader {
    /// Steps the evidence is divided into, per dit.
    private static let stepsPerDit = 7.0
    /// How many words are considered for each part of a character, and for each place a character may end.
    private static let choices = 6, wordChoices = 12
    /// The most that a mark lost in a fade, or noise filling a gap, counts against a reading.
    private static let fadeCost: Float = 7, fillCost: Float = 7
    /// What a dit too many counts against a reading. On 40 m, W1AW/4 sent the / as -...-. time after time.
    private static let stretchCost: Float = 4.5
    /// What it counts against a reading that the first dit of a word was cut short. Many transmitters take a moment
    /// to start after a pause: on 40 m, a station's H came out as a stub of 15 ms and three dits of 45, time after time.
    private static let clippedCost: Float = 3
    /// What it counts against a reading that somebody waited before the next dit of a letter, for as long as between
    /// letters. By hand some do so before the last dit: on 20 m, a station's L came out as `.-. .`, S as `.. .` and
    /// 5 as `.... .`, all in one over.
    private static let hesitationCost: Float = 8
    /// Readings this much worse than the best so far are given up.
    private static let margin: Float = 25

    private static func ditDensity(_ spread: Double) -> Float { Float(-log(spread * 2.5066)) }
    private static let tree = MarkTree(patterns: MorseCode.allPatterns.map(\.pattern))
    private struct Token { var score: Float = -.infinity, total: Float = -.infinity; var word: Int32 = 0, back: Int32 = -1 }
    private struct Step { var back: Int32, start: Int32, end: Int32, letter: Int32, spaced: Bool, extra: Int32 = -1 }

    /// Finds the words that best explain the evidence itself. Marks and gaps are not decided first: a dit lost in
    /// a fade, or a gap filled by a crash of static, has a limited cost and is outweighed by the rest of the word.
    mutating func align(_ evidence: [Float], _ fist: Fist, wordEnded: Bool) -> (elements: [KeyingElement], starts: [Int], letters: [Letter])? {
        let g = max(1, Int((fist.unit / Self.stepsPerDit).rounded())), count = evidence.count / g
        guard count > 4 else { return nil }
        var sums = [Float](repeating: 0, count: count + 1)
        for t in 0..<count { var e: Float = 0; for i in 0..<g { e += evidence[t * g + i] }; sums[t + 1] = sums[t] + e }
        let step = Double(g)
        // The evidence for the key being down, and for it being up, each on its own.
        var downs = [Float](repeating: 0, count: count + 1), ups = downs
        for t in 0..<count {
            let value = sums[t + 1] - sums[t]
            downs[t + 1] = downs[t] + max(0, value)
            ups[t + 1] = ups[t] + max(0, -value)
        }
        func costs(_ typical: Double, _ spread: Double, from low: Double, to high: Double, plus: Double = 0) -> (first: Int, values: [Float]) {
            let first = max(1, Int((typical * low / step).rounded(.down))), last = max(first + 1, Int((typical * high / step).rounded(.up)))
            return (first, (first...last).map { d in
                let z = log(Double(d) * step / typical) / spread
                // Every kind of gap is measured on the same scale. A true density would favour the shorter kinds.
                return Float(plus - 4 * log(1 + z * z / 5) - log(spread * fist.unit * 2.5066 / step))
            })
        }
        let markSpread = max(0.12, fist.markSpread), gapSpread = max(0.15, fist.gapSpread), spaceSpread = max(0.15, fist.spaceSpread)
        let split = (fist.dit * fist.dah).squareRoot()
        let dit = costs(fist.dit, markSpread, from: 0.45, to: max(1.5, split / fist.dit * 1.1)), dah = costs(fist.dah, markSpread, from: 0.5, to: 1.8)
        let inside = costs(fist.elementGap, gapSpread, from: 0.2, to: 2.4)
        // The same after a dit, but also with a gap as long as that between letters.
        let slowest = max(inside.first + inside.values.count - 1, Int(fist.letterGap / step))
        let hesitant = (inside.first...slowest).map { d -> Float in
            max(d - inside.first < inside.values.count ? inside.values[d - inside.first] : -.infinity,
                Double(d) * step > 1.6 * fist.elementGap ? -Self.hesitationCost : -.infinity)
        }
        let between = costs(fist.letterGap, spaceSpread, from: 0.25, to: 3), word = costs(fist.wordGap, spaceSpread, from: 0.4, to: 1, plus: 1.5)
        let clipped = Self.ditDensity(markSpread * fist.unit / step) - Self.clippedCost
        let longest = word.first + word.values.count - 1, longCost = word.values.last!
        let nodes = Self.tree.nodes, n = nodes.count, k = Self.choices, wide = Self.wordChoices, fade = Self.fadeCost, fill = Self.fillCost
        let language = Float(Self.languageWeight)
        var steps: [Step] = []; steps.reserveCapacity(20_000)
        // `after`: a mark of the node just ended. `before`: ready for the next mark. Root's `before` starts a character.
        var after = [Token](repeating: Token(), count: (count + 1) * n * k), before = [Token](repeating: Token(), count: (count + 1) * n * k)
        var hasAfter = [Bool](repeating: false, count: (count + 1) * n), hasBefore = hasAfter
        // Characters just ended, with the word going on or complete.
        var joined = [Token](repeating: Token(), count: (count + 1) * wide), spaced = joined
        var paused = [Token](repeating: Token(), count: wide), top = [Float](repeating: -.infinity, count: count + 1)
        func insert(_ token: Token, _ list: UnsafeMutablePointer<Token>, _ size: Int) {
            guard token.total > list[size - 1].total else { return }
            var at = size - 1
            for i in 0..<size where list[i].word == token.word && list[i].total > -.infinity {
                if list[i].total >= token.total { return }
                at = i; break
            }
            while at > 0, list[at - 1].total < token.total { list[at] = list[at - 1]; at -= 1 }
            list[at] = token
        }
        let margin = Self.margin
        var best = Token()
        sums.withUnsafeBufferPointer { sums in after.withUnsafeMutableBufferPointer { after in before.withUnsafeMutableBufferPointer { before in
        hasAfter.withUnsafeMutableBufferPointer { hasAfter in hasBefore.withUnsafeMutableBufferPointer { hasBefore in
        joined.withUnsafeMutableBufferPointer { joined in spaced.withUnsafeMutableBufferPointer { spaced in
            func filled(_ from: Int, _ to: Int) -> Float { max(0, sums[to] - sums[from] - fill) }
            for t in 0...count {
                var peak = -Float.infinity
                // Marks ending here.
                for node in 1..<n {
                    let parent = nodes[node].parent, lengths = nodes[node].isDah ? dah : dit
                    let list = after.baseAddress! + (t * n + node) * k
                    for (offset, cost) in lengths.values.enumerated() {
                        let start = t - lengths.first - offset
                        if start < 0 { break }
                        guard hasBefore[start * n + parent] else { continue }
                        let gain = max(sums[t] - sums[start], -fade) + cost
                        let from = before.baseAddress! + (start * n + parent) * k
                        for i in 0..<k where from[i].total > top[start] - margin {
                            let token = Token(score: from[i].score + gain, total: from[i].total + gain, word: from[i].word, back: Int32(start * n + parent) &* Int32(k) &+ Int32(i))
                            insert(token, list, k)
                        }
                    }
                    if parent == 0, !nodes[node].isDah {
                        for length in 1..<max(1, dit.first) where t >= length && hasBefore[(t - length) * n] {
                            let start = t - length, gain = max(sums[t] - sums[start], -fade) + clipped
                            let from = before.baseAddress! + start * n * k
                            // Only at the start of a word.
                            for i in 0..<k where from[i].word == 0 && from[i].total > top[start] - margin {
                                insert(Token(score: from[i].score + gain, total: from[i].total + gain, word: 0, back: Int32(start * n) &* Int32(k) &+ Int32(i)), list, k)
                            }
                        }
                    }
                    guard list[0].total > -.infinity else { continue }
                    peak = max(peak, list[0].total)
                }
                top[t] = peak
                for node in 1..<n {
                    let list = after.baseAddress! + (t * n + node) * k
                    guard list[0].total > peak - margin else { continue }
                    hasAfter[t * n + node] = true
                    for i in 0..<k where list[i].total > peak - margin {
                        // Turn the place it came from into a step that stays.
                        let place = Int(list[i].back), source = before[place]
                        steps.append(Step(back: source.back, start: Int32(place / k / n), end: Int32(t), letter: -1, spaced: false))
                        list[i].back = Int32(steps.count - 1)
                        let own = nodes[node].letter >= 0 ? [(letter: nodes[node].letter, extra: -1)] : []
                        for (letter, extra) in own + nodes[node].stretched {
                            let text = words.adding(letter, to: Int(list[i].word))
                            let base = list[i].score - (extra < 0 ? 0 : Self.stretchCost)
                            let going = Token(score: base, total: base - language * Float(words.startCost(text)), word: Int32(text), back: 0)
                            let score = base - language * Float(words.wordCost(text))
                            let done = Token(score: score, total: score, word: 0, back: 0)
                            for (isSpaced, new) in [(false, going), (true, done)] {
                                let ends = (isSpaced ? spaced : joined).baseAddress! + t * wide
                                guard new.total > ends[wide - 1].total else { continue }
                                var new = new
                                let last = steps[Int(list[i].back)]
                                steps.append(Step(back: last.back, start: last.start, end: last.end, letter: Int32(letter), spaced: isSpaced, extra: Int32(extra)))
                                new.back = Int32(steps.count - 1)
                                if isSpaced { // All of these start afresh, so only the best can matter.
                                    if new.total > ends[0].total { ends[0] = new }
                                } else { insert(new, ends, wide) }
                                if isSpaced == wordEnded, new.total > best.total { best = new }
                            }
                        }
                    }
                }
                // Gaps ending here: inside a character,
                var ready = -Float.infinity
                for node in 1..<n {
                    let list = before.baseAddress! + (t * n + node) * k
                    for (offset, cost) in (nodes[node].isDah ? inside.values : hesitant).enumerated() {
                        let start = t - inside.first - offset
                        if start < 0 { break }
                        guard hasAfter[start * n + node] else { continue }
                        let from = after.baseAddress! + (start * n + node) * k, gain = cost + filled(start, t)
                        for i in 0..<k where from[i].total > top[start] - margin {
                            insert(Token(score: from[i].score + gain, total: from[i].total + gain, word: from[i].word, back: from[i].back), list, k)
                        }
                    }
                    if list[0].total > -.infinity { hasBefore[t * n + node] = true; ready = max(ready, list[0].total) }
                }
                // between characters,
                let list = before.baseAddress! + t * n * k
                for (offset, cost) in between.values.enumerated() {
                    let start = t - between.first - offset
                    if start < 0 { break }
                    let gain = cost + filled(start, t)
                    for i in 0..<wide where joined[start * wide + i].total > -.infinity {
                        var token = joined[start * wide + i]; token.score += gain; token.total += gain
                        insert(token, list, k)
                    }
                }
                // and between words.
                for (offset, cost) in word.values.enumerated() {
                    let start = t - word.first - offset
                    if start < 0 { break }
                    guard spaced[start * wide].total > -.infinity else { continue }
                    var token = spaced[start * wide]; let gain = cost + filled(start, t); token.score += gain; token.total += gain
                    insert(token, list, k)
                }
                if t > longest, spaced[(t - longest - 1) * wide].total > paused[0].total { paused[0] = spaced[(t - longest - 1) * wide] }
                if paused[0].total > -.infinity { var token = paused[0]; token.score += longCost; token.total += longCost; insert(token, list, k) }
                insert(Token(score: 0, total: 0, word: 0, back: -1), list, k)
                hasBefore[t * n] = true
                top[t] = max(top[t], ready, list[0].total)
            }
        }}}}}}}
        guard best.total > 0 else { return nil }
        var chain: [Step] = [], at = Int(best.back)
        while at >= 0 { chain.append(steps[at]); at = Int(steps[at].back) }
        chain.reverse()
        var elements: [KeyingElement] = [], starts: [Int] = [], letters: [Letter] = []
        for (index, step) in chain.enumerated() {
            let start = Int(step.start), end = Int(step.end), next = index + 1 < chain.count ? Int(chain[index + 1].start) : count
            let quiet = max(end + 1, min(next, end + Int(fist.letterGap / Double(g))))
            let silence = min(count, quiet), against = ups[end] - ups[start] + downs[silence] - downs[end]
            // A dit cut short was sent in full, so it says nothing about the operator's timing.
            let mark = end - start < dit.first ? fist.dit : Double((end - start) * g)
            elements.append(KeyingElement(mark: mark, gap: Double(max(1, next - end) * g),
                                          markSupport: (sums[end] - sums[start]) / Float((end - start) * g),
                                          gapSupport: end < count ? (sums[end] - sums[min(count, quiet)]) / Float((quiet - end) * g) : 0,
                                          against: against, evidence: against + downs[end] - downs[start] + ups[silence] - ups[end]))
            starts.append(start * g)
            if step.letter >= 0 {
                letters.append(Letter(text: MorseCode.allPatterns[Int(step.letter)].text, end: index + 1, spaceAfter: step.spaced,
                                      extra: step.extra < 0 ? nil : Int(step.extra)))
            }
        }
        return (elements, starts, letters)
    }
}
