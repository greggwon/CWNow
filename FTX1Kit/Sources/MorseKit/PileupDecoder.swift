import Foundation

/// Decodes several stations at once, telling them apart by tone.
public struct PileupDecoder: Sendable {
    /// One station heard in the passband.
    public struct Station: Sendable, Identifiable, Equatable {
        public let id: Int
        /// The same for everybody who takes turns on one tone.
        public var toneID: Int { id % Self.signerStep }
        static let signerStep = 1_000_000
        public var toneFrequency: Double
        public var wordsPerMinute: Double?
        /// What it seems to be sent with. Nil if not known yet.
        public var keying: Keying?
        /// Everything it has sent, with a line break after each over. The newest few words may still be corrected.
        public var text: String
        public var isHeard: Bool
        /// Who signed this text with DE.
        public var sender: String?
        /// Who this may be, if it has not given its callsign clearly: whom the other station on its tone calls, or a guess.
        public var likelyCallsign: String?

        /// How much of the text the user has cleared. Callsigns in it no longer count.
        var cleared = 0

        public init(id: Int, toneFrequency: Double, wordsPerMinute: Double? = nil, keying: Keying? = nil, text: String,
                    isHeard: Bool, sender: String? = nil, likelyCallsign: String? = nil) {
            self.id = id
            self.toneFrequency = toneFrequency
            self.wordsPerMinute = wordsPerMinute
            self.keying = keying
            self.text = text
            self.isHeard = isHeard
            self.sender = sender
            self.likelyCallsign = likelyCallsign
        }

        /// How much the user is likely to want to answer this station rather than another heard at about the same time:
        /// 2 if it calls the user, 1 if it calls CQ, and 0 for anybody else, such as somebody else who answers that CQ.
        /// - Parameter own: the user's callsigns.
        public func priority(for own: Set<String>) -> Int {
            let words = text.suffix(300).split(whereSeparator: \.isWhitespace).suffix(25).map { CWLanguage.withoutDoubt(String($0)) }
            // Not if it has called somebody else or CQ since.
            let isToUser = words.lastIndex(where: own.contains).map { index in
                !words[index...].contains { $0 == "CQ" || CWLanguage.looksLikeCallsign($0) && !own.contains($0) && $0 != callsign && $0 != likelyCallsign }
            }
            return isToUser == true ? 2 : words.contains { $0 == "CQ" || OwnCallsign.isContest($0) } ? 1 : 0
        }

        /// The station's own callsign: the one it signed with, or else the one that `OwnCallsign` finds.
        public var callsign: String? {
            if let sender, cleared == 0 { return sender }
            let own = OwnCallsign(String(StationBoard.rest(of: text, after: cleared)))
            // The whole call, if it signed only part of it here.
            if let sender, own.heard.contains(where: { sender.hasPrefix($0) }) { return sender }
            return own.call
        }
    }

    /// Stations in order of tone, once enough has been heard to be worth showing.
    /// If there are too many, those heard longest ago are left out.
    public var stations: [Station] {
        let all = channels.flatMap { channel in
            channel.voices.filter(\.isWorthShowing).map { voice in
                (voice, isHeard: voice.id == channel.current && channel.threshold.hasSignal)
            }
        }
        var stations = all.sorted { $0.0.lastHeard > $1.0.lastHeard }.prefix(maxStations)
            .flatMap { voice, isHeard in
                // Several people may take turns on this tone. Each who signs gets a place of their own,
                // and what nobody signed keeps the first.
                var signers = 0
                return Turns.split(voice.text, pauses: voice.pauses, overs: voice.overs).map { part in
                    if part.sender != nil { signers += 1 }
                    return Station(id: part.sender == nil ? voice.id : voice.id + signers * Station.signerStep, toneFrequency: voice.pitch,
                                   wordsPerMinute: voice.timing.unit.map { 1.2 / ($0 * bank.hopSeconds) },
                                   keying: Keying(voice.timing.habits),
                                   text: part.text, isHeard: isHeard && part.isLatest, sender: part.sender)
                }
            }
            .sorted { ($0.toneFrequency, $0.id) < ($1.toneFrequency, $1.id) }
        for index in stations.indices where stations[index].callsign == nil {
            let guess = OwnCallsign(stations[index].text).guess
            stations[index].likelyCallsign = guess.flatMap { expectedCalls.contains($0) ? nil : $0 }
            // Better is what the other calls it, if there are just the two of them.
            let others = stations.indices.filter { $0 != index && abs(stations[$0].toneFrequency - stations[index].toneFrequency) < Self.sameContact }
            guard others.count == 1, let own = stations[others[0]].callsign else { continue }
            if let partner = Self.partner(of: own, in: stations[others[0]].text), !expectedCalls.contains(partner) {
                stations[index].likelyCallsign = partner
            } else if stations[index].likelyCallsign == own {
                stations[index].likelyCallsign = nil
            }
        }
        return stations
    }

