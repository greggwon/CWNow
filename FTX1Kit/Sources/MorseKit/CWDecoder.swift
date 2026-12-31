import Foundation

/// Decodes Morse code from mono audio: every station in the passband, and a running text that
/// follows the strongest.
///
/// It finds keyed tones within `searchWidth` of the expected pitch and follows each sender's
/// speed (about 6 to 50 WPM) automatically. Keying is judged against levels measured slightly
/// ahead of time, so text appears about a second late.
///
/// Recent keying is kept and re-read as more arrives, so the newest text may still change:
/// show `finished text + tentativeText`, where the first part only ever grows.
/// Doubtful words are in small letters. `(?)` follows a callsign that may well be wrong.
/// A new line starts when another station takes over, once it has sent enough to be worth reading.
public struct CWDecoder: Sendable {
    /// Frequency of the station being followed, in Hz.
    public private(set) var toneFrequency: Double
    /// Its estimated speed, or nil until enough code has been heard.
    public private(set) var wordsPerMinute: Double?
    /// The current reading of recent keying, which later code may revise.
    public private(set) var tentativeText = ""
    /// Whether a signal currently stands clear of the noise.
    public var hasSignal: Bool { pileup.followed(besides: nil) != nil }
    /// Everybody heard lately. See `PileupDecoder`.
    public var stations: [PileupDecoder.Station] { pileup.stations }

    /// Every character read lately, however little there is on a tone. It may be nonsense.
    public var fragments: [PileupDecoder.Fragment] { pileup.fragments }

    /// Callsigns likely to be sent, above all the user's own.
    public var expectedCalls: Set<String> {
        get { pileup.expectedCalls }
        set { pileup.expectedCalls = newValue }
    }

    public static func isCallsign(_ word: String) -> Bool { CWLanguage.looksLikeCallsign(word) }

    /// The callsign the user selected in a text, or part of: a double click stops at the slash in W1AW/4.
    /// Small letters and `(?)` do not matter, as the user has chosen it. Nil if it is no callsign, or more than one word.
    public static func callsign(selected range: Range<String.Index>, in text: String) -> String? {
        // The text may have changed since.
        guard !range.isEmpty, range.upperBound <= text.endIndex else { return nil }
        let chosen = text[range]
        guard let first = chosen.firstIndex(where: { !$0.isWhitespace }), let last = chosen.lastIndex(where: { !$0.isWhitespace }),
              !chosen[first...last].contains(where: \.isWhitespace) else { return nil }
        let start = text[..<first].lastIndex(where: \.isWhitespace).map(text.index(after:)) ?? text.startIndex
        let end = text[last...].firstIndex(where: \.isWhitespace) ?? text.endIndex
        let word = text[start..<end].uppercased().trimmingCharacters(in: .alphanumerics.inverted)
        return isCallsign(word) ? word : nil
    }

    /// The callsign a message to be sent gives as the sender's own: after DE, or the last in a CQ.
    public static func sender(of message: String) -> String? {
        let words = message.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if let de = words.lastIndex(of: "DE"), de + 1 < words.count, CWLanguage.looksLikeCallsign(words[de + 1]) { return words[de + 1] }
        return words.first == "CQ" ? words.last(where: CWLanguage.looksLikeCallsign) : nil
    }

    /// The callsign a message to be sent is addressed to: the first in it that is not one of `own`.
    public static func addressee(of message: String, own: Set<String>) -> String? {
        message.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
            .first { CWLanguage.looksLikeCallsign($0) && !own.contains($0) }
    }

    /// The station in the middle of an over, so that sending now would cover it. Nil if there is none.
    public var stationSending: Int? { current.flatMap { isInOver($0) == true ? $0 : nil } }

    /// The station sending right now, or a moment ago. Nil in any pause longer than one between words, when
    /// somebody listening may well know that the over has ended.
    public var stationKeying: Int? { current.flatMap { pileup.silence(onToneOf: $0) ?? 1 < 0.8 ? $0 : nil } }

    /// How far a station's signal stands above the noise, in dB. See `StrengthLog`.
    public func signalToNoise(of station: Int) -> Double? { pileup.signalToNoise(onToneOf: station) }

    /// Whether this station, or whoever took over on its tone, has yet to finish.
    public func isSending(_ station: Int) -> Bool {
        // If its tone is gone, it may have been found again as another station.
        isInOver(station) ?? (stationSending != nil)
    }

    private func isInOver(_ station: Int) -> Bool? {
        guard let silence = pileup.silence(onToneOf: station), let voice = pileup.reading(of: station) else { return nil }
        return silence < Self.longestPause(after: voice.finished + voice.tentative)
    }

    /// Silence that ends an over, in seconds, depending on whether its last words invite an answer.
    /// Measured on the air: some pause for 2.5 s between phrases, but in a contest an answer is due at once.
    static func longestPause(after text: String) -> Double {
        let words = text.split(whereSeparator: \.isWhitespace).suffix(2).map { CWLanguage.withoutDoubt(String($0)).uppercased() }
        guard let last = words.last else { return 3 }
        // BK is often run together with the word before.
        if ["K", "KN", "SK", "AR", "+"].contains(last) || last.hasSuffix("BK") || last.hasSuffix("?") { return 1 }
        if CWLanguage.looksLikeCallsign(last) || ["TU", "73", "72", "E", "EE", "73EE", "TUEE"].contains(last) { return 1.3 }
        // "5NN GA", "W1AW/4 GA"
        if words.count == 2, last != words[0], ["5NN", "599"].contains(words[0]) || last.count <= 2 && CWLanguage.looksLikeCallsign(words[0]) { return 1.3 }
        return 3
    }

