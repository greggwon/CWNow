//
//  Receiver.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData
import MorseKit

/// One station in a pile-up.
struct Receiver : View {
    var num : String
    var station: CWReceiver.Slot
    @State private var draft: Draft?

    /// The station as it was when clicked. The row may change while the comment is typed.
    private struct Draft: Identifiable {
        let id = UUID()
        let callsign: String
        let frequency: Int64
        let mode: RadioMode
        let comment: String
        let timestamp = Date()
    }

    var body : some View {
        HStack {
            Text(num)
            Button {
                let receiver = CWReceiver.shared
                draft = Draft(callsign: call.isEmpty ? receiver.lastAddressed ?? "" : call, frequency: receiver.frequency ?? 0,
                              mode: receiver.mode.flatMap { RadioMode($0) } ?? .CWU,
                              comment: receiver.contactText(with: station.heard))
            } label: {
                Text(call.isEmpty && !recv.isEmpty ? "Log…" : call)
                    .fontWeight(call.isEmpty ? .regular : .bold)
                    .frame(width: 90, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(call.isEmpty && recv.isEmpty)
            .help(call.isEmpty ? "Log this station. No callsign was recognised, so check or type it." : "Log \(call)")
            .popover(item: $draft) { draft in
                NewLogEntry(callsign: draft.callsign, frequency: draft.frequency,
                            mode: draft.mode, timestamp: draft.timestamp, comment: draft.comment)
            }
            Text(tone)
                .font(.caption)
                .monospacedDigit()
                .frame(width: 100, alignment: .leading)
            // Truncating at the head keeps the newest text in view.
            Text(recv)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .truncationMode(.head)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
                .border(.secondary, width:0.5)
            Button("CLR") {
                CWReceiver.shared.clear(station)
            }
        }
        .foregroundStyle(station.heard?.isHeard == true ? .primary : .secondary)
    }

    private var call: String { station.heard?.callsign ?? "" }

    private var recv: String {
        station.line
    }

    private var tone: String {
        guard let station = station.heard else { return "" }
        let speed = station.wordsPerMinute.map { "  \(Int($0.rounded())) WPM" } ?? ""
        return "\(Int(station.toneFrequency)) Hz\(speed)"
    }
}