    /// People in contact are within this many hertz, or they would not hear each other well.
    private static let sameContact = 20.0

    /// Whom a station called last, as in `W0VTT DE W7RF`.
    static func partner(of call: String, in text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace).map { CWLanguage.withoutDoubt(String($0)) }
        for index in words.indices.dropFirst().dropLast().reversed() where words[index] == "DE" {
            let other = words[index - 1]
            // The end of the signature may have a K run together with it.
            if words[index + 1].hasPrefix(call) || call.hasPrefix(words[index + 1]), other != call, CWLanguage.looksLikeCallsign(other) { return other }
        }
        return nil
    }

    /// Corrects a doubtful callsign in the last line or two that is one letter off from one that somebody else sent
    /// clearly just after. It remains doubtful, and the text as long as it was. Nil if there is none.
    static func corrected(_ text: String, to call: String) -> String? {
        let ends = text.indices.reversed().lazy.filter { text[$0].isNewline }.prefix(2)
        let start = ends.count == 2 ? text.index(after: ends.last!) : text.startIndex
        for word in text[start...].split(whereSeparator: \.isWhitespace) where word.hasSuffix(CWLanguage.doubt) {
            let shown = CWLanguage.withoutDoubt(String(word))
            guard shown.count == call.count, zip(shown, call).count(where: { $0 != $1 }) == 1 else { continue }
            return text.replacingCharacters(in: word.startIndex..<word.endIndex, with: call + CWLanguage.doubt)
        }
        return nil
    }

    /// What to call whoever sends on a tone without having signed, if there are others.
    func label(of id: Int) -> String? {
        let stations = stations
        guard stations.count(where: { $0.toneID != id }) > 0, let own = stations.last(where: { $0.toneID == id && $0.sender == nil }) else { return nil }
        if let call = own.callsign { return call }
        return own.likelyCallsign.map { $0 + CWLanguage.doubt } ?? "\(Int(own.toneFrequency.rounded())) Hz"
    }

    /// The station most worth following: the strongest sending now, but whoever is being
    /// followed keeps the floor until a second after falling silent.
    /// What was read on each tone, also where it is too little to count as a station.
    public struct Fragment: Sendable, Equatable {
        public let id: Int
        public let text: String
    }
    var fragments: [Fragment] {
        channels.flatMap(\.voices).filter { $0.isWorthShowing || $0.isKeying }.sorted { $0.id < $1.id }.compactMap { voice in
            let text = voice.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return text.isEmpty ? nil : Fragment(id: voice.id, text: text)
        }
    }

    func followed(besides current: Int?) -> Int? {
        var best: (id: Int, strength: Float)?
        for channel in channels where channel.threshold.hasSignal {
            guard let voice = channel.voices.first(where: { $0.id == channel.current }), voice.isWorthShowing,
                  Double(bank.hops - voice.lastHeard) * bank.hopSeconds < 1 else { continue }
            if voice.id == current { return current }
            if channel.strength > best?.strength ?? 0 { best = (voice.id, channel.strength) }
        }
        return best?.id
    }

    /// Seconds since anybody last sent on the tone of this station, up to the newest audio. Nil if the tone is gone.
    func silence(onToneOf id: Int) -> Double? {
        guard let channel = channels.first(where: { $0.voices.contains { $0.id == id } }),
              let last = channel.voices.map(\.lastHeard).max() else { return nil }
        let unjudged = min(lookahead, bank.hops)
        // The end has not been judged yet, but a mark that has begun there already shows.
        if channel.isMark, channel.lastMark == bank.hops { return 0 }
        // Once the signal is out of sight the threshold sinks, and noise would pass for one.
        if channel.threshold.hasSignal {
            let marks = (0..<unjudged).filter { bank.level(channel.band, ago: $0) > 0.25 * channel.loudness
                && channel.threshold.isDown(bank.level(channel.band, ago: $0), whileMark: false) }
            if marks.count > 4 { return Double(marks[0]) * bank.hopSeconds }
        }
        return Double(bank.hops - max(last, channel.lastMark) + unjudged) * bank.hopSeconds
    }

    func reading(of id: Int) -> (pitch: Double, wordsPerMinute: Double?, finished: String, tentative: String, pauses: [Int])? {
        for channel in channels {
            guard let voice = channel.voices.first(where: { $0.id == id }) else { continue }
            return (voice.pitch, voice.timing.unit.map { 1.2 / ($0 * bank.hopSeconds) },
                    voice.finished, voice.tentative, voice.pauses)
        }
        return nil
    }

    /// How far the key-down level on a station's tone stands above the noise beside it, in dB.
    func signalToNoise(onToneOf id: Int) -> Double? {
        guard let channel = channels.first(where: { $0.voices.contains { $0.id == id } }), bank.hops > lookahead else { return nil }
        let noise = bank.noise(around: channel.band, ago: lookahead)
        guard noise > 0, channel.amplitude > 0 else { return nil }
        return 20 * log10(Double(channel.amplitude / noise))
    }

    /// One station's sending. Stations calling on the same tone are still a few hertz apart,
    /// and each holds its pitch to within a hertz.
    private struct Voice: Sendable {
        let id: Int
        var pitch: Double
        /// Likely error of `pitch`.
        var error: Double
        /// How much the pitch varies from one group of marks to the next.
        var wander = 0.0
        var marks = 0
        /// How long its dahs are, in hops, once some were heard clearly.
        var dah: Double?
        /// The length of the last dahs on this pitch, if they were not like its own.
        var strangeDah: Double?
        /// How many groups of marks came since the last pause long enough for somebody else to take over.
        var groups = 0
        var timing: MorseTiming
        var finished = ""
        var lastHeard: Int

        var tentative: String { timing.tentativeText }
        var text: String { finished + tentative }

        /// Where in `finished` a pause came after which somebody else may have been sending.
        var pauses: [Int] = []
        private var pausesSeen = 0
        /// Where in `finished` it stopped sending for `overPause`.
        private(set) var overs: [Int] = []

        /// Call when it has been silent that long.
        mutating func endOver() {
            guard timing.tentativeText.isEmpty, !finished.isEmpty, overs.last != finished.count else { return }
            overs.append(finished.count)
        }

        mutating func finish(_ new: String) {
            finished += new
            guard timing.pauses != pausesSeen else { return }
            pausesSeen = timing.pauses
            pauses.append(finished.count)
        }

        /// How long the dahs among these marks are, if there are two or more that agree. A fade cuts some short.
        func dah(in runs: [Int]) -> Double? {
            guard let unit = timing.unit else { return nil }
            // Somebody new may send at half the speed.
            guard let longest = runs.max().map(Double.init), longest > 1.8 * unit, longest < 7 * unit else { return nil }
            let dahs = runs.map(Double.init).filter { $0 > 0.6 * longest }.sorted()
            // These may be the dits of somebody slow.
            if longest < 2.3 * unit, dahs.count == runs.count { return nil }
            guard dahs.count >= 2, dahs.last! - dahs.first! <= max(1, 0.06 * dahs.last!) else { return nil }
            return dahs.reduce(0, +) / Double(dahs.count)
        }

        /// How somebody's marks compare with its own.
        enum Match { case same, unsure, other }

        /// Two people in contact are often within a hertz or two. Then the lengths of their dahs help: a keyer makes
        /// them all alike, and hardly any two are set to the same speed.
        func match(pitch: Double, error: Double, scatter: Double, marks: Int, dah: Double?) -> Match {
            guard marks >= 3, error < 0.5, scatter < 0.8, self.marks >= 10, wander < 0.7 else { return .same }
            let distance = abs(pitch - self.pitch)
            // Of one station, 99 groups in 100 were within 1.1 Hz of each other.
            if distance > 1.8 { return .other }
            guard scatter < 0.4, error < 0.4 else { return .same } // Weak: some of its dahs may be cut short.
            guard let dah, let own = self.dah, abs(log(dah / own)) > 0.1, Keying(timing.habits) != .hand else { return .same }
            return distance > 0.7 ? .other : .unsure
        }

        /// A few marks on a steady pitch, which is more than noise makes.
        var isKeying: Bool { error < 1.5 && wander < 4 && marks >= 3 }

        /// Noise has no steady pitch, and reads mostly as E, T and I.
        var isWorthShowing: Bool {
            let characters = text.filter { !$0.isWhitespace && !$0.isLowercase && !"*(?)".contains($0) }
            if error < 1, wander < 1.5, marks >= 5, characters.count >= 2 { return true }
            // Even a lone "K" counts if its pitch is steady enough.
            if error < 0.6, wander < 0.8, marks >= 3, characters.contains(where: { !"ETI".contains($0) }) { return true }
            // Somebody weak or fading, whose words are all doubtful, still sends a lot on one tone.
            if error < 1.5, wander < 4, text.filter({ $0.isLetter && !"etiETI".contains($0) }).count >= 6 { return true }
            return error < 1.5 && wander < 4 && characters.count >= 4 && characters.filter { !"ETI".contains($0) }.count >= 2
        }
    }

    /// One tone of the bank being listened to, and the stations heard there.
    private struct Channel: Sendable {
        let id: Int
        var band: Int
        var threshold = KeyingThreshold()
        var lastHeard: Int
        /// The most its level has varied lately: how strong it is when sending.
        var strength: Float = 0
        /// Its level with the key down, around the hop being judged.
        var amplitude: Float = 0
        /// The same, but remembered for several seconds after it stopped sending.
        var loudness: Float = 0
        var voices: [Voice] = []
        /// The station sending now, or the last to do so.
        var current: Int?

        var isMark = false
        /// When the key was last clearly down, whoever it was.
        var lastMark = 0
        /// Hops since the key last went down or up.
        var run = 0
        /// Hops since the last pause, held back until it is clear who is sending.
        var held = 0
        var isHolding = false
        var pitches: [(frequency: Double, error: Double)] = []
        var heldMarks = 0
        var heldMarkHops = 0
        /// The silence before them, in hops.
        var heldAfter = 0
        /// How long each of them was.
        var heldRuns: [Int] = []
    }

    private var bank: ToneBank
    /// The same before it heard anything.
    private let silentBank: ToneBank
    private let lookahead: Int
    private let maxStations: Int
    private var channels: [Channel] = []
    private var nextID = 1
    /// Callsigns likely to be sent, above all the user's own.
    /// Callsigns that any station sent, as far as they were read with confidence.
    private var overheardCalls: Set<String> = [] {
        didSet {
            guard overheardCalls != oldValue else { return }
            for channel in channels.indices {
                for voice in channels[channel].voices.indices { channels[channel].voices[voice].timing.overheardCalls = overheardCalls }
            }
        }
    }
    public var expectedCalls: Set<String> = [] {
        didSet {
            guard expectedCalls != oldValue else { return }
            for channel in channels.indices {
                for voice in channels[channel].voices.indices { channels[channel].voices[voice].timing.expectedCalls = expectedCalls }
            }
        }
    }

    /// Closest spacing at which two stations can be told apart, in tones of the bank: 75 Hz.
    private static let separation = 3
    /// A pause after which somebody else may be sending: 0.25 s, in hops.
    private let longPause: Int
    /// Key-down time that tells who is sending: 0.24 s, in hops.
    private let enough: Int
    /// How much of the noise is left after averaging over 1, 2, 3... hops.
    private let noiseLeft: [Float]
    private static let longestAverage = 12
    /// Seconds of silence that end an over.
    private static let overPause = 5.0
    /// Seconds after which a silent station is forgotten. Whoever comes back on its tone later is somebody new, so this
    /// must outlast what the other has to say in a chat. Everybody must sign within ten minutes. But with many stations about, the old ones must make room.
    private static let longMemory = 600.0, shortMemory = 90.0
    private static let fewStations = 4

    public init(sampleRate: Double, pitch: Double, searchWidth: Double = 250, maxStations: Int = 8) {
        bank = ToneBank(sampleRate: sampleRate, pitch: pitch, searchWidth: searchWidth, tapered: true)
        silentBank = bank
        lookahead = Int(0.75 / bank.hopSeconds)
        longPause = Int(0.25 / bank.hopSeconds)
        enough = Int(0.24 / bank.hopSeconds)
        self.maxStations = maxStations
        let taper = (0..<8).map { 0.5 - 0.5 * cos(2 * Double.pi * (Double($0) + 0.5) / 8) }
        noiseLeft = (1...Self.longestAverage).map { length in
            var response = [Double](repeating: 0, count: 8 + length - 1)
            for (index, weight) in taper.enumerated() {
                for offset in 0..<length { response[index + offset] += weight / Double(length) }
            }
            func power(_ values: [Double]) -> Double { values.reduce(0) { $0 + $1 * $1 } }
            return Float((power(response) / power(taper)).squareRoot())
        }
    }

    public mutating func process(_ samples: [Float]) {
        bank.append(samples)
        while bank.advance(smoothing: 8) {
            guard bank.hops > bank.history / 2 else { continue }
            if bank.hops % 10 == 0 { updateChannels() }
            for index in channels.indices { step(index, ago: lookahead) }
        }
    }

    /// Ends every station's current passage, for example because reception was interrupted.
    public mutating func pause() {
        for index in channels.indices {
            if channels[index].isHolding { assign(index, ago: lookahead) }
            for voice in channels[index].voices.indices {
                channels[index].voices[voice].finish(channels[index].voices[voice].timing.finish())
            }
        }
    }

    /// Forgets everybody, because the radio was tuned elsewhere. Whoever is heard next is somebody else, even if
    /// the tone is the same.
    mutating func forgetStations() {
        pause()
        channels = []
        bank = silentBank // Else it would find them again in the last few seconds.
    }

    private mutating func step(_ index: Int, ago: Int) {
        let band = channels[index].band
        let level = bank.level(band, ago: ago)
        // A much stronger station spills into its neighbours while its key is down.
        let masked = channels.contains { bank.level($0.band, ago: ago) > 4 * level }
        let wasMark = channels[index].isMark
        let down = !masked && channels[index].threshold.isDown(level, whileMark: wasMark)

        if down != wasMark {
            let run = channels[index].run
            if down, !channels[index].isHolding, run >= longPause || channels[index].current == nil {
                channels[index].isHolding = true
                channels[index].heldAfter = run
            }
            if !down, channels[index].isHolding {
                channels[index].heldMarks += 1
                channels[index].heldMarkHops += run
                channels[index].heldRuns.append(run)
                if let pitch = bank.pitch(band, ago: ago + 1, length: run) { channels[index].pitches.append(pitch) }
            }
            channels[index].isMark = down
            channels[index].run = 0
        }
        channels[index].run += 1
        if down, level > 0.25 * channels[index].loudness { channels[index].lastMark = bank.hops - ago + lookahead } // Else it may be noise.

        guard channels[index].isHolding else { return advance(index, ago: ago) }
        channels[index].held += 1
        let isClear = channels[index].heldMarks >= 3 && channels[index].heldMarkHops >= enough
        if !down, isClear || channels[index].run >= longPause || channels[index].held > lookahead * 2 {
            assign(index, ago: ago)
        }
    }

    /// - Parameter isNoise: nobody was sending, whatever the evidence says.
    private mutating func advance(_ index: Int, ago: Int, isNoise: Bool = false) {
        for voice in channels[index].voices.indices {
            var evidence: Float = -1
            if !isNoise, channels[index].voices[voice].id == channels[index].current {
                evidence = self.evidence(channels[index], channels[index].voices[voice], ago: ago)
                if channels[index].isMark { channels[index].voices[voice].lastHeard = bank.hops }
            }
            let new = channels[index].voices[voice].timing.advance(evidence: evidence)
            if !new.isEmpty {
                channels[index].voices[voice].finish(new)
                let id = channels[index].voices[voice].id
                // An answer usually starts with the callsign of whoever just called.
                for call in channels[index].voices[voice].timing.sureCalls.subtracting(overheardCalls) {
                    for other in channels.indices {
                        for caller in channels[other].voices.indices where channels[other].voices[caller].id != id
                            && Double(bank.hops - channels[other].voices[caller].lastHeard) * bank.hopSeconds < 20 {
                            if let better = Self.corrected(channels[other].voices[caller].finished, to: call) {
                                channels[other].voices[caller].finished = better
                            }
                        }
                    }
                }
                overheardCalls.formUnion(channels[index].voices[voice].timing.sureCalls)
            }
        }
    }

    /// How much more likely it is that a station's key was down than up, as a log ratio per hop.
    private func evidence(_ channel: Channel, _ voice: Voice, ago: Int) -> Float {
        // Average over most of a dit: any longer blurs the keying, any shorter lets in more noise.
        let length = min(Self.longestAverage, max(1, Int((0.6 * (voice.timing.unit ?? 8) - 4).rounded())))
        let level = bank.level(channel.band, pitch: voice.pitch, length: length, ago: ago)
        // A much stronger station spills into its neighbours while its key is down.
        let raw = bank.level(channel.band, ago: ago)
        let isMasked = channels.contains { bank.level($0.band, ago: ago) > 4 * raw }

        let noise = max(bank.noise(around: channel.band, ago: ago) * noiseLeft[length - 1], 1e-7)
        // Follow fading closely, but in a pause remember how strong the signal was.
        let reach = 80 // A third of a second.
        var near = (0...reach / 2).map { bank.level(channel.band, ago: min(max(0, ago - reach + 4 * $0), min(bank.hops, bank.history) - 1)) }
        near.sort()
        let local = near[near.count * 85 / 100]
        let strongest = max(local, 0.5 * channel.amplitude, 4 * noise)
        let spread = max(noise, 0.06 * strongest) // Keying is never perfectly crisp.
        func ratio(_ strength: Float) -> Float {
            let x = level * strength / (spread * spread)
            let bessel = x > 3 ? x - 0.5 * log(2 * .pi * x) : x * x / 4 - x * x * x * x / 64
            return bessel - strength * strength / (2 * spread * spread)
        }
        // Signals fade within a word, even within a letter. What is much weaker than the marks around
        // it but still well clear of the noise is a faded mark, not silence. The edges of a strong mark
        // are weak too, but close to its full strength.
        let width = 4 + length / 2
        let oldest = min(bank.hops, bank.history) - 1
        let peak = (max(0, ago - width)...max(0, min(ago + width, oldest)))
            .reduce(Float(0)) { max($0, bank.level(channel.band, ago: $1)) }
        var best = ratio(strongest)
        if peak < strongest, peak > 4 * noise {
            best = max(best, ratio(peak) - 2 * log2(strongest / peak))
        }
        // Neighbouring hops share most of their audio, so each counts for only part.
        return min(isMasked ? -0.3 : 2, max(-2, best / Float(length + 4)))
    }

    /// Decides from its pitch who sent the keying held back, and passes it on.
    private mutating func assign(_ index: Int, ago: Int) {
        let pitches = channels[index].pitches, marks = channels[index].heldMarks
        let held = channels[index].held
        channels[index].pitches = []
        channels[index].heldMarks = 0
        let runs = channels[index].heldRuns
        channels[index].heldMarkHops = 0
        channels[index].heldRuns = []
        channels[index].held = 0
        channels[index].isHolding = false
        func skip(pitch: Double? = nil, error: Double = 0) {
            // An unclear pitch does not mean that nobody was sending. If somebody just was, it is probably
            // them, fading; reading whole words copes with a little noise better than with a hole.
            if let voice = channels[index].voices.first(where: { $0.id == channels[index].current }),
               Double(bank.hops - voice.lastHeard) * bank.hopSeconds < 3,
               pitch.map({ abs($0 - voice.pitch) < max(8, 3 * error) }) ?? true {
                for back in stride(from: ago + held - 1, through: ago, by: -1) { advance(index, ago: back) }
                // Only keying that is surely theirs shows that they are still there.
                if let same = channels[index].voices.firstIndex(where: { $0.id == voice.id }) {
                    channels[index].voices[same].lastHeard = voice.lastHeard
                }
                return
            }
            for back in stride(from: ago + held - 1, through: ago, by: -1) { advance(index, ago: back, isNoise: true) }
        }

        if !pitches.isEmpty {
            let weights = pitches.map { 1 / ($0.error * $0.error) }
            let total = weights.reduce(0, +)
            let pitch = zip(pitches, weights).reduce(0) { $0 + $1.0.frequency * $1.1 } / total
            let scatter = (zip(pitches, weights).reduce(0) { $0 + pow($1.0.frequency - pitch, 2) * $1.1 } / total)
                .squareRoot()
            let error = max(0.3, 1 / total.squareRoot(),
                            scatter / Double(pitches.count).squareRoot())
            // A lone blip without a clear pitch is noise.
            if marks < 2, error > 2 { return skip(pitch: pitch, error: error) }
            let voices = channels[index].voices
            /// How far off each is, in pitch and, if several are close, in the length of the dahs.
            func distance(_ number: Int) -> Double {
                let voice = voices[number]
                guard let dah = voice.dah(in: runs), let own = voice.dah else {
                    // Without dahs to go by, a small difference in pitch means nothing. Probably the same one goes on.
                    return abs(voice.pitch - pitch) + (voice.id == channels[index].current ? 0 : 1)
                }
                return hypot(voice.pitch - pitch, min(3, 10 * abs(log(dah / own))))
            }
            let nearest = voices.indices.min { distance($0) < distance($1) }
            // A weak or fading signal's pitch reads less steadily, so allow for how much it has wandered.
            let tolerance = nearest.map {
                max(3, 3 * hypot(hypot(error, voices[$0].error), min(voices[$0].wander, 1.5)))
            } ?? 0
            let dah = nearest.flatMap { voices[$0].dah(in: runs) }
            if let nearest {
                let pause = Double(channels[index].heldAfter) * bank.hopSeconds
                // Longer than between words, also at the speed of these marks.
                let unit = max(voices[nearest].timing.unit ?? 0, Double(runs.max() ?? 0) / 3)
                let isLong = pause > max(0.4, 8.5 * unit * bank.hopSeconds)
                channels[index].voices[nearest].groups = isLong ? 1 : voices[nearest].groups + 1
            }
            var isStranger = false
            if let nearest, abs(voices[nearest].pitch - pitch) < tolerance {
                switch voices[nearest].match(pitch: pitch, error: error, scatter: scatter, marks: marks, dah: dah) {
                case .same: if dah != nil { channels[index].voices[nearest].strangeDah = nil }
                case .other: isStranger = true
                case .unsure:
                    if voices[nearest].strangeDah == nil, channels[index].voices[nearest].groups > 3 {
                        channels[index].voices[nearest].dah = dah // In the middle of an over: the same one, at another speed.
                    } else {
                        // Twice in a row, and alike.
                        isStranger = voices[nearest].strangeDah.map { abs(log(dah! / $0)) < 0.05 } ?? false
                        channels[index].voices[nearest].strangeDah = dah
                    }
                }
                if isStranger { channels[index].voices[nearest].strangeDah = nil }
            }
            if let nearest, !isStranger, abs(voices[nearest].pitch - pitch) < tolerance {
                var voice = channels[index].voices[nearest]
                if let dah, voice.strangeDah == nil { voice.dah = voice.dah.map { $0 + 0.3 * (dah - $0) } ?? dah }
                // Follow slow drift: never trust the past more than a few groups' worth.
                let past = 1 / pow(max(voice.error, 0.3), 2), new = 1 / (error * error)
                let share = new / (past + new)
                voice.wander += share * (max(abs(pitch - voice.pitch), scatter) - voice.wander)
                voice.pitch += share * (pitch - voice.pitch)
                voice.error = max(0.3, 1 / (past + new).squareRoot())
                voice.marks += marks
                channels[index].voices[nearest] = voice
                channels[index].current = voice.id
            } else if voices.isEmpty || isStranger || (marks >= 3 && error < 1.5 && scatter < 3) {
                channels[index].voices.append(Voice(
                    id: nextID, pitch: pitch, error: error, wander: scatter, marks: marks,
                    timing: MorseTiming(hopSeconds: bank.hopSeconds), lastHeard: bank.hops))
                channels[index].voices[channels[index].voices.count - 1].timing.expectedCalls = expectedCalls
                channels[index].voices[channels[index].voices.count - 1].timing.overheardCalls = overheardCalls
                channels[index].current = nextID
                nextID += 1
            } else {
                return skip(pitch: pitch, error: error) // A stray blip at some other pitch: noise.
            }
        } else if marks < 2 {
            return skip() // A click, too short to have a pitch.
        }
        for back in stride(from: ago + held - 1, through: ago, by: -1) { advance(index, ago: back) }
    }

    private mutating func updateChannels() {
        let valid = min(bank.hops, bank.history)
        let around = min(valid, lookahead * 7 / 3)
        let spreads = bank.spreads(over: around), prominences = bank.prominences()
        let peaks = bank.frequencies.indices.map { bank.sorted($0, valid)[valid * 95 / 100] }.sorted()
        // Several stations can fill most of the passband, so take the noise from the quieter tones.
        let noise = peaks[peaks.count * 3 / 10]

        for index in channels.indices {
            let band = channels[index].band
            // Follow slight drift, but not into a neighbour.
            let near = [band - 1, band + 1].filter { other in
                spreads.indices.contains(other) && !channels.contains {
                    $0.id != channels[index].id && abs($0.band - other) < Self.separation
                }
            }
            // Spill from a stronger station must not drag it along either.
            if channels[index].threshold.hasSignal,
               let better = near.max(by: { spreads[$0] < spreads[$1] }), spreads[better] > 1.2 * spreads[band],
               spreads[better] > 0.7 * channels[index].strength, // Not while it is silent.
               !isSpill(better, over: around, except: channels[index].id) {
                channels[index].band = better
            }
            channels[index].strength = max(0.998 * channels[index].strength, spreads[channels[index].band])
            channels[index].threshold.update(bank, band: channels[index].band, noise: noise, peaks: peaks,
                                            prominence: prominences[channels[index].band], lookahead: lookahead)
            if channels[index].threshold.hasSignal { channels[index].lastHeard = bank.hops }
            channels[index].amplitude = amplitude(channels[index].band)
            channels[index].loudness = max(0.994 * channels[index].loudness, channels[index].amplitude)
        }
        let isCrowded = channels.reduce(0) { $0 + $1.voices.count(where: \.isWorthShowing) } > Self.fewStations
        let memory = isCrowded ? Self.shortMemory : Self.longMemory
        for index in channels.indices {
            for voice in channels[index].voices.indices
            where Double(bank.hops - channels[index].voices[voice].lastHeard) * bank.hopSeconds >= Self.overPause {
                channels[index].voices[voice].endOver()
            }
            channels[index].voices.removeAll { voice in
                let silence = Double(bank.hops - voice.lastHeard) * bank.hopSeconds
                return silence > (voice.isWorthShowing ? memory : 10)
            }
        }
        // While the radio is being tuned, a signal between two tones may be taken for two stations. But two that
        // are really there never have the same pitch, or they would share one tone of the bank.
        let pitches = channels.map { channel in channel.voices.first { $0.id == channel.current }?.pitch }
        let echoes = channels.indices.filter { index in
            guard let pitch = pitches[index] else { return false }
            func distance(_ index: Int) -> Double { abs(bank.frequencies[channels[index].band] - pitch) }
            return channels.indices.contains { other in
                guard other != index, let same = pitches[other], abs(same - pitch) < 5 else { return false }
                return (distance(other), channels[other].id) < (distance(index), channels[index].id)
            }
        }.map { channels[$0].id }
        channels.removeAll { echoes.contains($0.id) }
        channels.removeAll { channel in
            let silence = Double(bank.hops - channel.lastHeard) * bank.hopSeconds
            return silence > 4 && channel.voices.isEmpty
        }

        // Look for new stations, strongest first.
        for band in spreads.indices.sorted(by: { spreads[$0] > spreads[$1] }) {
            let isPeak = [band - 1, band + 1].allSatisfy { !spreads.indices.contains($0) || spreads[$0] <= spreads[band] }
            guard isPeak, !channels.contains(where: { abs($0.band - band) < Self.separation }),
                  !isSpill(band, over: around) else { continue }
            var threshold = KeyingThreshold()
            threshold.update(bank, band: band, noise: noise, peaks: peaks, prominence: prominences[band], lookahead: lookahead)
            guard threshold.hasSignal else { continue }

            channels.append(Channel(id: nextID, band: band, threshold: threshold, lastHeard: bank.hops))
            nextID += 1
            channels[channels.count - 1].amplitude = amplitude(band)
            // Go back over the start of its call, which came before it was noticed.
            for ago in stride(from: around - 1, to: lookahead, by: -1) { step(channels.count - 1, ago: ago) }
        }
    }

    /// The key-down level of a tone around the hop being judged.
    private func amplitude(_ band: Int) -> Float {
        let nearby = min(bank.hops, 2 * lookahead)
        return bank.sorted(band, nearby)[nearby * 85 / 100]
    }

    /// Whether a tone merely rises and falls with a stronger station's keying.
    private func isSpill(_ band: Int, over count: Int, except id: Int? = nil) -> Bool {
        let own = bank.recent(band, count)
        return channels.contains { channel in
            guard channel.id != id else { return false }
            let other = bank.recent(channel.band, count)
            let ownMean = own.reduce(0, +) / Float(count), otherMean = other.reduce(0, +) / Float(count)
            guard otherMean > ownMean else { return false }
            var both: Float = 0, ownSquare: Float = 1e-12, otherSquare: Float = 1e-12
            for index in 0..<count {
                let a = own[index] - ownMean, b = other[index] - otherMean
                both += a * b
                ownSquare += a * a
                otherSquare += b * b
            }
            return both > 0.5 * (ownSquare * otherSquare).squareRoot()
        }
    }
}
