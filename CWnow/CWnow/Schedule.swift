//
//  Schedule.swift
//  CWnow
//

import Foundation

/// The contents of `events.json`: who sends or calls CW, and when.
/// The events are laid out as those in MSeven's `sites.json`, with a few fields for CW added.
nonisolated struct Schedule: Decodable {
    /// The day it was last changed, as `2026-12-29`.
    let updated: String?
    let sources: [Source]

    struct Source: Decodable {
        /// Such as `W1AW`, or what is called, such as `SST`.
        let call: String
        let name: String
        let detailsUrl: String?
        /// In MHz.
        let frequencies: [Double]?
        /// From and to, in MHz.
        let ranges: [[Double]]?
        let events: [Entry]
    }

    struct Entry: Decodable {
        enum Repeats: String, Decodable { case weekly, monthly, once }
        enum Kind: String, Decodable { case listen, contact }

        let type: Repeats
        /// MON, TUE, WED, THU, FRI, SAT or SUN.
        let day: String?
        /// For monthly events: 2 is the second such day of the month.
        let week: Int?
        /// As `19:00`, in the time zone.
        let startTime: String?
        let endTime: String?
        /// The day it ends, if it lasts longer than a day.
        let endDay: String?
        /// For events that happen once, as `2027-01-01T00:00:00`, in the time zone.
        let startDate: String?
        let endDate: String?
        let timezone: String
        let description: String
        let kind: Kind?
        /// In words per minute, in the order sent.
        let speeds: [Double]?
        let maxSpeed: Double?
        /// What the stations tell each other.
        let exchange: String?
        /// The raw value of the `CWEvent` with prompts for it.
        let cwEvent: String?
    }

    /// Reads the file, and says which event has a mistake if one does.
    init(json: Data) throws {
        self = try JSONDecoder().decode(Schedule.self, from: json)
        for source in sources {
            if let range = (source.ranges ?? []).first(where: { $0.count != 2 || $0[0] > $0[1] }) {
                throw ScheduleStore.Problem("\(source.call): the range \(range) should be two frequencies in MHz, the lower first.")
            }
            for entry in source.events {
                if let mistake = entry.mistake { throw ScheduleStore.Problem("\(source.call), \(entry.description): \(mistake)") }
            }
        }
    }

    /// Everything that is on at some time in the interval, the earliest first.
    func events(in interval: DateInterval) -> [Event] {
        sources.flatMap { source in
            source.events.flatMap { entry in
                entry.times(in: interval).map { Event(source: source, entry: entry, time: $0.start, end: $0.end) }
            }
        }
        .sorted { ($0.time, $0.id) < ($1.time, $1.id) }
    }
}

