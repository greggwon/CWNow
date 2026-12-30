import Foundation

/// Keeps recent evidence of keying and the best reading of it.
/// Durations are in hops.
struct MorseTiming: Sendable {
    /// Reading of the keying still held, open to revision.
    private(set) var tentativeText = ""
    /// Estimated dit length.
    var unit: Double? { fist?.unit }

    private var evidence: [Float] = []
    /// The newest evidence from before anything was heard clearly. A transmission may start faintly.
    private var leadIn: [Float] = []
    private var elements: [KeyingElement] = []
    private var starts: [Int] = []
    private var fist: Fist?
    private var reader = KeyingReader()
    var expectedCalls: Set<String> {
        get { reader.expectedCalls }
        set { reader.expectedCalls = newValue }
    }
    var overheardCalls: Set<String> {
        get { reader.overheardCalls }
        set { reader.overheardCalls = newValue }
    }
    var sureCalls: Set<String> { reader.sureCalls }
    /// The letters of `tentativeText`.
    private var letters: [KeyingReader.Letter] = []
    private var sinceDetection = 0
    /// Hops at the end of the evidence with the key up.
    private var silence = Int.max / 2
    /// How many elements, and how much of the silence after them, the tentative text covers.
    private var readElements = 0
    private var readSilence = Silence.none
    private enum Silence: Int { case none, letter, word }
    private var elementsAtSurvey = 0
    /// How often somebody stopped sending for long enough that another may be next.
    private(set) var pauses = 0
    /// Whether anything was heard since the last line break.
    private var lineStarted = false

    /// The latest gaps between letters and dahs, in the text that is no longer held.
    private var past = Habits()
    struct Habits {
        var letterGaps: [Double] = [], dahs: [Double] = []
        /// How much each varies: the median distance from the usual length, as a share of it. Nil until there are enough.
        var gapSpread: Double? { Self.spread(letterGaps) }
        var dahSpread: Double? { Self.spread(dahs) }

        private static let least = 15, most = 40
        private static func spread(_ lengths: [Double]) -> Double? {
            let sorted = lengths.sorted()
            guard sorted.count >= least else { return nil }
            let usual = sorted[sorted.count / 2]
            return sorted.map { abs($0 - usual) }.sorted()[sorted.count / 2] / usual
        }

        fileprivate func adding(_ letters: ArraySlice<KeyingReader.Letter>, _ elements: [KeyingElement], _ fist: Fist?) -> Habits {
            guard let fist, let end = letters.last?.end else { return self }
            let split = (fist.dit * fist.dah).squareRoot()
            let gaps = letters.filter { !$0.spaceAfter && $0.end < elements.count }.map { elements[$0.end - 1].gap }
            let long = elements.prefix(end).map(\.mark).filter { $0 > split }
            return Habits(letterGaps: (letterGaps + gaps).suffix(Self.most), dahs: (dahs + long).suffix(Self.most))
        }
    }
    var habits: Habits { past.adding(letters[...], elements, fist) }

    private let hopSeconds: Double
    private let unitCandidates: [Double]

    // Enough context to judge timing and words, about 25 letters, before text becomes final.
    private static let mostElements = 75
    private static let keptElements = 45
    private static let detectionInterval = 8
    /// An eighth of a second: a dah at a usual speed.
    private static let longestLeadIn = 30

    init(hopSeconds: Double) {
        self.hopSeconds = hopSeconds
        // 6 to 55 WPM.
        unitCandidates = Array(sequence(first: 0.022 / hopSeconds) { $0 * 1.1 }
            .prefix { $0 <= 0.2 / hopSeconds })
    }

    /// Advances one hop with the key clearly up or down.
    mutating func advance(down: Bool) -> String { advance(evidence: down ? 4 : -4) }

    /// Advances one hop and returns text that will no longer change.
    /// - Parameter value: log likelihood ratio of the key being down rather than up.
    mutating func advance(evidence value: Float) -> String {
        if evidence.isEmpty {
            guard value > 0 else {
                if leadIn.count >= Self.longestLeadIn { leadIn.removeFirst() }
                leadIn.append(value)
                return ""
            }
            evidence = leadIn
            leadIn = []
        }
        evidence.append(value)
        sinceDetection += 1
        guard sinceDetection >= Self.detectionInterval else { return "" }
        sinceDetection = 0
        detect()
        return interpret()
    }

    /// Ends the current passage, returning its text and a line break if there was any.
    mutating func finish() -> String {
        detect()
        silence = Int.max / 2
        let text = (interpret() + tentativeText).trimmingCharacters(in: .whitespaces)
        reset()
        guard lineStarted else { return "" }
        lineStarted = false
        return text + "\n"
    }

    private mutating func reset() {
        past = habits
        learnSpacing()
        evidence.removeAll(keepingCapacity: true)
        elements = []
        starts = []
        letters = []
        tentativeText = ""
        readElements = 0
        readSilence = .none
        elementsAtSurvey = 0
    }

