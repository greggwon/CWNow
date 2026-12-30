//
//  ScheduleView.swift
//  CWnow
//
//  Created by gregg on 12/29/26.
//

import SwiftUI
import SwiftData
import FTX1Kit

struct ScheduleView : View {
    @State private var events: [Event] = []
    @State private var store = ScheduleStore.shared
    @State private var receiver = CWReceiver.shared
    var body : some View {
        // Every minute, so that what is over goes away.
        TimelineView(.everyMinute) { timeline in
            let now = timeline.date
            VStack(spacing:4) {
                // Without the website there is still the copy, so only what the user chose is worth a warning.
                if let problem = store.problem, store.source != .website {
                    Text("Your schedule could not be read: \(problem) Showing: \(store.status)")
                        .foregroundStyle(.red)
                }
                if let error = receiver.tuneError {
                    Text("Not tuned: \(error)")
                        .foregroundStyle(.red)
                }
                SchedList(title: "Upcoming Events", events: events.filter { isUpcomming($0, now: now) }, now: now)
                SchedList(title: "Next Week", events: events.filter { isLater($0, now: now) }, now: now)
            }.padding(4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: load)
        .onChange(of: store.version, initial: true) { show() }
    }

    /// Reads events.json from where the settings say.
    private func load() {
        show()
        Task { await store.load() }
    }

    /// A few days more than are shown, in case the window stays open.
    private func show() {
        events = store.schedule?.events(in: DateInterval(start: .now, duration: 14 * 86_400)) ?? []
    }

    /// On now, or starts today or in the two days after it.
    func isUpcomming(_ event: Event, now: Date) -> Bool {
        event.end > now && event.time < day(3, after: now)
    }
    /// Starts in the seven days after those.
    func isLater(_ event: Event, now: Date) -> Bool {
        event.time >= day(3, after: now) && event.time < day(10, after: now)
    }
    /// The start of the day that many days after today, in local time.
    private func day(_ days: Int, after now: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now))!
    }
}

/// A box of events under the day each starts.
struct SchedList : View {
    let title: String
    let events: [Event]
    let now: Date
    var body : some View {
        VStack(alignment: .leading, spacing:4) {
            Text(title)
                .font(.title)
                .bold()
                .foregroundColor(.accentColor)
                .frame(maxWidth: .infinity)

            RoundedRectangle(cornerRadius: 2)
                .frame(height:2)
                .padding(.horizontal, 8)
            if events.isEmpty {
                Text("Nothing scheduled")
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                ForEach(days, id: \.self) { day in
                    Text(day.formatted(.dateTime.weekday(.wide).month().day()))
                        .bold()
                        .padding(.top, 4)
                        .frame(maxWidth:.infinity)
                        .cornerRadius(6)
                        .padding(4)
                        .background(Gradient(colors:[.green.opacity(0.3),.blue.opacity(0.2)]))
                        .overlay {
                            RoundedRectangle(cornerRadius:6)
                                .stroke(.secondary, lineWidth:1)
                        }
                        .cornerRadius(6)
                    ForEach(events.filter { start(of: $0) == day }) { ev in
                        SchedView(event: ev, now: now)
                            .padding(4)
                            .background(Gradient(colors:[.orange.opacity(0.3),.yellow.opacity(0.2)]))
                            .cornerRadius(6)
                    }
                }
            }
        }
        .padding(4)
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(.primary, lineWidth: 1)
        }
    }

    private var days: [Date] { Set(events.map(start)).sorted() }

    /// The day it is listed under: today if it began earlier.
    private func start(of event: Event) -> Date { Calendar.current.startOfDay(for: max(event.time, now)) }
}

struct SchedView : View {
    let event: Event
    let now: Date
    @State private var receiver = CWReceiver.shared
    var body : some View {
        HStack {
            VStack(alignment: .leading) {
                Text(times)
                    .monospacedDigit()
                Text(countdown)
                    .font(.caption)
                    .foregroundStyle(event.isOn(at: now) ? .green : .secondary)
            }
            .frame(width: 170, alignment: .leading)
            Text(event.call)
                .bold()
                .frame(width: 60, alignment: .leading)
                .help(event.source)
            Image(systemName: event.isListening ? "ear" : "person.2.wave.2")
                .foregroundStyle(.secondary)
                .frame(width: 26)
                .help(event.isListening ? "To listen to" : "To make contacts")
            VStack(alignment: .leading) {
                Text(event.title)
                if let exchange = event.exchange {
                    Text("Send: \(exchange)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let speed = event.speed {
                Text(speed)
                    .foregroundStyle(.secondary)
            }
            if let link = event.link {
                Link(destination: link) { Image(systemName: "safari") }
                    .help("Open the page of \(event.source)")
            }
            Menu("Tune") {
                ForEach(event.spots, id: \.self) { spot in
                    Button(name(of: spot)) { tune(to: spot) }
                }
            }
            .frame(width: 80)
            .disabled(event.spots.isEmpty || !receiver.isConnected || receiver.isSending)
            .help(event.spots.isEmpty ? "No frequencies are given for this" : "Tunes the radio there. It does not transmit.")
        }
    }
    
    private var times: String {
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        let isShort = event.end.timeIntervalSince(event.time) < 43_200
        return event.time.formatted(time) + " – " + (isShort ? "" : event.end.formatted(.dateTime.weekday()) + " ") + event.end.formatted(time)
    }
    
    private var countdown: String {
        if event.isOn(at: now) { return "On now" }
        return event.time.formatted(.relative(presentation: .numeric))
    }
    
    private func name(of spot: Event.Spot) -> String {
        let megahertz = { (hertz: Int64) in String(format: "%.4f", Double(hertz) / 1_000_000) }
        return "\(Band.name(for: spot.frequency))  \(megahertz(spot.frequency))" + (spot.upTo.map { " – \(megahertz($0))" } ?? "")
    }
    
    private func tune(to spot: Event.Spot) {
        // As with LSB and USB: CW-L on 40 meters and below, CW-U on 30 meters and above.
        let mode: FTX1Mode = spot.frequency < 10_000_000 ? .cwL : .cwU
        Task {
            await receiver.tune(to: spot.frequency, mode: mode)
            // As the Use button does: the messages stay until Set TX Prompts is pressed.
            if receiver.frequency == spot.frequency, let event = event.cwEvent.flatMap(CWEvent.init(rawValue:)) { receiver.event = event }
        }
    }
}

#Preview {
    ScheduleView()
}
