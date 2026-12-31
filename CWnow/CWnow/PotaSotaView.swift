//
//  PotaSotaView.swift
//  CWnow
//
//  Created by gregg on 12/29/26.
//

import SwiftUI
import SwiftData
import FTX1Kit
import MorseKit

struct PotaSotaView : View {
    @State private var store = SpotStore.shared
    @State private var receiver = CWReceiver.shared
    var body : some View {
        // Every minute, for how long ago each was reported.
        TimelineView(.everyMinute) { timeline in
            VStack(spacing:4) {
                if let error = receiver.tuneError {
                    Text("Not tuned: \(error)")
                        .foregroundStyle(.red)
                }
                if receiver.ownPlace == nil {
                    Text("For bearings and distances, enter your grid square in Settings > My Station.")
                        .foregroundStyle(.secondary)
                }
                SpotList(title: "Parks on the Air: CW", spots: store.spots, updated: store.updated, problem: store.problem,
                         now: max(timeline.date, store.updated ?? .distantPast))
            }.padding(4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Ends when another tab is chosen.
        .task { await store.follow() }
        .task { await receiver.findOwnGrid() }
    }
}

/// A box of spots, sorted and limited to a band as the user chooses.
struct SpotList : View {
    let title: String
    let spots: [Spot]
    let updated: Date?
    let problem: String?
    let now: Date
    @State private var receiver = CWReceiver.shared
    @State private var finder = SignalFinder.shared
    @Query(sort: \LogItem.timestamp, order: .reverse) private var logs: [LogItem]
    @AppStorage("spots.nearestFirst") private var nearestFirst = false
    /// Such as `40m`. Empty for all.
    @AppStorage("spots.band") private var band = ""
    var body : some View {
        VStack(spacing:4) {
            VStack( spacing:0) {
                Text(title)
                    .font(.title)
                    .foregroundColor(.accentColor)
                HStack {
                    Picker("Sort by", selection: $nearestFirst) {
                        Text("Newest").tag(false)
                        Text("Nearest").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .disabled(receiver.ownPlace == nil)
                    Picker("Band", selection: $band) {
                        Text("All").tag("")
                        ForEach(bands, id: \.self) { Text($0).tag($0) }
                    }
                    .fixedSize()
                    findButton
                }
                if let progress = finder.progress {
                    Text("Listening for \(progress.calls.joined(separator: ", ")) on \(progress.frequency.megahertz) MHz, \(progress.number) of \(progress.count)")
                        .font(.caption)
                }
                HStack {
                    if let updated {
                        Text("\(band.isEmpty ? "" : "\(shown.count) of ")\(spots.count) on the air, as of \(updated.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(.secondary)
                    }
                    if let problem {
                        Text("Not up to date: \(problem)")
                            .foregroundStyle(.red)
                    }
                }
                .font(.caption)
            }                            .padding(4)
                .frame(maxWidth:.infinity)
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(.primary, lineWidth:1)
                }
                .background(Gradient(colors: [.gray.opacity(0.5),.gray.opacity(0.2)]))

//            RoundedRectangle(cornerRadius: 2)
//                .frame(height:2)
//                .padding(.horizontal, 8)
            ScrollView {
                if shown.isEmpty {
                    Text(updated != nil ? "No CW stations are reported now\(band.isEmpty ? "" : " on \(band)")" : problem == nil ? "Looking for spots…" : "")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity)
                }
                ForEach(bands.filter { !shownFor($0).isEmpty }, id: \.self) { b in
                    VStack(spacing:2) {
                        HStack {
                            if let frq = freqForBand(b), let r = Band.freqRangeFor(b) {
                                Text("\(b) - \(frq)mhz: \(r)")
                            } else {
                                Text(b)
                            }
                        }.bold()
                            .font(.title)
                            .padding(4)
                            .frame(maxWidth:.infinity)
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(.primary, lineWidth:1)
                            }
                            .background( .blue.opacity(0.4))
                            .cornerRadius(6)
                        Group {
                            ForEach(shownFor(b)) { spot in
                                SpotView(spot: spot, now: now, worked: contact(with: spot))
                                    .padding(4)
                                    .background(Gradient(colors:[.green.opacity(0.3),.yellow.opacity(0.2)]))
                                    .cornerRadius(6)
                            }
                        }
                    }
                }
            }
        }
        .padding(4)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(.primary, lineWidth: 1)
        }
    }
    
