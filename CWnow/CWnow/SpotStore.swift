//
//  SpotStore.swift
//  CWnow
//

import Foundation
import Observation

/// A station on the air from a park, as reported on pota.app.
nonisolated struct Spot: Identifiable, Equatable {
    let id: String
    let call: String
    /// In Hz.
    let frequency: Int64
    let mode: String
    /// Such as `US-12547`.
    let reference: String
    let place: String
    /// Such as `US-WA`.
    let region: String
    let time: Date
    let spotter: String
    let comments: String
    /// Of the park, if known.
    let position: Place?

    var link: URL? { URL(string: "https://pota.app/#/park/\(reference)") }

    /// Whether the comment says that the station has stopped, and not only that it will.
    var hasStopped: Bool {
        let words = comments.uppercased().split { !$0.isLetter && !$0.isNumber }
        guard let index = words.firstIndex(of: "QRT") else { return false }
        let next = words.dropFirst(index + 1).first ?? ""
        return !["SOON", "IN", "AT", "SHORTLY"].contains(next) && words[..<index].last != "NOT"
    }
}

nonisolated extension Spot {
    /// One entry of `https://api.pota.app/spot/activator`. It is not documented, so little is taken for granted.
    private struct Entry: Decodable {
        let spotId: Int?
        let activator: String?
        /// In kHz, as text.
        let frequency: String?
        let mode: String?
        let reference: String?
        let name: String?
        let locationDesc: String?
        /// In UTC, without saying so.
        let spotTime: String?
        let spotter: String?
        let comments: String?
        let latitude: Double?
        let longitude: Double?
        let grid6: String?
        let grid4: String?
    }

    /// Leaves out entries that cannot be read.
    private struct Lenient: Decodable {
        let entry: Entry?
        init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
    }

    /// The CW stations still on the air, the latest report first.
    static func cw(from json: Data) throws -> [Spot] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let spots = try JSONDecoder().decode([Lenient].self, from: json).compactMap { item -> Spot? in
            guard let entry = item.entry, let call = entry.activator?.uppercased(), !call.isEmpty,
                  let mode = entry.mode?.uppercased(), mode == "CW",
                  let kilohertz = entry.frequency.flatMap(Double.init), (100...470_000).contains(kilohertz),
                  let time = entry.spotTime.flatMap({ formatter.date(from: String($0.prefix(19))) }) else { return nil }
            let reference = entry.reference ?? ""
            var position: Place?
            if let latitude = entry.latitude, let longitude = entry.longitude { position = Place(latitude: latitude, longitude: longitude) }
            position = position ?? entry.grid6.flatMap { Place(grid: $0) } ?? entry.grid4.flatMap { Place(grid: $0) }
            return Spot(id: "\(call) \(reference) \(entry.spotId ?? 0)", call: call, frequency: Int64((kilohertz * 1000).rounded()), mode: mode,
                        reference: reference, place: entry.name ?? "", region: entry.locationDesc ?? "", time: time,
                        spotter: entry.spotter ?? "", comments: entry.comments ?? "", position: position)
        }
        // Only the last report of each station counts, also for whether it has stopped.
        var seen: Set<String> = []
        return spots.sorted { ($0.time, $0.id) > ($1.time, $1.id) }
            .filter { seen.insert($0.call).inserted && !$0.hasStopped }
    }
}

/// Reads the spots from pota.app, at most once a minute.
@Observable
final class SpotStore {
    static let shared = SpotStore()

    private(set) var spots: [Spot] = []
    private(set) var updated: Date?
    private(set) var problem: String?

    private static let address = URL(string: "https://api.pota.app/spot/activator")!
    private static let interval: TimeInterval = 60
    private var lastAsked: Date?
    var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    /// Keeps the spots up to date until cancelled.
    func follow() async {
        while !Task.isCancelled {
            // Going back and forth between the tabs does not ask more often.
            let wait = lastAsked.map { Self.interval + $0.timeIntervalSinceNow } ?? 0
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    func load() async {
        lastAsked = .now
        do {
            let (data, response) = try await session.data(from: Self.address)
            if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 {
                problem = "pota.app answered with error \(code)."
                return
            }
            spots = try Spot.cw(from: data)
            updated = .now
            problem = nil
        } catch is DecodingError {
            problem = "The answer from pota.app was not understood."
        } catch {
            // Not a problem if it is only that the tab was left.
            if (error as? URLError)?.code == .cancelled || error is CancellationError { lastAsked = nil } else { problem = error.localizedDescription }
        }
    }
}
