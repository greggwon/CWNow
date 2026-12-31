//
//  DecoderView.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import MorseKit
import SwiftUI
import SwiftData

struct DecoderView : View {
    @State private var receiver = CWReceiver.shared
    @Binding var recvSelection: TextSelection?
    /// The callsign that is selected in the text, if it is one.
    @Binding var selectedCall: String?
    /// Shows for a moment that the text was copied.
    @State private var isCopied = false

    /// Whether any text is selected, rather than only the insertion point placed.
    private var hasSelection: Bool {
        switch recvSelection?.indices {
        case .selection(let range): !range.isEmpty
        case .multiSelection(let ranges): !ranges.isEmpty
        default: false
        }
    }

    private func findCall() -> String? {
        guard case .selection(let range) = recvSelection?.indices else { return nil }
        return CWDecoder.callsign(selected: range, in: receiver.text)
    }

    var body : some View {
        HStack(alignment: .top) {
            VStack(spacing: 10) {
                Text("Decoded:")
                Button("Clear") {
                    receiver.clearAll()
                }
                .help("Clears the decoded text, every station's row and the QRZ details.")
                Button(isCopied ? "Copied" : "Copy") {
                    copy()
                }
                .disabled(receiver.text.isEmpty)
                .help("Copies all of the decoded text.")
            }
            VStack(spacing: 4) {
                TextEditor(text:$receiver.text, selection:$recvSelection)
                    .onChange(of: receiver.text) {
                        // That would drop what is selected, before it can be copied.
                        guard !hasSelection else { return }
                        // Moving the insertion point keeps the newest text in view.
                        recvSelection = TextSelection(insertionPoint: receiver.text.endIndex)
                    }
                    .task(id: recvSelection) {
                        // Not while it is still being dragged. A new selection cancels this.
                        if hasSelection { try? await Task.sleep(for: .milliseconds(300)) }
                        guard !Task.isCancelled else { return }
                        selectedCall = findCall()
                    }
                    .help("Select a callsign to look it up on QRZ.")
                    .frame(maxWidth:.infinity, maxHeight: .infinity)
                    .padding(4)
                    .lineLimit(5)
                    .frame(height:200)
                    .border(.primary, width:1)
            }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(receiver.text, forType: .string) else { return }
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }
}
