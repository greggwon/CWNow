//
//  ContentView.swift
//  CWnow
//
//  Created by gregg on 12/22/26.
//

import SwiftUI
import SwiftData
import FTX1Kit
import MorseKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Item.frequency) private var items: [Item]
    @State private var receiver = CWReceiver.shared

    var body: some View {
        NavigationViewWrapper {
            VStack(spacing:0) {
                VStack(spacing:0) {
                    HStack {
                        ButtonBar(addItem: addItem)
                    }
                }.padding(4)
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(.primary,lineWidth:2)
                    }.frame(maxWidth:.infinity)
                    .padding(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
                List {
                    ForEach(items) { item in
                        FrequencyRow(item: item)
                    }
                    .onDelete(perform: deleteItems)
                }.padding(4)
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(.primary,lineWidth:2)
                    }
                    .padding(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        }
    }

    private func addItem() {
        withAnimation { Item.requestStore(from: receiver, in: modelContext) }
    }

    private func deleteItems(offsets: IndexSet) {
        withAnimation {
            for index in offsets {
                modelContext.delete(items[index])
            }
        }
    }
}

fileprivate struct NavigationViewWrapper<Content: View>: View {
    let content: () -> Content
    @Environment(\.modelContext) private var modelContext
//    @State var toSend: String = ""
    @State private var receiver = CWReceiver.shared
    @State private var recvSelection: TextSelection?
    @State private var lastTXStation: String = ""
    /// Selected in the decoded text. While it is, `lastTXStation` does not follow whoever is heard.
    @State private var selectedCall: String?

    var body: some View {
        NavigationSplitView {
            content()
        } detail: {
            TabView {
                VStack(alignment: .leading, spacing:4) {
                    TXView(cntr: $receiver.contactNumber)
                        .padding(6)
                        .background(Gradient(colors: [.yellow.opacity(0.2),.blue.opacity(0.15)]))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(.primary, lineWidth: 1)
                        }
                        .cornerRadius(6)
                    HStack(spacing:2) {
                        DecoderView(recvSelection: $recvSelection, selectedCall: $selectedCall)
                            .padding(6)
                            .cornerRadius(6)
                            .background(Gradient(colors: [.blue.opacity(0.3), .green.opacity(0.15)]))
                            .cornerRadius(6)
                        QRZInfo(station: $lastTXStation)
                            .onChange(of: receiver.answeringCall, initial: true) { _, call in
                                // Stays until somebody else is heard.
                                if let call, selectedCall == nil, !SignalFinder.shared.isSearching { lastTXStation = call }
                            }
                            .onChange(of: selectedCall) { _, call in
                                if let call { lastTXStation = call }
                            }
                            .onChange(of: receiver.lastCalled) { _, called in
                                // Also one whose callsign was typed because it was not recognised.
                                if let called { lastTXStation = called.call }
                            }
                            .onChange(of: receiver.clearing) { _, cleared in
                                guard let cleared, cleared.call == nil || cleared.call == lastTXStation else { return }
                                lastTXStation = receiver.answeringCall ?? ""
                            }
                    }
                    LastContactView(lastTXStation: $lastTXStation)
                    FilterWidth()
                    ScheduledHere()
                    ReceiverView()
                        .overlay {
                            RoundedRectangle(cornerRadius:6)
                                .stroke(.primary, lineWidth:1)
                        }
                    if let audit = receiver.transmitAudit { TransmitSetup(audit: audit) }
                    VStack {
                        if let reading = receiver.transmitReading {
                            HStack {
                                Text("Last TX:")
                                Text("UTC: ")
                                    .foregroundColor(.accentColor)
                                Text("\(receiver.transmitDate.logTime)")
                                Text("Peak PWR: ")
                                    .foregroundColor(.accentColor)
                                Text("\(Int(reading.power * 100))%")
                                Text("SWR:")
                                    .foregroundColor(.accentColor)
                                Text("\(Int(reading.swr * 100))% of full scale")
                                Text( reading.isHighSWR ? "  HIGH SWR" : "")
                                    .foregroundStyle(reading.isHighSWR ? .red : .secondary)
                            }
                            .font(.caption)
                            .monospacedDigit()

                       }
                        if let error = receiver.recordingError {
                            Text("Not recording: \(error)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        if let error = receiver.tuneError {
                            Text("Not tuned: \(error)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        if let error = receiver.sendError {
                            Text("Not sent: \(error)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }.padding(4)
                    .frame(maxHeight:.infinity)
                    .tabItem {
                        Text("QSOs")
                    }
                    .tag("QSOs")
                VStack {
                    LogView()

                }.tabItem {
                    Text("Logs")
                }
                .tag("Logs")
                VStack {
                    ScheduleView()
                }.tabItem {
                    Text("CW Sched")
                }
                .tag("Sched")
                VStack {
                    PotaSotaView()
                }.tabItem {
                    Text("POTA SOTA")
                }
                .tag("POTASOTA")
            }
        }
        // Out here, so that receiving goes on whichever tab is showing.
        .task { await receiver.run() }
        .sheet(item: $receiver.itemToUpdate) { UpdateOrAdd(item: $0) }
        .sheet(isPresented: $receiver.isSendingSession) { SendSession() }
        .sheet(isPresented: $receiver.isCheckingRadio) { CheckRadio() }
        .alert("Save in \(receiver.modeWarning?.mode.rawValue ?? "this mode")?",
               isPresented: Binding { receiver.modeWarning != nil } set: { if !$0 { receiver.modeWarning = nil } },
               presenting: receiver.modeWarning) { warning in
            Button("Change to \(warning.usual.rawValue) and Save") {
                Task { if await receiver.change(to: warning.usual) { warning.save() } }
            }
            Button("Save in \(warning.mode.rawValue)") { warning.save() }
            Button("Cancel", role: .cancel) {}
        } message: { warning in
            Text("On \(warning.band), \(warning.usual.rawValue) is customary. The radio is in \(warning.mode.rawValue).")
        }
    }
}


/// Asks whether to store the present setup in an existing entry or a new one.
struct UpdateOrAdd : View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let item : Item
    @State private var receiver = CWReceiver.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Update or Add?")
                .font(.headline)
            Grid(alignment: .leading) {
                GridRow {
                    Text("Now:")
                    Text("\(receiver.frequency?.megahertz ?? "not connected") \(receiver.mode.flatMap { RadioMode($0) }?.rawValue ?? "")")
                }
                GridRow {
                    Text("Existing:")
                    Text("\(item.frequency.megahertz) \(item.mode.rawValue)  \(item.comment)")
                }
            }
            .monospacedDigit()
            if let usual = receiver.usualModeIfOther, let frequency = receiver.frequency {
                HStack {
                    Label("On \(Band.fullName(for: frequency)), \(usual.rawValue) is customary.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Change to \(usual.rawValue)") { Task { _ = await receiver.change(to: usual) } }
                        .disabled(receiver.isSending)
                }
            }
            Text("Update replaces the existing entry's frequency, mode and TX messages. Add keeps it and makes a new one.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Update") {
                    item.update(from: receiver)
                    receiver.activeItem = item.persistentModelID
                    dismiss()
                }
                .disabled(receiver.frequency == nil)
                Button("Add") {
                    withAnimation { Item.store(from: receiver, in: modelContext) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(receiver.frequency == nil)
            }
        }
        .padding()
        .frame(width: 380)
    }
}


/// Changes a contact in the log. Nothing is changed until Save.
struct EditLogEntry : View {
    @Environment(\.dismiss) private var dismiss
    private let entry : LogItem
    @State private var callsign : String
    @State private var timestamp : Date
    @State private var megahertz : String
    @State private var mode : RadioMode
    @State private var comment : String
    @State private var details : ContactFields

    init(entry: LogItem) {
        self.entry = entry
        _callsign = State(initialValue: entry.callsign)
        _timestamp = State(initialValue: entry.timestamp)
        _megahertz = State(initialValue: entry.frequency.megahertz)
        _mode = State(initialValue: entry.mode)
        _comment = State(initialValue: entry.comment)
        _details = State(initialValue: ContactFields(entry))
    }

    var body : some View {
        VStack(alignment: .leading) {
            Form {
                TextField("Callsign", text: $callsign)
                DatePicker("Time (UTC)", selection: $timestamp)
                    .environment(\.timeZone, .gmt)
                TextField("Frequency (MHz)", text: $megahertz)
                Picker("Mode", selection: $mode) {
                    ForEach(RadioMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                TextField("Comment", text: $comment, axis: .vertical)
                    .lineLimit(3...10)
                LabeledContent("Exchange") { ExchangeFields(details: $details) }
            }
            HStack {
                if frequency == nil {
                    Text("Give the frequency in MHz, such as 7.010")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(call.isEmpty || frequency == nil)
            }
        }
        .padding()
        .frame(width: 460)
    }

    private var call: String { callsign.trimmingCharacters(in: .whitespaces).uppercased() }

    /// In Hz. The text shows only tens of hertz, so if it was not touched the exact value is kept.
    private var frequency: Int64? {
        megahertz == entry.frequency.megahertz ? entry.frequency : Int64(megahertz: megahertz)
    }

    private func save() {
        guard let frequency else { return }
        let before = ContactFields(entry)
        // To be exported again then.
        if (entry.callsign, entry.timestamp, entry.frequency, entry.mode) != (call, timestamp, frequency, mode) { entry.exported = nil }
        details.store(in: entry)
        if ContactFields(entry) != before { entry.exported = nil }
        entry.callsign = call
        entry.timestamp = timestamp
        entry.frequency = frequency
        entry.band = Band.name(for: frequency)
        entry.mode = mode
        entry.comment = comment
        try? entry.modelContext?.save()
        dismiss()
    }
}

/// Asks for a comment before a station is logged.
struct NewLogEntry : View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State var callsign : String
    let frequency : Int64
    let mode : RadioMode
    let timestamp : Date
    @State var comment : String
    @State private var megahertz = ""
    @State private var details = ContactFields()
    @FocusState private var commentFocused: Bool
    var body: some View {
        VStack(alignment: .leading) {
            Text("\(timestamp.logTime) UTC  \(frequency == 0 ? "" : frequency.megahertz + " MHz  ")\(mode.rawValue)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            // Without a radio connected there is no telling.
            if frequency == 0 { TextField("Frequency in MHz, such as 146.520", text: $megahertz) }
            HStack {
                TextField("Callsign", text: $callsign)
                // Only on request: somebody else may be there.
                if call.isEmpty, let due {
                    Button(due.call) { callsign = due.call }
                        .help("\(due.call) is scheduled here now: \(due.title). CWnow has not heard its callsign.")
                }
            }
            TextField("Comment", text: $comment, axis: .vertical)
                .lineLimit(2...8)
                .focused($commentFocused)
            ExchangeFields(details: $details)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Log", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(call.isEmpty || usedFrequency == nil)
            }
        }
        .padding()
        .frame(width: 420)
        .onAppear {
            commentFocused = true
            details = ContactFields(text: comment)
        }
    }

    private var call: String { callsign.trimmingCharacters(in: .whitespaces).uppercased() }

    /// The station that should be here now, by the schedule.
    private var due: Event? {
        ScheduleStore.shared.events(on: frequency, at: timestamp).first { $0.isOneStation && CWDecoder.isCallsign($0.call) }
    }

    private var usedFrequency: Int64? { frequency == 0 ? Int64(megahertz: megahertz) : frequency }

    private func save() {
        guard let usedFrequency else { return }
        let entry = LogItem(timestamp: timestamp, callsign: call, frequency: usedFrequency,
                            mode: mode, comment: comment)
        details.store(in: entry)
        let receiver = CWReceiver.shared
        // Only if the radio is still there.
        if receiver.frequency == usedFrequency { entry.event = receiver.heardEvent ?? (receiver.event == .pota ? "POTA" : "") }
        modelContext.insert(entry)
        try? modelContext.save()
        CWReceiver.shared.contactLogged()
        dismiss()
    }
}


/// Whether the radio is connected, and what it is tuned to or what is wrong.
struct ConnectionStatus : View {
    var connection: CWReceiver.Connection
    var status: String
    var body : some View {
        HStack {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(title)
                .bold()
            Text(detail)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(detail)
            Spacer()
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius:6))
    }

    private var symbol: String {
        switch connection {
        case .searching: "magnifyingglass"
        case .connected: "checkmark.circle.fill"
        case .listening: "ear"
        case .ended: "stop.circle"
        case .disconnected: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch connection {
        case .searching: .gray
        case .connected, .listening: .green
        case .ended: .gray
        case .disconnected: .red
        }
    }

    private var title: String {
        switch connection {
        case .searching: CWReceiver.shared.listening == .radio ? "Looking for the \(CWReceiver.shared.choice.model.name)…" : "Starting…"
        case .connected: "Connected"
        case .listening: "Listening"
        case .ended: "Recording ended"
        case .disconnected: "Not connected"
        }
    }

    private var detail: String {
        switch connection {
        case .searching: ""
        case .connected: status
        case .listening(let name): "to \(name)  \(status)"
        case .ended(let name): name
        case .disconnected(let reason, let since):
            if case .recording = CWReceiver.shared.listening { reason } else {
                "since \(since.formatted(date: .omitted, time: .shortened)), still trying. \(reason)"
            }
        }
    }
}

/// Chooses the width of the radio's receive filter.
struct FilterWidth : View {
    @State private var receiver = CWReceiver.shared
    var body : some View {
        // Only for a radio that takes the command and has told its width, which it does in CW.
        if let filters = receiver.choice.model.cwFilters, let width = receiver.filterWidth {
            HStack {
                // None is marked if another width was chosen on the radio.
                Picker("Filter:", selection: Binding { width } set: { new in Task { await receiver.setFilterWidth(new) } }) {
                    Text("Wide").tag(filters.wide)
                    Text("Medium").tag(filters.medium)
                    Text("Narrow").tag(filters.narrow)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(receiver.isSending)
                Text("\(width) Hz")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let error = receiver.filterError {
                    Text("Not changed: \(error)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Spacer()
            }
            .padding(.horizontal, 4)
            .help("Changes the filter in the radio. Wide to look for stations, Narrow for a weak one, tuned to your usual tone.")
        }
    }
}

/// What the schedule says is on this frequency now. Who is heard may be somebody else.
struct ScheduledHere : View {
    @State private var receiver = CWReceiver.shared
    @State private var store = ScheduleStore.shared
    var body : some View {
        // Every minute, as it starts and ends.
        TimelineView(.everyMinute) { timeline in
            let now = max(timeline.date, .now)
            ForEach(receiver.frequency.map { store.events(on: $0, at: now) } ?? []) { event in
                HStack {
                    Image(systemName: "calendar")
                    Text("Scheduled here now:")
                    Text(([event.call + " " + event.title, event.speed].compactMap(\.self)
                          + ["until " + event.end.formatted(date: .omitted, time: .shortened)]).joined(separator: ", "))
                        .bold()
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .help("From the schedule in the CW Sched tab. The callsign in a row below appears once the station has sent it.")
            }
        }
        .onAppear { store.loadSaved() }
    }
}

/// The app's main actions, above the list of frequencies.
struct ButtonBar : View {
    let addItem: () -> Void
    @State private var receiver = CWReceiver.shared
    var body : some View {
        HStack(spacing: 14) {
            Button("Add Frequency", systemImage: "plus", action: addItem)
                .help("Add an entry with the radio's frequency and mode and the TX messages.")
                .disabled(receiver.frequency == nil)
            ListeningMenu()
            SpeechMenu()
            Button("Check My Radio", systemImage: "stethoscope") { receiver.isCheckingRadio = true }
                .help("Ask the radio what it is and how it is set")
            Spacer()
            SettingsLink { Label("Settings", systemImage: "gearshape") }
                .help("Settings: choose the radio, your details and more")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .imageScale(.large)
    }
}

/// Chooses between the radio, an audio input such as the microphone, and a recording.
struct ListeningMenu : View {
    @State private var receiver = CWReceiver.shared
    @State private var inputs: [(uid: String, name: String)] = []
    var body : some View {
        Menu {
            Section("Listen to") {
                choice("Radio (\(receiver.choice.model.name))", .radio)
                ForEach(inputs, id: \.uid) { choice($0.name, .input($0.uid)) }
            }
            if case .recording(let url) = receiver.listening {
                Button("Play \(url.lastPathComponent) Again") { listen(to: .recording(url)) }
            }
            Button("Open a Recording…", action: open)
            Divider()
            Button("Send Poor Copy…") { receiver.isSendingSession = true }
        } label: {
            Image(systemName: "ear")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Listen to the radio, a microphone or other audio input, or a recording")
        .accessibilityLabel("Listen to")
        // Again after plugging something in.
        .onHover { if $0 { look() } }
        .onAppear(perform: look)
    }

    private func choice(_ name: String, _ listening: CWReceiver.Listening) -> some View {
        Toggle(name, isOn: Binding { receiver.listening == listening } set: { _ in
            if receiver.listening != listening { listen(to: listening) }
        })
    }

    private func look() { inputs = FTX1Device.audioInputs() }

    private func listen(to listening: CWReceiver.Listening) {
        Task { await receiver.change(listeningTo: listening) }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose a recording of Morse code. It is played aloud while CWnow reads it."
        if panel.runModal() == .OK, let url = panel.url { listen(to: .recording(url)) }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Item.self, LogItem.self], inMemory: true)
}