    /// Today's contact with that station, rather one on the same band. The day is that of UTC, by which parks are counted.
    private func contact(with spot: Spot) -> SpotView.Worked? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = calendar.startOfDay(for: now), call = CWDecoder.baseCallsign(spot.call), band = Band.name(for: spot.frequency)
        // The latest come first.
        let today = logs.prefix { $0.timestamp >= start }
        let same = today.filter { CWDecoder.baseCallsign($0.callsign) == call }
        if let entry = same.first(where: { Band.name(for: $0.frequency) == band }) { return .init(entry: entry, certainty: .here) }
        // Another callsign may be sent there than the one reported. But not if that station is reported elsewhere.
        let likely = today.first { entry in
            abs(entry.frequency - spot.frequency) <= 300 && entry.isParkContact
                && !spots.contains { CWDecoder.baseCallsign($0.call) == CWDecoder.baseCallsign(entry.callsign) }
        }
        if let likely { return .init(entry: likely, certainty: .likely) }
        return same.first.map { .init(entry: $0, certainty: .otherBand) }
    }

    @ViewBuilder private var findButton: some View {
        if finder.isSearching {
            Button("Stop") { Task { await finder.stop(returning: true) } }
                .help("Stops looking, and tunes the radio back to where it was.")
        } else {
            let here = receiver.frequency.map { Band.name(for: $0) } ?? "", count = SignalFinder.reachable(spots).count
            Button("Find Signals", systemImage: "antenna.radiowaves.left.and.right") {
                finder.start(with: spots, worked: Set(spots.filter { contact(with: $0)?.certainty == .here }.map(\.id)))
            }
                .disabled(!receiver.isConnected || receiver.isSending || receiver.isWaiting || count == 0)
                .help(!receiver.isConnected ? "Connect the radio first."
                      : count == 0 ? "No stations are reported on the band the radio is on."
                      : "Listens for each of the \(count) stations on \(here), up to 15 seconds each, and shows which can be heard. Those not tried yet come first, and those worked today last. It does not transmit, and tunes back afterward.")
        }
    }

    private func freqForBand( _ bnd: String ) -> String? {
        return Band.baseFreq(bnd)
    }
    
    private func shownFor(_ band: String ) -> [Spot] {
        // Must not set `self.band`: that is the user's choice, and changing it here draws the list again without end.
        shown.filter { Band.name(for: $0.frequency) == band }
    }

    /// Those with a station now, and the one chosen, from the lowest up.
    private var bands: [String] {
        let present = Set(spots.map { Band.name(for: $0.frequency) } + [band])
        return Band.names.filter(present.contains)
    }

    private var shown: [Spot] {
        let chosen = band.isEmpty ? spots : spots.filter { Band.name(for: $0.frequency) == band }
        guard nearestFirst, let own = receiver.ownPlace else { return chosen }
        // Those without a position come last.
        return chosen.map { ($0, $0.position.map { own.distance(to: $0).value } ?? .infinity) }
            .sorted { ($0.1, $1.0.time) < ($1.1, $0.0.time) }.map(\.0)
    }
}

struct SpotView : View {
    let spot: Spot
    let now: Date
    /// A contact in today's log that is, or may be, with the station.
    struct Worked {
        enum Certainty { case here, otherBand, likely }
        let entry: LogItem
        let certainty: Certainty

