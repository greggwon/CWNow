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
        let text: String
        let date: Date
    }

    /// For stations that are silent at first: most listen about as long as they send.
    static let longestStay = Duration.seconds(15)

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

    func start(with spots: [Spot]) {
        let receiver = CWReceiver.shared, targets = Self.reachable(spots)
        guard task == nil, !targets.isEmpty, receiver.isConnected, !receiver.isSending, !receiver.isWaiting,
              let home = receiver.frequency, let mode = receiver.mode else { return }
        isStopping = false
        returns = true
        Speaker.shared.stop()
        task = Task {
            await search(targets, from: home, mode)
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

    private func search(_ spots: [Spot], from home: Int64, _ homeMode: FTX1Mode) async {
        let receiver = CWReceiver.shared
        let places = Dictionary(grouping: spots, by: \.frequency).sorted { $0.key < $1.key }
        for (index, place) in places.enumerated() {
            guard !isStopping, receiver.isConnected, !receiver.isSending, !receiver.isWaiting else { break }
            progress = Progress(calls: place.value.map(\.call), frequency: place.key, number: index + 1, count: places.count)
            let mode = homeMode.isCW ? homeMode : Band.usualMode(like: .CWU, at: place.key)?.radio ?? .cwU
            await receiver.tune(to: place.key, mode: mode)
            // The reason is shown above the list.
            guard receiver.tuneError == nil, receiver.frequency == place.key else { break }
            guard await listen(for: place.value, at: place.key) else { return }
        }
        guard returns, receiver.isConnected, !receiver.isSending, !receiver.isWaiting else { return }
        let problem = receiver.tuneError
        await receiver.tune(to: home, mode: homeMode)
        if let problem, receiver.tuneError == nil { receiver.keepTuneError(problem) }
    }

    /// Returns false if the radio was tuned elsewhere meanwhile: the user has found something.
    private func listen(for spots: [Spot], at frequency: Int64) async -> Bool {
        let receiver = CWReceiver.shared, clock = ContinuousClock(), start = clock.now
        var strength: Double?, elsewhere: ContinuousClock.Instant?
        // The decoder first has to notice that the radio was tuned.
        try? await Task.sleep(for: .milliseconds(500))
        while !isStopping, receiver.isConnected {
            // One reading may be from before the radio was tuned.
            if receiver.frequency == frequency { elsewhere = nil } else {
                elsewhere = elsewhere ?? clock.now
                if let elsewhere, clock.now - elsewhere > .milliseconds(1500) { return false }
            }
            if let now = receiver.signalNow { strength = max(strength ?? now, now) }
            let texts = receiver.heardHere.map(\.text)
            let hearings = spots.map { SpotHearing(of: $0.call, in: texts) }
            let isOver = clock.now - start >= Self.longestStay
            if isOver || hearings.allSatisfy({ $0 == .station }) {
                let text = texts.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.max { $0.count < $1.count } ?? ""
                for (spot, hearing) in zip(spots, hearings) {
                    results[Self.key(spot)] = Result(hearing: hearing, strength: hearing == .nothing ? nil : strength, text: text, date: Date())
                    receiver.note("FIND \(spot.call) \(frequency) Hz: \(hearing)\(strength.map { String(format: ", %.0f dB", $0) } ?? "")")
                }
                return true
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return true
    }
}
