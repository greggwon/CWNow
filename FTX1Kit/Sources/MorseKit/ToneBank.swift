import Accelerate
import Foundation

/// Measures how strong each of a row of tones is, every 4 ms or so (one "hop").
struct ToneBank: Sendable {
    let hopSeconds: Double
    /// Hops of level history kept: 3 seconds.
    let history: Int
    let frequencies: [Double]
    /// Hops measured so far.
    private(set) var hops = 0

    static let spacing = 25.0
    private static let longest = 8

    private let hop: Int
    private let tapered: Bool
    private let cosines: [[Float]]
    private let sines: [[Float]]
    private var phases: [Double]
    private let phaseSteps: [Double]
    private var iRecent: [[Float]]
    private var qRecent: [[Float]]
    private var levels: [[Float]]
    private var iHistory: [[Float]]
    private var qHistory: [[Float]]
    private var pending: [Float] = []
    private var start = 0

    /// - Parameter tapered: trades some sharpness for much less spill from strong tones into others.
    init(sampleRate: Double, pitch: Double, searchWidth: Double, tapered: Bool) {
        let hop = max(1, Int((sampleRate * 0.004).rounded()))
        self.hop = hop
        self.tapered = tapered
        hopSeconds = Double(hop) / sampleRate
        let history = Int(3 / hopSeconds)
        self.history = history
        let steps = Int(searchWidth / Self.spacing)
        let frequencies = (-steps...steps).map { pitch + Double($0) * Self.spacing }.filter { $0 >= 150 }
        self.frequencies = frequencies
        func waves(_ function: (Double) -> Double) -> [[Float]] {
            frequencies.map { f in
                (0..<hop).map { Float(function(2 * .pi * f * Double($0) / sampleRate)) }
            }
        }
        cosines = waves(cos)
        sines = waves(sin)
        phases = frequencies.map { _ in 0 }
        phaseSteps = frequencies.map { 2 * .pi * $0 * Double(hop) / sampleRate }
        iRecent = frequencies.map { _ in [Float](repeating: 0, count: Self.longest) }
        qRecent = iRecent
        levels = frequencies.map { _ in [Float](repeating: 0, count: history) }
        iHistory = levels
        qHistory = levels
    }

    mutating func append(_ samples: [Float]) {
        pending.removeFirst(start)
        start = 0
        pending += samples
    }

    /// Measures the next hop, averaging over the last `smoothing` hops. False if out of audio.
    mutating func advance(smoothing: Int) -> Bool {
        guard pending.count - start >= hop else { return false }
        let smoothing = min(Self.longest, max(3, smoothing))
        var weights = (0..<smoothing).map { back in
            tapered ? Float(0.5 - 0.5 * cos(2 * .pi * (Double(back) + 0.5) / Double(smoothing))) : 1
        }
        let scale = 2 / (weights.reduce(0, +) * Float(hop))
        for index in weights.indices { weights[index] *= scale }

        let slot = hops % Self.longest
        pending.withUnsafeBufferPointer { samples in
            let block = samples.baseAddress! + start
            for band in frequencies.indices {
                var c: Float = 0, s: Float = 0
                vDSP_dotpr(block, 1, cosines[band], 1, &c, vDSP_Length(hop))
                vDSP_dotpr(block, 1, sines[band], 1, &s, vDSP_Length(hop))
                // Rotate by the phase at the block's start, so blocks add coherently.
                let pc = Float(cos(phases[band])), ps = Float(sin(phases[band]))
                phases[band] = (phases[band] + phaseSteps[band]).truncatingRemainder(dividingBy: 2 * .pi)
                iRecent[band][slot] = c * pc - s * ps
                qRecent[band][slot] = c * ps + s * pc
                var i: Float = 0, q: Float = 0
                for back in 0..<smoothing {
                    let index = (slot + Self.longest - back) % Self.longest
                    i += iRecent[band][index] * weights[back]
                    q += qRecent[band][index] * weights[back]
                }
                iHistory[band][hops % history] = i
                qHistory[band][hops % history] = q
                levels[band][hops % history] = (i * i + q * q).squareRoot()
            }
        }
        start += hop
        hops += 1
        return true
    }

