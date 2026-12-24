import Foundation

/// Finds the most likely keying in a stretch of evidence, all at once.
///
/// Evidence is a log likelihood ratio per hop: positive where the key is probably down. Weighing
/// it against the lengths that marks and gaps should have at a given speed means that noise in a
/// gap, or a dropout in a mark, does not by itself break up the keying.
enum KeyingDetector {
    struct Result {
        /// Marks and the gaps after them, in hops. The last gap is the silence so far.
        var elements: [KeyingElement] = []
        /// Where each mark starts in the evidence.
        var starts: [Int] = []
        /// Log likelihood compared with no signal at all.
        var score = 0.0
        /// The key seems to be down at the end of the evidence.
        var endsInMark = false
    }

    private static func density(_ length: Double, _ typical: Double, _ spread: Double) -> Double {
        let z = log(length / typical) / spread
        return exp(-z * z / 2) / (spread * length * 2.5066)
    }

    static func detect(_ evidence: [Float], fist: Fist) -> Result {
        let count = evidence.count
        guard count > 2 else { return Result() }
        let markSpread = max(0.22, fist.markSpread), gapSpread = max(0.3, fist.gapSpread),
            spaceSpread = max(0.3, fist.spaceSpread)
        let longestMark = min(count, Int(2 * fist.dah)), longestGap = min(count, max(3, Int(1.3 * fist.letterGap)))
        let markCosts = (0...longestMark).map { length -> Float in
            guard length > 1 else { return -100 }
            let d = Double(length)
            return Float(log(0.5 * density(d, fist.dit, markSpread) + 0.5 * density(d, fist.dah, markSpread) + 1e-9))
        }
        let gapCosts = (0...longestGap).map { length -> Float in
            guard length > 1 else { return -100 }
            let d = Double(length)
            return Float(log(0.6 * density(d, fist.elementGap, gapSpread) + 0.3 * density(d, fist.letterGap, spaceSpread)
                + 0.1 * density(d, fist.wordGap, spaceSpread) + 1e-9))
        }
        // Anything longer is a word space or a pause, all about equally likely.
        let pauseCost = Float(log(0.1 / fist.wordGap))

        var sums = [Float](repeating: 0, count: count + 1)
        for index in 0..<count { sums[index + 1] = sums[index] + evidence[index] }
        let never = -Float.greatestFiniteMagnitude / 4
        // Best score with a mark, or a gap, ending just before each hop, and where that began.
        var marks = [Float](repeating: never, count: count + 1), gaps = marks
        var markStarts = [Int32](repeating: 0, count: count + 1), gapStarts = markStarts
        gaps[0] = 0
        var paused = never, pausedFrom = 0
        sums.withUnsafeBufferPointer { sums in
            markCosts.withUnsafeBufferPointer { markCosts in
                gapCosts.withUnsafeBufferPointer { gapCosts in
                    for end in 1...count {
                        var best = never, from = 0
                        for length in stride(from: 2, through: min(longestMark, end), by: 1) {
                            let score = gaps[end - length] - sums[end - length] + markCosts[length]
                            if score > best { best = score; from = end - length }
                        }
                        marks[end] = best + sums[end]
                        markStarts[end] = Int32(from)

                        best = 0 // Nothing sent yet.
                        from = 0
                        for length in stride(from: 2, through: min(longestGap, end), by: 1) {
                            let score = marks[end - length] + gapCosts[length]
                            if score > best { best = score; from = end - length }
                        }
                        if end > longestGap, marks[end - longestGap - 1] > paused {
                            paused = marks[end - longestGap - 1]
                            pausedFrom = end - longestGap - 1
                        }
                        if paused + pauseCost > best { best = paused + pauseCost; from = pausedFrom }
                        gaps[end] = best
                        gapStarts[end] = Int32(from)
                    }
                }
            }
        }

        // The last mark or gap is still running, so its length says nothing yet.
        var result = Result()
        var best: Float = 0, position = 0, inMark = false
        for length in 1...count {
            let start = count - length
            if length <= longestMark, gaps[start] + sums[count] - sums[start] - 2 > best {
                best = gaps[start] + sums[count] - sums[start] - 2; position = start; inMark = true
            }
            if marks[start] > best { best = marks[start]; position = start; inMark = false }
        }
        guard best > 0 else { return result }
        result.score = Double(best)
        result.endsInMark = inMark
        var spans: [(start: Int, end: Int)] = []
        if inMark {
            spans.append((position, count))
            position = Int(gapStarts[position])
        }
        while position > 0 {
            let start = Int(markStarts[position])
            spans.append((start, position))
            position = Int(gapStarts[start])
        }
        spans.reverse()
        for (index, span) in spans.enumerated() {
            let next = index + 1 < spans.count ? spans[index + 1].start : count
            // The start and end of a silence tell the most, and it may be long.
            let quiet = min(next, span.end + Int(fist.letterGap))
            result.elements.append(KeyingElement(
                mark: Double(span.end - span.start), gap: Double(next - span.end),
                markSupport: (sums[span.end] - sums[span.start]) / Float(span.end - span.start),
                gapSupport: (sums[span.end] - sums[quiet]) / Float(max(1, quiet - span.end))))
            result.starts.append(span.start)
        }
        return result
    }
}
