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

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Item.frequency) private var items: [Item]
    @State private var receiver = CWReceiver.shared

    var body: some View {
        NavigationViewWrapper {
            List {
                ForEach(items) { item in
                    FrequencyRow(item: item)
                }
                .onDelete(perform: deleteItems)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .toolbar {
                ToolbarItem {
                    Button(action: addItem) {
                        Label("Add Frequency", systemImage: "plus")
                    }
                    .help("Add an entry with the radio's frequency and mode and the TX messages.")
                    .disabled(receiver.frequency == nil)
                }
            }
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

    var body: some View {
        NavigationSplitView {
            content()
        } detail: {
            TabView {
                VStack(alignment: .leading, spacing:4) {
                    TXView(cntr: $receiver.contactNumber)
                        .padding(6)
                        .background(Gradient(colors: [.red.opacity(0.2),.blue.opacity(0.05)]))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(.primary, lineWidth: 1)
                        }
                    HStack {
                        DecoderView(recvSelection: $recvSelection)
                            .padding(6)
                            .cornerRadius(6)
                            .background(Gradient(colors: [.blue.opacity(0.3), .green.opacity(0.15)]))
                            .cornerRadius(6)
                        QRZInfo(station: $lastTXStation)
                            .onChange(of: receiver.answeringCall, initial: true) { _, call in
                                // Stays until somebody else is heard.
                                if let call { lastTXStation = call }
                            }
                            .onChange(of: receiver.lastCalled) { _, called in
                                // Also one whose callsign was typed because it was not recognised.
                                if let called { lastTXStation = called.call }
                            }
                    }
                    LastContactView(lastTXStation: $lastTXStation)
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

    init(entry: LogItem) {
        self.entry = entry
        _callsign = State(initialValue: entry.callsign)
        _timestamp = State(initialValue: entry.timestamp)
        _megahertz = State(initialValue: entry.frequency.megahertz)
        _mode = State(initialValue: entry.mode)
        _comment = State(initialValue: entry.comment)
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
    @FocusState private var commentFocused: Bool
    var body: some View {
        VStack(alignment: .leading) {
            Text("\(timestamp.logTime) UTC  \(frequency.megahertz) MHz  \(mode.rawValue)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            TextField("Callsign", text: $callsign)
            TextField("Comment", text: $comment, axis: .vertical)
                .lineLimit(2...8)
                .focused($commentFocused)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Log", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(call.isEmpty)
            }
        }
        .padding()
        .frame(width: 420)
        .onAppear { commentFocused = true }
    }

    private var call: String { callsign.trimmingCharacters(in: .whitespaces).uppercased() }

    private func save() {
        modelContext.insert(LogItem(timestamp: timestamp, callsign: call, frequency: frequency,
                                    mode: mode, comment: comment))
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
            SettingsLink { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Choose the radio")
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius:6))
    }

    private var symbol: String {
        switch connection {
        case .searching: "magnifyingglass"
        case .connected: "checkmark.circle.fill"
        case .disconnected: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch connection {
        case .searching: .gray
        case .connected: .green
        case .disconnected: .red
        }
    }

    private var title: String {
        switch connection {
        case .searching: "Looking for the \(CWReceiver.shared.choice.model.name)…"
        case .connected: "Connected"
        case .disconnected: "Not connected"
        }
    }

    private var detail: String {
        switch connection {
        case .searching: ""
        case .connected: status
        case .disconnected(let reason, let since):
            "since \(since.formatted(date: .omitted, time: .shortened)), still trying. \(reason)"
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Item.self, LogItem.self], inMemory: true)
}