    /// The level of a tone `ago` hops before the newest.
    func level(_ band: Int, ago: Int) -> Float { levels[band][(hops - 1 - ago) % history] }

    /// The level at an exact pitch near a tone, averaged over `length` hops around `ago`.
    /// The longer the average, the less noise gets through.
    func level(_ band: Int, pitch: Double, length: Int, ago: Int) -> Float {
        let turn = 2 * Double.pi * (pitch - frequencies[band]) * hopSeconds
        let stepC = Float(cos(turn)), stepS = Float(sin(turn))
        var c: Float = 1, s: Float = 0, i: Float = 0, q: Float = 0
        let newest = max(0, ago - length / 2)
        for back in newest..<min(newest + length, min(hops, history)) {
            let index = (hops - 1 - back) % history
            // The stored phase turns backwards, so going back in time turns it forwards.
            let a = iHistory[band][index], b = qHistory[band][index]
            i += a * c + b * s
            q += b * c - a * s
            (c, s) = (c * stepC - s * stepS, c * stepS + s * stepC)
        }
        return (i * i + q * q).squareRoot() / Float(length)
    }

    /// Spread of the noise near a tone, `ago` hops back, judged from the tones on either side.
    func noise(around band: Int, ago: Int) -> Float {
        var means: [Float] = []
        for distance in 3...6 {
            for other in [band - distance, band + distance] where frequencies.indices.contains(other) {
                var total: Float = 0, count: Float = 0
                for back in stride(from: max(0, ago - 24), through: min(ago + 24, min(hops, history) - 1), by: 6) {
                    total += level(other, ago: back)
                    count += 1
                }
                means.append(total / max(1, count))
            }
        }
        means.sort()
        return means[means.count / 2] / 1.253
    }

    /// The exact pitch of a mark near a tone, from how steadily its phase turns, and the likely
    /// error of that. Nil if the mark is too short to tell.
    /// - Parameter ago: how long ago the mark ended, in hops.
    func pitch(_ band: Int, ago: Int, length: Int) -> (frequency: Double, error: Double)? {
        guard length >= 6, ago + length < min(hops, history) else { return nil }
        // Leave out the edges, where the tone is still rising or falling.
        let points = (ago + 1..<ago + length - 1).map { back -> (i: Double, q: Double) in
            let index = (hops - 1 - back) % history
            return (Double(iHistory[band][index]), Double(qHistory[band][index]))
        }
        func turn(_ lag: Int) -> (angle: Double, steadiness: Double) {
            var real = 0.0, imaginary = 0.0, before = 1e-20, after = 1e-20
            for index in 0..<points.count - lag {
                let new = points[index], old = points[index + lag]
                real += new.i * old.i + new.q * old.q
                imaginary += new.q * old.i - new.i * old.q
                before += old.i * old.i + old.q * old.q
                after += new.i * new.i + new.q * new.q
            }
            return (atan2(imaginary, real), hypot(real, imaginary) / (before * after).squareRoot())
        }
        // A long lag is precise but ambiguous; a short one says which turn it is.
        let lag = min(6, points.count / 2)
        let coarse = turn(1).angle * Double(lag), fine = turn(lag)
        let angle = fine.angle + 2 * .pi * ((coarse - fine.angle) / (2 * .pi)).rounded()
        let steadiness = max(fine.steadiness, 0.05)
        let independent = max(1, Double(points.count - lag) / 5)
        let error = ((1 / (steadiness * steadiness) - 1) / independent).squareRoot()
        let perHertz = 2 * .pi * Double(lag) * hopSeconds
        return (frequencies[band] - angle / perHertz, max(0.3, error / perHertz))
    }

