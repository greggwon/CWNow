//
//  TXView.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData

struct TXView : View {
    @Environment(\.modelContext) private var modelContext
    @State private var receiver = CWReceiver.shared
    var body: some View {
        VStack {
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
            }
            ForEach(0..<receiver.messageCount, id: \.self ) { rx in
                TXEntry(entry:rx+1)
            }
        }
    }
}
