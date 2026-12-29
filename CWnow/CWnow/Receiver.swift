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
    /// Shows for a moment that the text was copied.
    @State private var isCopied = false
    /// Every dit, dah and space is even, as from a computer.
    private var machineSending: Bool { station.heard?.keying == .computer }
    /// Every dit and dah is even, but the spaces are the operator's own.
    private var paddle: Bool { station.heard?.keying == .paddle }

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
        HStack( spacing: 3 ) {
            Group {
                if( machineSending ) {
                    Label("", systemImage: "keyboard")
                        .help("Sounds like a computer: the dits, dahs and spaces are all even")
                } else if( paddle ){
                    Label("", systemImage: "computermouse")
                        .help("Sounds like a paddle: the dits and dahs are even, the spaces are not")
                } else {
                    Label("", systemImage: "magicmouse")
                        .help("Sounds like a straight key or bug: the dahs vary")
                }
            }
            .opacity(station.heard?.keying == nil ? 0 : 1) // Not enough heard to tell.
            .padding(.leading, 4)
            .frame(width: 20)
            Button {
                CWReceiver.shared.pick(station)
            } label: {
                Text(num)
                    .foregroundStyle(isAnswered ? AnyShapeStyle(.green) : AnyShapeStyle(.foreground))
                    .fontWeight(isAnswered ? .bold : .regular)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(station.heard == nil)
            .help("Green: <call> and <rst> stand for this station. Click to pick it, and again to go back to whoever sent last.")
            Button {
                let receiver = CWReceiver.shared
                draft = Draft(callsign: call.isEmpty ? likelyCall ?? receiver.lastAddressed ?? "" : call, frequency: receiver.frequency ?? 0,
                              mode: receiver.mode.flatMap { RadioMode($0) } ?? .CWU,
                              comment: receiver.contactText(with: station.heard))
            } label: {
                Text(call.isEmpty && !recv.isEmpty ? likelyCall.map { $0 + "(?)" } ?? "Log…" : call)
                    .fontWeight(call.isEmpty ? .regular : .bold)
                    .frame(width: 90, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(call.isEmpty && recv.isEmpty)
            .help(call.isEmpty ? likelyCall != nil ? "Log this station. It has not signed clearly, so check the callsign." : "Log this station. No callsign was recognised, so check or type it." : "Log \(call)")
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
                // Not selectable: a selection would stay, and grow as more is received.
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
                .border(.secondary, width:0.5)
            Button {
                copy()
            } label: {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .frame(width: 14)
            }
            .disabled(recv.isEmpty)
            .help("Copy everything received from this station, including what does not fit here")
            .accessibilityLabel("Copy")
            Button("CLR") {
                clear()
            }
        }
        .foregroundStyle(station.heard?.isHeard == true ? .primary : .secondary)
    }
    
    public func clear() {
        CWReceiver.shared.clear(station)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(recv, forType: .string) else { return }
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }

    private var call: String { station.heard?.callsign ?? "" }

    /// Whether `<call>` in a message stands for this station.
    private var isAnswered: Bool { CWReceiver.shared.answering?.num == station.num }

    /// Who it may be, if it has not signed: the one that the other station on its tone calls.
    private var likelyCall: String? { station.heard?.likelyCallsign }

    private var recv: String {
        station.line
    }

    private var tone: String {
        guard let station = station.heard else { return "" }
        let speed = station.wordsPerMinute.map { "  \(Int($0.rounded())) WPM" } ?? ""
        return "\(Int(station.toneFrequency)) Hz\(speed)"
    }
}

/// Sample stations, one for each way that a row can look.
private func sampleRows() -> [StationBoard.Slot] {
    var board = StationBoard(count: 6)
    board.update([
        PileupDecoder.Station(id: 1, toneFrequency: 548, wordsPerMinute: 23, keying: .computer,
                              text: "CQ DE N9XTA N9XTA K\n", isHeard: true),
        PileupDecoder.Station(id: 2, toneFrequency: 652, wordsPerMinute: 33, keying: .paddle,
                              text: "K5XYZ DE W7XRF GM = RIG HR IS OLD BUT WORKS FB = HW CPY? K5XYZ DE W7XRF K\n",
                              isHeard: true, sender: "W7XRF"),
        // Has not signed, but the one above calls it.
        PileupDecoder.Station(id: 3, toneFrequency: 648, wordsPerMinute: 39, keying: .hand,
                              text: "R R GM TOM = UR 5NN HR", isHeard: true, likelyCallsign: "K5XYZ"),
        // Gone, and neither its callsign nor its kind of key is known.
        PileupDecoder.Station(id: 4, toneFrequency: 701, wordsPerMinute: 18, text: "TNX FER CALL = WX HR IS cld\n",
                              isHeard: false),
        // More than fits.
        PileupDecoder.Station(id: 5, toneFrequency: 730, wordsPerMinute: 21, keying: .paddle,
                              text: "DE K5ABX " + String(repeating: "THE BAND IS OPEN TO THE EAST TODAY = ", count: 12),
                              isHeard: true, sender: "K5ABX"),
    ])
    return board.slots
}

#Preview {
    VStack(spacing: 3) {
        ForEach(sampleRows()) { r in
            Receiver(num: "\(r.num + 1).", station: r)
                .padding(2)
                .border(.primary, width: 1)
        }
    }
    .padding()
    .frame(width: 800)
}
