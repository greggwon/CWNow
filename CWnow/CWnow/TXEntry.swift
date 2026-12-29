//
//  TXEntry.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData

struct TXEntry : View {
    let entry : Int
    @State private var receiver = CWReceiver.shared
    private var toSend: String {
        get { receiver.messages[entry-1] }
        nonmutating set { receiver.messages[entry-1] = newValue }
    }
    @State var sending = false
    var body : some View {
        HStack {
            Text("\(entry):")
                .frame(alignment: .top)
            TextEditor(text:$receiver.messages[entry-1])
                .frame(maxWidth: .infinity)
                .padding(2)
                .border(.primary, width:1)
                .disabled(sending && receiver.isWaiting) // What is shown is what will be sent.
                .help("<call> stands for the callsign of the station you answer, and <rst> for a report on its last over. <num> is the number in the QSO# box, and <+num> also counts it up once sent. <lastnum> is the number sent last, for a repeat. <time> is the hour, such as 15UTC. <mycall>, <name>, <qth>, <rig>, <antenna>, <powerout>, <state> and <zone> are yours, from Settings.")
            if let values = receiver.fieldValues(in: toSend) {
                Text(values.text)
                    .font(.caption)
                    .bold()
                    .foregroundStyle(values.isComplete ? .green : .orange)
                    .help("Will be sent: \(receiver.filled(toSend))\nTo answer another station, click the number of its row.")
            }
            Text("\(receiver.sendSpeed(for: receiver.filled(toSend))) WPM")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help("CQ is sent at the max speed. Anything else is sent at the speed of the station whose callsign is in the message, or else of the one heard last, up to the max speed.")
            Button {
                if receiver.isSending || receiver.isWaiting {
                    receiver.stopSending()
                } else {
                    let message = toSend
                    sending = true
                    Task {
                        // Keep the text if it was not all sent, or was edited meanwhile.
                        if await receiver.send(message), toSend == message {
                            if(receiver.clearsAfterSending[entry-1]) {
                                toSend = ""
                            }
                        }
                        sending = false
                    }
                }
            } label: {
                Text(receiver.isSending ? "Stop" : receiver.isWaiting ? "Cancel" : "Send")
            }
            .disabled(!receiver.isSending && !receiver.isWaiting && (!receiver.isConnected
                                              || toSend.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            Toggle(isOn: $receiver.clearsAfterSending[entry-1]) {
                Text("Clear After TX")
            }
            Button("CLR") {
                receiver.messages[entry-1] = ""
            }
        }
        .padding(4)
        .frame(maxHeight:25)
        .background(sending ? receiver.isWaiting ? .orange : .red : .clear)
        .overlay {
            RoundedRectangle(cornerRadius:6)
                .stroke(.primary, lineWidth:1)
        }
    }
}