    /// How far the power of each tone over the whole history stands above that of the tones around it,
    /// listening through a filter about as narrow as slow keying allows. Shows signals too weak
    /// to stand out from one moment to the next. 1 for noise alone.
    func prominences() -> [Float] {
        let length = 12, blocks = min(hops, history) / length
        guard blocks > 20 else { return frequencies.map { _ in 1 } }
        let powers = frequencies.indices.map { band -> Float in
            var total: Float = 0
            for block in 0..<blocks {
                var i: Float = 0, q: Float = 0
                for back in block * length..<(block + 1) * length {
                    let index = (hops - 1 - back) % history
                    i += iHistory[band][index]
                    q += qHistory[band][index]
                }
                total += i * i + q * q
            }
            return total
        }
        return powers.indices.map { band in
            // The noise is not the same everywhere: a receiver's filter has slopes.
            let around = (3...6).flatMap { [band - $0, band + $0] }.filter(powers.indices.contains).map { powers[$0] }.sorted()
            return powers[band] / max(around[around.count / 2], 1e-14)
        }
    }

    /// The newest `count` levels of a tone, newest first.
    func recent(_ band: Int, _ count: Int) -> [Float] { (0..<count).map { level(band, ago: $0) } }

    func sorted(_ band: Int, _ count: Int) -> [Float] {
        var values = count >= history ? levels[band] : recent(band, count)
        vDSP.sort(&values, sortOrder: .ascending)
        return values
    }

    /// How much each tone's level varies. Keyed tones vary far more than noise or a steady carrier.
    func spreads(over count: Int) -> [Float] {
        frequencies.indices.map { band in
            var mean: Float = 0, deviation: Float = 0
            vDSP_normalize(recent(band, count), 1, nil, 1, &mean, &deviation, vDSP_Length(count))
            return deviation
        }
    }
}

/// Levels that separate key-down from key-up for one tone.
struct KeyingThreshold: Sendable {
    private(set) var hasSignal = false
    private var on = Float.infinity
    private var off = Float.infinity

    func isDown(_ level: Float, whileMark: Bool) -> Bool { hasSignal && level > (whileMark ? off : on) }

    /// - Parameters:
    ///   - noise: the peak level at tones without a signal.
    ///   - peaks: the peak level of every tone, in ascending order.
    ///   - prominence: see `ToneBank.prominences()`. Shows weak signals that the rest misses.
    mutating func update(_ bank: ToneBank, band: Int, noise: Float, peaks: [Float], prominence: Float = 1, lookahead: Int) {
        let valid = min(bank.hops, bank.history)
        let sorted = bank.sorted(band, valid)
        let low = max(sorted[valid / 5], 1e-7)
        let high = sorted[valid * 95 / 100]
        // Filtered noise alone gives a ratio of high to low near 3.7.
        // Steady sending near the noise leaves little quiet of its own to compare with, but then it
        // stands out from the other tones. That only means something if noise reaches most of them:
        // in a narrow filter, plain noise stands out from the empty tones too.
        let typical = peaks[peaks.count * 6 / 10]
        let isNoiseWide = peaks[peaks.count * 35 / 100] > 0.25 * high
        hasSignal = (high > (hasSignal ? 4.7 : 5.5) * low && high > (hasSignal ? 1.4 : 1.6) * noise)
            || (high > (hasSignal ? 1.6 : 1.9) * typical && high > 3 * low && isNoiseWide)
            || (prominence > (hasSignal ? 1.5 : 2.2) && high > 2.6 * low)

        // Follow fading using the audio on either side of the hop being judged, but stay
        // clear of the noise when that stretch is a pause.
        let nearby = min(valid, 2 * lookahead)
        let peak = max(bank.sorted(band, nearby)[nearby * 95 / 100], 0.35 * high, min(high, 3.5 * low))
        // `low` is well under the typical noise level; peaks of plain noise reach about 4 times it.
        let noisePeak = min(max(4 * low, 1.3 * noise), 0.5 * high)
        on = max(low + 0.55 * (peak - low), noisePeak)
        off = max(low + 0.45 * (peak - low), 0.8 * noisePeak)
    }
}
