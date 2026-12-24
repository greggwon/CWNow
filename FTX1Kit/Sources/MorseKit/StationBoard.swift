/// Rows for the stations heard, one for each callsign. What a station sent stays in its row, however long it is
/// silent, until it is cleared. Only if a new station needs a row and all are taken does it get that of one that is gone.
public struct StationBoard: Sendable {
    public struct Slot: Sendable, Identifiable {
        public let num: Int
        public var id: Int { num }
        /// Nil for an empty row.
        public fileprivate(set) var heard: PileupDecoder.Station?
        /// Whether the decoder still follows the station, so that more may come.
        public fileprivate(set) var isFollowed = false
        /// What the same callsign sent earlier: before it was silent for long, or on another tone.
        fileprivate var earlier = ""
        /// How much of the station's text is left out, because it was cleared or is in `earlier`.
        fileprivate var skipped = 0
        fileprivate var lastFollowed = 0

        /// All that the station sent since the row was cleared, with a line break after each over.
        public var text: String { earlier + (heard.map { StationBoard.rest(of: $0.text, after: skipped) } ?? "") }

        /// The same on one line, with ‖ where an over ended.
        public var line: String {
            let overs = text.split(whereSeparator: \.isNewline)
                .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
            return overs.joined(separator: " ‖ ") + (!overs.isEmpty && text.last?.isNewline == true ? " ‖" : "")
        }
    }

    /// The decoder tells people on one tone apart by callsign, and so does this.
    private struct Key: Hashable {
        var tone: Int
        var call: String?
        init(_ station: PileupDecoder.Station) { (tone, call) = (station.toneID, station.sender) }
    }

    /// Text that is not to be shown any more.
    private struct Skip {
        var count: Int
        /// Whether the callsigns in it are to be forgotten too, because the user cleared it.
        var isCleared: Bool
        /// The row it was in.
        var row: Int
    }

    public private(set) var slots: [Slot]
    private var updates = 0
    private var skips: [Key: Skip] = [:]

    public init(count: Int) { slots = (0..<count).map { Slot(num: $0) } }

    /// - Parameter latest: everybody the decoder follows now.
    public mutating func update(_ latest: [PileupDecoder.Station]) {
        updates += 1
        let keys = Set(latest.map(Key.init))
        var shown = Set<Key>()
        for index in slots.indices {
            // Also one that is back after it did not seem worth showing for a while.
            guard let old = slots[index].heard, slots[index].lastFollowed > 0 else { continue }
            let key = Key(old)
            if let station = latest.first(where: { Key($0) == key }) {
                follow(station, in: index)
                shown.insert(key)
            }
        }
        for index in slots.indices where slots[index].isFollowed && slots[index].lastFollowed != updates {
            guard let old = slots[index].heard else { continue }
            let others = latest.filter { $0.toneID == old.toneID }
            if let signed = others.first(where: { !shown.contains(Key($0)) && skips[Key($0)] == nil }) {
                // Somebody signed the text, or the callsign was corrected.
                skips[Key(signed)] = skips.removeValue(forKey: Key(old))
                follow(signed, in: index)
                shown.insert(Key(signed))
            } else if others.isEmpty {
                slots[index].isFollowed = false
                slots[index].heard?.isHeard = false
            } else {
                slots[index] = Slot(num: slots[index].num) // The text turned out to be that of somebody in another row.
            }
        }
        // The same for somebody whose row was cleared.
        for (old, skip) in skips where !keys.contains(old) {
            guard let signed = latest.first(where: { $0.toneID == old.tone && !shown.contains(Key($0)) && skips[Key($0)] == nil }) else { continue }
            skips[Key(signed)] = skip
            skips[old] = nil
        }
        for station in latest where !shown.contains(Key(station)) {
            let skip = skips[Key(station)]
            // Nothing new since it was cleared.
            if let skip, Self.rest(of: station.text, after: skip.count).allSatisfy(\.isWhitespace) { continue }
            // It is heard on another tone now, in the row of that callsign.
            if let skip, !skip.isCleared, !station.isHeard { continue }
            guard let index = place(preferring: skip?.row) else { continue }
            slots[index] = Slot(num: slots[index].num)
            follow(station, in: index)
        }
        joinRows()
        skips = skips.filter { keys.contains($0.key) }
    }

    private mutating func follow(_ station: PileupDecoder.Station, in index: Int) {
        let skip = skips[Key(station)]
        slots[index].heard = station
        slots[index].heard?.cleared = skip?.isCleared == true ? skip!.count : 0
        slots[index].skipped = skip?.count ?? 0
        slots[index].isFollowed = true
        slots[index].lastFollowed = updates
    }

    /// Puts rows that turned out to have the same callsign together, in the higher one.
    private mutating func joinRows() {
        for second in slots.indices.reversed() {
            guard let new = slots[second].heard, let call = new.callsign,
                  let first = slots.indices.first(where: { $0 < second && slots[$0].heard?.callsign == call }),
                  let old = slots[first].heard else { continue }
            // Whoever is heard now goes on; the other's text came before.
            let isNewer = slots[second].isFollowed == slots[first].isFollowed
                ? (new.isHeard ? 1 : 0, new.toneID) > (old.isHeard ? 1 : 0, old.toneID) : slots[second].isFollowed
            let (last, before) = isNewer ? (second, first) : (first, second)
            if slots[before].isFollowed, let heard = slots[before].heard {
                skips[Key(heard)] = Skip(count: heard.text.count, isCleared: false, row: slots[first].num)
            }
            var text = slots[before].text
            if let end = text.last, !end.isNewline { text += "\n" }
            var joined = Slot(num: slots[first].num)
            joined.heard = slots[last].heard
            joined.isFollowed = slots[last].isFollowed
            joined.lastFollowed = slots[last].lastFollowed
            joined.skipped = slots[last].skipped
            joined.earlier = text + slots[last].earlier
            slots[second] = Slot(num: slots[second].num)
            slots[first] = joined
        }
    }

    /// An empty row, or that of somebody gone: first those without a callsign.
    private func place(preferring row: Int?) -> Int? {
        if let same = slots.firstIndex(where: { $0.num == row && $0.heard == nil }) { return same }
        if let empty = slots.firstIndex(where: { $0.heard == nil }) { return empty }
        func rank(_ index: Int) -> (Int, Int) { (slots[index].heard?.callsign == nil ? 0 : 1, slots[index].lastFollowed) }
        return slots.indices.filter { !slots[$0].isFollowed }.min { rank($0) < rank($1) }
    }

    /// Call when the decoder starts afresh. What was heard stays.
    public mutating func stopFollowing() {
        skips = [:]
        for index in slots.indices {
            slots[index].isFollowed = false
            slots[index].lastFollowed = 0
            slots[index].heard?.isHeard = false
        }
    }

    /// Empties a row, callsign and all. If the station goes on sending, that appears in the same row,
    /// without a callsign until it signs again.
    public mutating func clear(_ num: Int) {
        guard let index = slots.firstIndex(where: { $0.num == num }) else { return }
        if slots[index].lastFollowed > 0, let heard = slots[index].heard {
            skips[Key(heard)] = Skip(count: heard.text.count, isCleared: true, row: num)
        }
        slots[index] = Slot(num: num)
    }

    /// What follows the first `count` characters, without the rest of a word that was being sent then.
    static func rest(of text: String, after count: Int) -> String {
        guard count > 0 else { return text }
        let rest = text.dropFirst(count)
        guard text.prefix(count).last?.isWhitespace == false else { return String(rest) }
        return String(rest.drop { !$0.isWhitespace })
    }
}