    private mutating func learnSpacing() {
        guard let fist, past.letterGaps.count >= 5 else { return }
        reader.usualSpacing = past.letterGaps.sorted()[past.letterGaps.count / 2] / fist.elementGap
    }

    private mutating func detect() {
        var best: KeyingDetector.Result?
        if let fist { best = KeyingDetector.detect(evidence, fist: fist) }
        // Now and then consider that the speed is quite different from what was assumed.
        let count = best?.elements.count ?? 0
        if fist == nil || (count < 12 && count != elementsAtSurvey) || count >= elementsAtSurvey + 12 {
            elementsAtSurvey = count
            var most = (best?.score ?? 0) + 3, found: Fist?
            // The newest few seconds are enough to judge by.
            let recent = evidence.count > 2000 ? Array(evidence.suffix(2000)) : evidence
            if recent.count < evidence.count, let fist { most = KeyingDetector.detect(recent, fist: fist).score + 3 }
            for unit in unitCandidates {
                let candidate = Fist(unit: unit)
                let result = KeyingDetector.detect(recent, fist: candidate)
                if result.score > most { most = result.score; found = candidate }
            }
            if let found {
                fist = found
                best = KeyingDetector.detect(evidence, fist: found)
            }
        }
        guard let best else { return }
        elements = best.elements
        starts = best.starts
        silence = best.endsInMark ? 0 : Int(elements.last?.gap ?? Double(evidence.count))
    }

    private mutating func interpret() -> String {
        guard let current = fist, !elements.isEmpty else {
            // Nothing but noise so far.
            if Double(evidence.count) * hopSeconds > 3 { evidence.removeFirst(evidence.count / 2) }
            return ""
        }
        lineStarted = true
        let seconds = Double(silence) * hopSeconds
        var state = Silence.none
        if Double(silence) > current.letterBoundary { state = .letter }
        if Double(silence) > current.wordBoundary { state = .word }
        var finished = ""
        if state != .none, elements.count != readElements || state != readSilence {
            readElements = elements.count
            readSilence = state
            finished += reread(wordEnded: state == .word)
        }
        // With such widely spaced letters, 1.5 seconds may be no more than the gap between two of them.
        let isLong = seconds > max(1.5, 1.5 * current.wordGap * hopSeconds)
        if state == .word, seconds > 5 || (isLong && elements.count > 25) {
            // The end of an over. Whoever sends next may have a different fist.
            finished += tentativeText
            reader.remember(tentativeText)
            reset()
            pauses += 1
        }
        return finished
    }

    /// Reads the recorded keying afresh and returns text that has become final.
    private mutating func reread(wordEnded: Bool) -> String {
        guard let current = fist else { return "" }
        var guesses = [current]
        if elements.count < 12 || elements.count % 5 == 0 {
            guesses += [Fist(unit: current.unit), Fist(unit: current.unit, stretch: 1.7),
                        Fist(unit: current.unit, stretch: 2.5),
                        // Code practice at 5 to 13 WPM has letters at 15 WPM or more, with long gaps between them.
                        Fist(unit: current.unit, stretch: 4), Fist(unit: current.unit, stretch: 6.3)]
        }
        let reading = reader.read(elements, startingFrom: guesses, wordEnded: wordEnded)
        var used = reading.fist
        letters = reading.letters
        let detected = elements.count
        // That was good enough to learn the timing. Now read whole words straight from the evidence.
        if let whole = reader.align(evidence, used, wordEnded: wordEnded) {
            (elements, starts, letters) = whole
            used = reader.revise(used, from: elements, letters)
        }
        fist = used
        tentativeText = reader.text(letters, in: elements, used, isEnded: wordEnded)
        let held = evidence.count
        let settled = settle(used)
        // Compared with the next detection, which may divide the keying differently.
        if evidence.count == held { readElements = detected }
        return settled
    }

    /// Makes the oldest text final once there is plenty after it.
    private mutating func settle(_ fist: Fist) -> String {
        guard elements.count > Self.mostElements else { return "" }
        let old = letters.prefix { elements.count - $0.end >= Self.keptElements }
        // Cut between words, so the language evidence for the rest stays whole.
        guard let cut = old.lastIndex(where: \.spaceAfter) ?? old.indices.last else { return "" }
        let done = Array(letters[...cut])
        let finished = reader.text(done, in: elements, fist, isEnded: true)
        reader.remember(finished)

        let end = letters[cut].end
        past = past.adding(letters[...cut], elements, fist)
        learnSpacing()
        evidence.removeSubrange(..<max(0, starts[end] - 2))
        elements.removeSubrange(..<end)
        starts.removeSubrange(..<end)
        letters = letters[(cut + 1)...].map {
            KeyingReader.Letter(text: $0.text, end: $0.end - end, spaceAfter: $0.spaceAfter, extra: $0.extra)
        }
        readElements = elements.count
        elementsAtSurvey = elements.count
        tentativeText = reader.text(letters, in: elements, fist, isEnded: readSilence == .word)
        return finished
    }
}
