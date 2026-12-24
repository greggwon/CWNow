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
        /// Everything it has sent, with a line break after each over. The newest few words may still be corrected.
        public var text: String
        public var isHeard: Bool
        /// Who signed this text with DE.
        public var sender: String?

        /// How much of the text the user has cleared. Callsigns in it no longer count.
        var cleared = 0

        /// The station's own callsign: the one it signed with, or else the one it gave most often after DE, CQ or POTA,
        /// or with nothing else, as in answer to a CQ. Any other callsign it sent is somebody else's.
        public var callsign: String? {
            if let sender, cleared == 0 { return sender }
            var votes: [String: Int] = [:]
            for line in StationBoard.rest(of: text, after: cleared).split(whereSeparator: \.isNewline) {
                let over = line.split(whereSeparator: \.isWhitespace).map(String.init)
                let calls = over.map(CWLanguage.withoutDoubt), areCalls = calls.map(CWLanguage.looksLikeCallsign)
                let isOnlyCalls = areCalls.allSatisfy { $0 }
                var isOwn = false
                for (index, call) in calls.enumerated() {
                    if areCalls[index] {
                        if isOwn || isOnlyCalls { votes[call, default: 0] += (isOwn ? 3 : 1) * (call == over[index] ? 2 : 1) }
                    } else {
                        isOwn = ["DE", "CQ", "POTA", "SOTA"].contains(call) || isOwn && ["TEST", "DX"].contains(call)
                    }
                }
            }
            // The whole call, if it signed only part of it here.
            if let sender, votes.keys.contains(where: { sender.hasPrefix($0) }) { return sender }
            return votes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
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
        return all.sorted { $0.0.lastHeard > $1.0.lastHeard }.prefix(maxStations)
            .flatMap { voice, isHeard in
                // Several people may take turns on this tone. Each who signs gets a place of their own,
                // and what nobody signed keeps the first.
                var signers = 0
                return Turns.split(voice.text, pauses: voice.pauses, overs: voice.overs).map { part in
                    if part.sender != nil { signers += 1 }
                    return Station(id: part.sender == nil ? voice.id : voice.id + signers * Station.signerStep, toneFrequency: voice.pitch,
                                   wordsPerMinute: voice.timing.unit.map { 1.2 / ($0 * bank.hopSeconds) },
                                   text: part.text, isHeard: isHeard && part.isLatest, sender: part.sender)
                }
            }
            .sorted { ($0.toneFrequency, $0.id) < ($1.toneFrequency, $1.id) }
    }

    /// The station most worth following: the strongest sending now, but whoever is being
    /// followed keeps the floor until a second after falling silent.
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
            }
            if !down, channels[index].isHolding {
                channels[index].heldMarks += 1
                channels[index].heldMarkHops += run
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
        channels[index].heldMarkHops = 0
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
            let nearest = voices.indices.min { abs(voices[$0].pitch - pitch) < abs(voices[$1].pitch - pitch) }
            // A weak or fading signal's pitch reads less steadily, so allow for how much it has wandered.
            let tolerance = nearest.map {
                max(3, 3 * hypot(hypot(error, voices[$0].error), min(voices[$0].wander, 1.5)))
            } ?? 0
            if let nearest, abs(voices[nearest].pitch - pitch) < tolerance {
                var voice = voices[nearest]
                // Follow slow drift: never trust the past more than a few groups' worth.
                let past = 1 / pow(max(voice.error, 0.3), 2), new = 1 / (error * error)
                let share = new / (past + new)
                voice.wander += share * (max(abs(pitch - voice.pitch), scatter) - voice.wander)
                voice.pitch += share * (pitch - voice.pitch)
                voice.error = max(0.3, 1 / (past + new).squareRoot())
                voice.marks += marks
                channels[index].voices[nearest] = voice
                channels[index].current = voice.id
            } else if voices.isEmpty || (marks >= 3 && error < 1.5 && scatter < 3) {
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
        for index in channels.indices {
            for voice in channels[index].voices.indices
            where Double(bank.hops - channels[index].voices[voice].lastHeard) * bank.hopSeconds >= Self.overPause {
                channels[index].voices[voice].endOver()
            }
            channels[index].voices.removeAll { voice in
                let silence = Double(bank.hops - voice.lastHeard) * bank.hopSeconds
                return silence > (voice.isWorthShowing ? 90 : 10)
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