    private var pileup: PileupDecoder
    /// The station being followed.
    private var current: Int?
    /// How many characters of each station's text have been passed on.
    private var passedOn: [Int: Int] = [:]
    private var lineStarted = false
    /// How many characters the present line has.
    private var lineLength = 0
    /// Lines completed by the last call, and the present one, which may still be corrected. Unlike the text
    /// that `process` returns, this puts each person's turn on a line of its own, with their callsign first.
    public private(set) var finishedTurns: [String] = []
    public var turns: String { lineStarted ? currentTurns(everything: true) : "" }
    /// The start of a line that may turn out to be only noise.
    private var held = ""
    /// Stations that have sent something worth reading.
    private var trusted: Set<Int> = []

    public init(sampleRate: Double, pitch: Double, searchWidth: Double = 250, maxStations: Int = 8) {
        pileup = PileupDecoder(sampleRate: sampleRate, pitch: pitch, searchWidth: searchWidth, maxStations: maxStations)
        toneFrequency = pitch
    }

    /// Consumes audio and returns text that is now final. See also `tentativeText`.
    public mutating func process(_ samples: [Float]) -> String {
        finishedTurns = []
        var text = ""
        // Short steps, so that a change of station is noticed wherever it falls in the audio.
        for start in stride(from: 0, to: samples.count, by: 2400) {
            pileup.process(Array(samples[start..<min(start + 2400, samples.count)]))
            text += follow()
        }
        return text
    }

    /// Ends the current passage, for example because reception was interrupted.
    public mutating func pause() -> String {
        pileup.pause()
        finishedTurns = []
        let text = follow() + take(everything: true) + endLine()
        current = nil
        tentativeText = ""
        return text
    }

    /// Call when the radio was tuned to another frequency. Ends the present passage, and does not take whoever is
    /// heard next for one of the stations heard before.
    public mutating func retune() -> String {
        let text = pause()
        pileup.forgetStations()
        return text
    }

    private mutating func follow() -> String {
        var text = ""
        if let next = pileup.followed(besides: current), next != current {
            text = take(everything: true) + endLine()
            current = next
        }
        text += take(everything: false)
        return text
    }

    /// What the followed station has sent since last time.
    private mutating func take(everything: Bool) -> String {
        guard let current, let voice = pileup.reading(of: current) else {
            tentativeText = ""
            return ""
        }
        toneFrequency = voice.pitch
        wordsPerMinute = voice.wordsPerMinute
        let done = passedOn[current] ?? 0
        let whole = everything ? voice.finished + voice.tentative : voice.finished
        // Counted from the start, because text once passed on is never taken back.
        let fresh = String(whole.dropFirst(done))
        passedOn[current] = max(done, whole.count)
        let rest = everything ? "" : String((voice.finished + voice.tentative).dropFirst(max(done, whole.count)))
        if lineStarted {
            tentativeText = rest
            lineLength += fresh.count
            return fresh
        }
        held += fresh
        guard isWorthReading(held, from: current) else {
            tentativeText = isWorthReading(held + rest, from: current) ? held + rest : ""
            return ""
        }
        defer { held = "" }
        lineStarted = true
        trusted.insert(current)
        tentativeText = rest
        lineLength = held.count
        return held
    }

    /// Noise and passing fragments make a stray word or two; a contact soon makes more, or a callsign.
    private func isWorthReading(_ text: String, from station: Int) -> Bool {
        Self.isWorthReading(text, isTrusted: trusted.contains(station))
    }

    static func isWorthReading(_ text: String, isTrusted: Bool = false) -> Bool {
        let all = text.split(whereSeparator: \.isWhitespace)
        // Weak stations may be doubtful throughout, but noise does not go on for long.
        if all.count(where: { $0.count > 1 }) >= 4 { return true }
        let words = all.filter { !$0.contains(where: \.isLowercase) }
            .map { CWLanguage.withoutDoubt(String($0)) }
        if isTrusted { return !words.isEmpty }
        return words.count { $0.count > 1 } >= 3
            || words.contains { ["CQ", "73", "5NN", "599", "QRZ?", "TNX"].contains($0) || CWLanguage.looksLikeCallsign($0) }
    }

    private func currentTurns(everything: Bool) -> String {
        guard let current, let voice = pileup.reading(of: current) else { return "" }
        let done = passedOn[current] ?? 0
        let whole = voice.finished + voice.tentative
        return Turns.lines(everything ? whole : String(whole.prefix(done)), pauses: voice.pauses, from: max(0, done - lineLength),
                           unsigned: pileup.label(of: current))
    }

    private mutating func endLine() -> String {
        defer {
            lineStarted = false
            held = ""
            lineLength = 0
        }
        guard lineStarted else { return "" }
        finishedTurns.append(currentTurns(everything: false))
        return "\n"
    }
}
