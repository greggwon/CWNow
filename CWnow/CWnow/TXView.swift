//
//  TXView.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData
import MorseKit

struct TXView : View {
    @Environment(\.modelContext) private var modelContext
    @State private var receiver = CWReceiver.shared
    @Binding var cntr : String
    @State private var sending: String = ""
    @State private var sendMode : Bool = false
    /// What is in the box waits for Return even in Space mode, because it was pasted or could not be sent.
    @State private var needsReturn = false
    var body: some View {
        VStack {
            HStack(alignment:.top) {
                Picker("CW Event:", selection: $receiver.event) {
                    Text("None").tag(CWEvent.none)
                    Text("QSO").tag(CWEvent.qso)
                    Text("CQ SST").tag(CWEvent.sst)
                    Text("CQ MST").tag(CWEvent.mst)
                    Text("CW CWT").tag(CWEvent.cwt)
                    Text("NAQP").tag(CWEvent.naqp)
                    Text("RAC").tag(CWEvent.rac)
                    Text("WPX").tag(CWEvent.wpx)
                    Text("CQWW").tag(CWEvent.cqww)
                    Text("CQ TEST").tag(CWEvent.test)
                    Text("CQ POTA").tag(CWEvent.pota)
                }.padding(4)
                EventView(forEvent: receiver.event, settings : { num, prompt in
                    receiver.setEventPrompt(num, prompt)
                })
                if let heard = receiver.heardEvent, CWEvent.eventType(which: heard) != receiver.event {
                    Text("Heard \(heard)")
                        .foregroundStyle(.orange)
                    Button("Use") { receiver.event = CWEvent.eventType(which: heard) }
                        .help("Chooses this event. Your messages stay as they are until you press Set TX Prompts.")
                }
            }.padding(4)
                .frame(maxWidth: .infinity)
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(.blue, lineWidth: 1)
                }

            HStack {
                Picker("TX Cnt:", selection: $receiver.messageCount) {
                    ForEach(1...CWReceiver.mostMessages, id: \.self) { idx in
                        Text("\(idx)").tag(idx)
                    }
                }
                ConnectionStatus(connection: receiver.connection, status: receiver.status)
                Button("Store") {
                    withAnimation { Item.requestStore(from: receiver, in: modelContext) }
                }
                .help("Add an entry to the sidebar with the radio's frequency and mode and these messages.")
                .disabled(receiver.frequency == nil)
                Menu("Add Message") {
                    ForEach(MessageFields.exchanges, id: \.name) { exchange in
                        Button(exchange.name) { receiver.addMessage(exchange.text) }
                    }
                }
                .fixedSize()
                .help("Puts a usual message in the first empty row.")
                .disabled(!receiver.hasRoomForMessage)
                Picker("Max wpm:", selection: $receiver.maxSpeed) {
                    Text("5wpm").tag(5)
                    Text("8wpm").tag(8)
                    Text("10wpm").tag(10)
                    Text("12wpm").tag(12)
                    Text("15wpm").tag(15)
                    Text("18wpm").tag(18)
                    Text("20wpm").tag(20)
                    Text("22wpm").tag(22)
                    Text("25wpm").tag(25)
                    Text("30wpm").tag(30)
                    Text("35wpm").tag(35)
                    Text("40wpm").tag(40)
                }
                Toggle("Wait for turn", isOn: $receiver.waitsForTurn)
                    .help("Send waits until the station you are receiving stops, for up to 15 seconds. Press again to cancel. Turn this off to send at once.")
                HStack {
                    Text("QSO#")
                    Button {
                        cntr = "\((Int(cntr) ?? 0) - 1)";
                    } label: {
                        Label("", systemImage: "arrow.down")
                    }
                    .disabled((Int(cntr) ?? 0) <= 1)
                    TextField("<num>",text: $cntr)
                        .frame(width: 50)
                    Button {
                        cntr = "\((Int(cntr) ?? 0) + 1)";
                    } label: {
                        Label("", systemImage: "arrow.up")
                    }
                }.padding(2)
                    .help("The number sent for <num> in a message. With <+num> it goes up by one once the message is sent.")
                    .overlay {
                        RoundedRectangle(cornerRadius:4)
                            .stroke(.secondary, lineWidth: 1)
                    }
            }
            HStack {
                Text("Type to Send:")
                TextEditor(text: $sending).frame(maxWidth:.infinity)
                    .autocorrectionDisabled()
                    .padding(2)
                    .border(.primary, width: 1)
                    .onKeyPress(.escape) {
                        stopTyped()
                        return .handled
                    }
                    .help("Words are sent as you type them, without waiting for a turn, and leave the box as they go. What is still in it can be changed. Pasted text waits for Return. Esc stops and empties the box.")
                if needsReturn && !sending.isEmpty {
                    Text("Return to send")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if receiver.isSending {
                    Button("Stop") { stopTyped() }
                } else if let error = receiver.sendError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .help(error)
                }
                Picker("On ", selection: $sendMode) {
                    Text("Space").tag(false)
                    Text("Return").tag(true)
                }
                .fixedSize()
                .help("When words are sent: each one at the space after it, or all of them at Return.")
            }
            .padding(4)
            .frame(maxHeight: 32)
            .onChange(of: sending ) { old, new in
                typed(old, new)
            }
            .onChange(of: receiver.isSending || receiver.isWaiting) { _, isBusy in
                guard !isBusy else { return }
                // After a failure or Stop, nothing more goes out until Return is pressed.
                if receiver.sendError != nil { holdTyped() } else { sendTyped() }
            }
            ForEach(0..<receiver.messageCount, id: \.self ) { rx in
                TXEntry(entry:rx+1)
            }
        }
    }

    // MARK: Type to send

    /// How much of the box is ready: up to the last Return, or in Space mode the last space.
    private var ready: Substring? {
        let isEnd: (Character) -> Bool = sendMode || needsReturn ? \.isNewline : \.isWhitespace
        guard let end = sending.lastIndex(where: isEnd) else { return nil }
        let words = sending[...end]
        return words.contains { !$0.isWhitespace } ? words : nil
    }

    private func typed(_ old: String, _ new: String) {
        guard !new.isEmpty else {
            needsReturn = false
            return
        }
        // Whatever comes in several words at once was not typed.
        let start = zip(old, new).prefix { $0 == $1 }.count
        let rest = zip(old.dropFirst(start).reversed(), new.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        let added = new.dropFirst(start).dropLast(rest)
        if added.count > 3, added.contains(where: \.isWhitespace) {
            holdTyped()
        } else {
            sendTyped()
        }
    }

    private func sendTyped() {
        guard ready != nil, !receiver.isSending, !receiver.isWaiting else { return }
        guard receiver.isConnected else { return holdTyped() }
        Task { await receiver.sendTyped(next: takeReady) }
    }

    /// Takes the words that are ready out of the box.
    private func takeReady() -> String? {
        guard let words = ready else { return nil }
        let text = String(words)
        sending.removeFirst(text.count)
        needsReturn = false
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keeps what is in the box from being sent until Return is pressed.
    private func holdTyped() {
        guard !sending.isEmpty else { return }
        needsReturn = true
        // Only a Return pressed from now on counts.
        let line = sending.split(whereSeparator: \.isNewline).joined(separator: " ")
        if line != sending { sending = line }
    }

    private func stopTyped() {
        sending = ""
        receiver.stopSending()
    }
}