nonisolated extension Schedule.Entry {
    /// What is wrong with it, if anything.
    var mistake: String? {
        guard let zone = TimeZone(identifier: timezone) else { return "there is no time zone “\(timezone)”." }
        if type == .once {
            guard let start = Self.date(startDate, in: zone), let end = Self.date(endDate, in: zone) else {
                return "startDate and endDate should look like 2027-01-01T18:00:00."
            }
            return start < end ? nil : "it ends before it starts."
        }
        if Self.weekday(day) == nil { return "day should be MON, TUE, WED, THU, FRI, SAT or SUN." }
        if endDay != nil, Self.weekday(endDay) == nil { return "endDay should be MON, TUE, WED, THU, FRI, SAT or SUN." }
        if Self.clock(startTime) == nil || Self.clock(endTime) == nil { return "startTime and endTime should look like 19:00." }
        if type == .monthly, !(1...5).contains(week ?? 0) { return "week should be 1 to 5." }
        return nil
    }

    func times(in interval: DateInterval) -> [DateInterval] {
        guard let zone = TimeZone(identifier: timezone) else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        if type == .once {
            guard let start = Self.date(startDate, in: zone), let end = Self.date(endDate, in: zone), start < end else { return [] }
            return start < interval.end && end > interval.start ? [DateInterval(start: start, end: end)] : []
        }
        guard let weekday = Self.weekday(day), let from = Self.clock(startTime), let to = Self.clock(endTime) else { return [] }
        // Whole days from the start day to the end day. Without an end day it ends within 24 hours.
        var days = endDay.flatMap(Self.weekday).map { ($0 - weekday + 7) % 7 } ?? 0
        if days == 0, to <= from { days = 1 }

        var found: [DateInterval] = []
        var date = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: interval.start))!
        while date < interval.end {
            defer { date = calendar.date(byAdding: .day, value: 1, to: date)! }
            guard calendar.component(.weekday, from: date) == weekday,
                  type == .weekly || calendar.component(.weekdayOrdinal, from: date) == week,
                  let start = calendar.date(bySettingHour: from.hour, minute: from.minute, second: 0, of: date),
                  let last = calendar.date(byAdding: .day, value: days, to: date),
                  let end = calendar.date(bySettingHour: to.hour, minute: to.minute, second: 0, of: last),
                  start < interval.end, end > interval.start, start < end else { continue }
            found.append(DateInterval(start: start, end: end))
        }
        return found
    }

    private static func weekday(_ name: String?) -> Int? {
        name.flatMap { ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"].firstIndex(of: $0.uppercased()) }.map { $0 + 1 }
    }

    private static func clock(_ text: String?) -> (hour: Int, minute: Int)? {
        let parts = (text ?? "").split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 && (0...23).contains(parts[0]) && (0...59).contains(parts[1]) ? (parts[0], parts[1]) : nil
    }

    private static func date(_ text: String?, in zone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return text.flatMap(formatter.date(from:))
    }
}

/// One time that something in the schedule is on.
nonisolated struct Event: Identifiable, Equatable, Hashable {
    /// Where to tune for it.
    struct Spot: Hashable {
        /// In Hz.
        let frequency: Int64
        /// The end of the range to look in. Nil if it is on exactly that frequency.
        let upTo: Int64?
    }

    let id: String
    let time: Date
    let end: Date
    let call: String
    let source: String
    let title: String
    let isListening: Bool
    /// Such as `35 to 10 WPM`.
    let speed: String?
    let exchange: String?
    let spots: [Spot]
    let link: URL?
    let cwEvent: String?

    init(source: Schedule.Source, entry: Schedule.Entry, time: Date, end: Date) {
        id = "\(source.call) \(entry.description) \(time.timeIntervalSince1970)"
        self.time = time
        self.end = end
        call = source.call
        self.source = source.name
        title = entry.description
        isListening = entry.kind == .listen
        exchange = entry.exchange
        link = source.detailsUrl.flatMap(URL.init(string:))
        cwEvent = entry.cwEvent
        let text = { (wpm: Double) in wpm.formatted(.number.precision(.fractionLength(0...1))) }
        if let speeds = entry.speeds, let first = speeds.first, let last = speeds.last {
            speed = (first == last ? text(first) : "\(text(first)) to \(text(last))") + " WPM"
        } else {
            speed = entry.maxSpeed.map { "up to \(text($0)) WPM" }
        }
        let hertz = { (megahertz: Double) in Int64((megahertz * 1_000_000).rounded()) }
        spots = (source.frequencies ?? []).map { Spot(frequency: hertz($0), upTo: nil) }
            + (source.ranges ?? []).filter { $0.count == 2 }.map { Spot(frequency: hertz($0[0]), upTo: hertz($0[1])) }
    }

    func isOn(at now: Date) -> Bool { time <= now && now < end }

    /// Whether a radio tuned to `hertz` would hear it. Near enough counts, as many tune by ear.
    func isHere(_ hertz: Int64) -> Bool {
        spots.contains { ($0.frequency - 500...($0.upTo ?? $0.frequency) + 500).contains(hertz) }
    }

    /// Whether it is a certain station on certain frequencies, rather than an event with many.
    var isOneStation: Bool { isListening && !spots.isEmpty && spots.allSatisfy { $0.upTo == nil } }
}