        var title: String {
            switch certainty {
            case .here: "Worked today"
            case .otherBand: "Worked on \(Band.name(for: entry.frequency))"
            case .likely: "Likely worked"
            }
        }
        var explanation: String {
            let logged = "In your log: \(entry.callsign) on \(entry.frequency.megahertz) MHz, \(entry.timestamp.logTime) UTC."
            switch certainty {
            case .here: return logged
            case .otherBand: return logged + " Parks on the Air counts another band as another contact."
            case .likely: return logged + " That was a park on this frequency, but with another callsign than the one reported."
            }
        }
    }
    var worked: Worked?
    @State private var receiver = CWReceiver.shared
    var body : some View {
        HStack {
            VStack(alignment: .leading) {
                Text(spot.call)
                    .bold()
                    .textSelection(.enabled)
                Text(age)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let worked {
                    Label(worked.title, systemImage: worked.certainty == .here ? "checkmark.seal.fill" : "checkmark.seal")
                        .font(.caption)
                        .bold(worked.certainty == .here)
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                        .help(worked.explanation)
                }
            }
            .frame(width: 120, alignment: .leading)
            VStack(alignment: .leading) {
                Text(spot.frequency.megahertz)
                    .monospacedDigit()
                    .bold(receiver.frequency == spot.frequency)
                Text(Band.name(for: spot.frequency))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 90, alignment: .leading)
            VStack(alignment: .leading) {
                Text(spot.region)
                    .lineLimit(1)
                Text(spot.reference)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 100, alignment: .leading)
            .help(spot.region)
            VStack(alignment: .leading) {
                if let own = receiver.ownPlace, let there = spot.position {
                    Text(Place.text(bearing: own.bearing(to: there)))
                    Text(Place.text(distance: own.distance(to: there)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .frame(width: 80, alignment: .leading)
            .help(aim)
            VStack(alignment: .leading) {
                Text(spot.place)
                    .lineLimit(1)
                Text(spot.comments.isEmpty ? "Reported by \(spot.spotter)" : "\(spot.spotter): \(spot.comments)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(spot.comments)
            }
            Spacer()
            // Takes up its place when it is empty too, so that the columns line up.
            HStack(alignment: .firstTextBaseline) {
                if let heard = SignalFinder.shared.result(for: spot)?.text, !heard.isEmpty {
                    Text("Heard:")
                        .foregroundColor(.accentColor)
                    // The end is kept, because the callsign is often there.
                    Text(heard)
                        .lineLimit(2)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                        .help(heard)
                }
            }
            .font(.caption)
            .bold()
            .frame(width: 200, alignment: .leading)
            HeardView(spot: spot, now: now)
            if let link = spot.link {
                Link(destination: link) { Image(systemName: "safari") }
                    .help("Open the park's page on pota.app")
            }
            Button("Tune", action: tune)
                .disabled(!receiver.isConnected || receiver.isSending)
                .help("Tunes the radio there. It does not transmit.")
        }
    }

    private var aim: String {
        guard let own = receiver.ownPlace, let there = spot.position else { return "" }
        let long = (own.bearing(to: there) + 180).truncatingRemainder(dividingBy: 360)
        return "Aim there from true north. The long way around is \(Place.text(bearing: long))."
    }

    private var age: String {
        let minutes = Int(now.timeIntervalSince(spot.time) / 60)
        return minutes < 1 ? "just now" : "\(minutes) min ago"
    }

    private func tune() {
        let mode = Band.usualMode(like: .CWU, at: spot.frequency)?.radio ?? .cwU
        Task {
            await SignalFinder.shared.stop(returning: false)
            await receiver.tune(to: spot.frequency, mode: mode)
            // As the Use button does: the messages stay until Set TX Prompts is pressed.
            if receiver.frequency == spot.frequency { receiver.event = .pota }
        }
    }
}

/// What Find Signals heard of a station.
struct HeardView : View {
    let spot: Spot
    let now: Date
    @State private var finder = SignalFinder.shared
    var body : some View {
        VStack(alignment: .leading) {
            if finder.isListening(for: spot) {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    Text("Listening…").font(.caption)
                }
            } else if let result = finder.result(for: spot) {
                switch result.hearing {
                case .station:
                    Label(result.strength.map { "\(Int($0.rounded())) dB" } ?? "Heard", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case .morse:
                    Label("Some CW", systemImage: "waveform")
                        .foregroundStyle(.orange)
                case .nothing:
                    Label("Quiet", systemImage: "minus.circle")
                        .foregroundStyle(.secondary)
                }
                Text(age(of: result))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .frame(width: 100, alignment: .leading)
        .help(explanation)
    }

    private func age(of result: SignalFinder.Result) -> String {
        let minutes = Int(now.timeIntervalSince(result.date) / 60)
        return minutes < 1 ? "just now" : "\(minutes) min ago"
    }

    private var explanation: String {
        if finder.isListening(for: spot) { return "Listening for \(spot.call) for up to \(SignalFinder.longestStay) seconds. It does not transmit." }
        guard let result = finder.result(for: spot) else { return "" }
        switch result.hearing {
        case .station: return "The callsign \(spot.call) was heard here: \(result.text)"
        case .morse where result.text.isEmpty: return "A signal was heard here, but too little of it to read."
        case .morse: return "Morse code was heard here, but not the callsign \(spot.call): \(result.text)"
        case .nothing where !result.text.isEmpty: return "No clear signal was heard here. These characters may only be noise: \(result.text)"
        case .nothing: return "Nothing was heard here in 15 seconds. The station may have been listening."
        }
    }
}

#Preview("spots" ) {
    // Made up, in the order the app has them: the latest report first.
    let spots : [Spot] = [
        Spot(id: "1", call: "K1ABC", frequency: 14_061_000, mode: "CW", reference: "US-0001", place: "Sample National Park",
             region: "US-ME", time: .now, spotter: "W5XYZ", comments: "599 in OK", position: Place(latitude: 44.35, longitude: -68.21)),
        Spot(id: "2", call: "W8ABC", frequency: 7_034_500, mode: "CW", reference: "US-0002", place: "Sample State Park",
             region: "US-OH", time: .now.addingTimeInterval(-3 * 60), spotter: "W8ABC", comments: "", position: Place(latitude: 39.96, longitude: -83.00)),
        Spot(id: "3", call: "N7ABC/P", frequency: 14_058_200, mode: "CW", reference: "US-0003", place: "Sample National Wildlife Refuge with a Long Name",
             region: "US-WA,US-OR", time: .now.addingTimeInterval(-8 * 60), spotter: "K6XYZ", comments: "QRP 5 W, weak with fading, call again after the pileup", position: Place(latitude: 45.60, longitude: -121.18)),
        // Without a position: no bearing or distance.
        Spot(id: "4", call: "VE3ABC", frequency: 10_112_000, mode: "CW", reference: "CA-0004", place: "Sample Provincial Park",
             region: "CA-ON", time: .now.addingTimeInterval(-15 * 60), spotter: "RBN", comments: "17 dB 20 WPM", position: nil),
        Spot(id: "5", call: "K4ABC", frequency: 7_029_000, mode: "CW", reference: "US-0005", place: "Sample State Forest",
             region: "US-NC", time: .now.addingTimeInterval(-27 * 60), spotter: "N4XYZ", comments: "QRT soon", position: Place(latitude: 35.60, longitude: -82.55)),
    ]
    SpotList(title: "spots list", spots: spots, updated: .now, problem: nil, now: .now)
        .modelContainer(for: LogItem.self, inMemory: true)
}

#Preview("PotaSotaView") {
    PotaSotaView()
        .modelContainer(for: LogItem.self, inMemory: true)
}
