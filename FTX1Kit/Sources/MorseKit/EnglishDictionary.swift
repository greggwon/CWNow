import Foundation

/// The English dictionary that comes with macOS, with plurals and verb endings added.
/// Empty if it is missing.
struct EnglishDictionary: Sendable {
    /// Every word in capitals, in order, each followed by a zero.
    private var letters: [UInt8] = []
    private var starts: [Int32] = []
    /// The dictionary has many short words that nobody uses, and noise is full of them.
    static let shortest = 5
    private static let longest = 13

    init(path: String = "/usr/share/dict/web2") {
        let data = FileManager.default.contents(atPath: path) ?? Data()
        self.init(words: data.split(separator: UInt8(ascii: "\n")))
    }

    /// - Parameter words: in small letters. Any with other characters, such as names, are left out.
    init(words: [Data]) {
        var forms: [[UInt8]] = []
        forms.reserveCapacity(words.count * 4)
        for word in words where (Self.shortest...Self.longest).contains(word.count) {
            guard word.allSatisfy({ (97...122).contains($0) }) else { continue }
            let base = word.map { $0 - 32 }
            forms.append(base)
            forms += Self.inflections(of: base)
        }
        forms.sort { $0.lexicographicallyPrecedes($1) }
        starts.reserveCapacity(forms.count)
        var previous: [UInt8] = []
        for form in forms where form != previous {
            starts.append(Int32(letters.count))
            letters += form
            letters.append(0)
            previous = form
        }
    }

    private static func inflections(of base: [UInt8]) -> [[UInt8]] {
        func with(_ ending: String, dropping count: Int = 0) -> [UInt8] { base.dropLast(count) + ending.utf8 }
        let last = base[base.count - 1], before = base[base.count - 2]
        switch last {
        case UInt8(ascii: "Y") where !"AEIOU".utf8.contains(before):
            return [with("IES", dropping: 1), with("IED", dropping: 1), with("ING")]
        case UInt8(ascii: "E"):
            return [with("S"), with("D"), with("ING", dropping: 1)]
        default:
            let hisses = "SXZ".utf8.contains(last) || last == UInt8(ascii: "H") && "CS".utf8.contains(before)
            return [with(hisses ? "ES" : "S"), with("ED"), with("ING")]
        }
    }

    func contains(_ word: String) -> Bool {
        let word = Array(word.utf8)
        guard word.count >= Self.shortest, let start = firstStart(with: word) else { return false }
        return letters[start + word.count] == 0
    }

    func hasWord(startingWith start: String) -> Bool { firstStart(with: Array(start.utf8)) != nil }

    /// Where the first word with these letters at its start is.
    private func firstStart(with prefix: [UInt8]) -> Int? {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if isBefore(Int(starts[middle]), prefix) { low = middle + 1 } else { high = middle }
        }
        guard low < starts.count else { return nil }
        let start = Int(starts[low])
        for (offset, letter) in prefix.enumerated() where letters[start + offset] != letter { return nil }
        return start
    }

    private func isBefore(_ start: Int, _ prefix: [UInt8]) -> Bool {
        for (offset, letter) in prefix.enumerated() {
            let own = letters[start + offset]
            // A word that ends here is before; its zero is less than any letter.
            if own != letter { return own < letter }
        }
        return false
    }
}
