//
//  SignalFinder.swift
//  CWnow
//

import Foundation
import FTX1Kit
import MorseKit
import Observation

/// Tunes to each station reported on the band the radio is on, and notes which of them can be heard.
/// It only receives.
@Observable
final class SignalFinder {
    static let shared = SignalFinder()

    struct Result {
        let hearing: SpotHearing
        /// The strongest signal above the noise, in dB.
        let strength: Double?
        /// Every character that was read, also if it makes no sense. Empty if there were none.
        let text: String
        let date: Date
    }

    /// In seconds, for stations that are silent at first: most listen about as long as they send.
    static let longestStay = 15

    /// The frequency listened to now, and how many there are.
    struct Progress { let calls: [String], frequency: Int64, number: Int, count: Int }
    private(set) var progress: Progress?
    var isSearching: Bool { task != nil }

    private var results: [String: Result] = [:]
    private var task: Task<Void, Never>?
    private var isStopping = false
    private var returns = true

    private static func key(_ spot: Spot) -> String { "\(spot.call) \(spot.frequency)" }

    /// What was heard of a station on the frequency where it is reported. Nil if not tried yet.
    func result(for spot: Spot) -> Result? { results[Self.key(spot)] }

    func isListening(for spot: Spot) -> Bool {
        progress.map { $0.frequency == spot.frequency && $0.calls.contains(spot.call) } ?? false
    }

    /// Those on the band the radio is on.
    static func reachable(_ spots: [Spot]) -> [Spot] {
        guard let here = CWReceiver.shared.frequency.map({ Band.name(for: $0) }), !here.isEmpty else { return [] }
        return spots.filter { Band.name(for: $0.frequency) == here }
    }

    /// How soon to listen for a station: first those not tried yet, then those that were quiet, then those heard already.
    private func turn(of spot: Spot, worked: Set<Spot.ID>) -> Int {
        if worked.contains(spot.id) { return 4 }
        switch result(for: spot)?.hearing {
        case nil: return 0
        case .nothing: return 1
        case .morse: return 2
        case .station: return 3
        }
    }

    /// - Parameter worked: those that were worked on this band today. They come last.
    func start(with spots: [Spot], worked: Set<Spot.ID>) {
        let receiver = CWReceiver.shared, targets = Self.reachable(spots)
        guard task == nil, !targets.isEmpty, receiver.isConnected, !receiver.isSending, !receiver.isWaiting,
              let home = receiver.frequency, let mode = receiver.mode else { return }
        isStopping = false
        returns = true
        Speaker.shared.stop()
        task = Task {
            await search(targets, worked, from: home, mode)
            progress = nil
            task = nil
        }
    }

    /// Ends the search, and waits until the radio is no longer being tuned.
    /// - Parameter returning: whether to go back to where the radio was at the start.
    func stop(returning: Bool) async {
        guard let task else { return }
        isStopping = true
        returns = returning
        await task.value
    }

    private func search(_ spots: [Spot], _ worked: Set<Spot.ID>, from home: Int64, _ homeMode: FTX1Mode) async {
        let receiver = CWReceiver.shared
        // By frequency among those whose turn is the same.
        let places = Dictionary(grouping: spots, by: \.frequency)
            .map { (key: $0.key, value: $0.value, turn: $0.value.map { turn(of: $0, worked: worked) }.min() ?? 0) }
            .sorted { ($0.turn, $0.key) < ($1.turn, $1.key) }
        for (index, place) in places.enumerated() {
            guard !isStopping, receiver.isConnected, !receiver.isSending, !receiver.isWaiting else { break }
            progress = Progress(calls: place.value.map(\.call), frequency: place.key, number: index + 1, count: places.count)
            guard await listen(for: place.value, at: place.key) else { return }
            // The reason is shown above the list.
            guard receiver.tuneError == nil else { break }
        }
        guard returns, receiver.isConnected, !receiver.isSending, !receiver.isWaiting else { return }
        let problem = receiver.tuneError
        await receiver.tune(to: home, mode: homeMode)
        if let problem, receiver.tuneError == nil { receiver.keepTuneError(problem) }
    }

    /// Returns false if the radio was tuned elsewhere meanwhile: the user has found something.
    private func listen(for spots: [Spot], at frequency: Int64) async -> Bool {
        let receiver = CWReceiver.shared
        var strength: Double?
        func hearings(in text: String) -> [SpotHearing] {
            let texts = text.components(separatedBy: " / ")
            return spots.map { SpotHearing(of: $0.call, in: texts) }
        }
        let text = await receiver.listen(Double(frequency), timeInterval: Self.longestStay) { text in
            if let now = receiver.signalNow { strength = max(strength ?? now, now) }
            return isStopping || hearings(in: text).allSatisfy { $0 == .station }
        }
        if receiver.wasTunedAway { return false }
        guard !isStopping, receiver.isConnected, receiver.tuneError == nil else { return true }
        for (spot, read) in zip(spots, hearings(in: text)) {
            // Somebody keyed here, even if it was too short to read. A few characters without a clear signal may be noise.
            let hearing = read == .nothing && strength != nil ? .morse : read
            results[Self.key(spot)] = Result(hearing: hearing, strength: hearing == .nothing ? nil : strength, text: text, date: Date())
            receiver.note("FIND \(spot.call) \(frequency) Hz: \(hearing)\(strength.map { String(format: ", %.0f dB", $0) } ?? "")\(text.isEmpty ? "" : ", heard \(text)")")
        }
        return true
    }
}
