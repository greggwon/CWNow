//
//  DecoderView.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData

struct DecoderView : View {
    @State private var receiver = CWReceiver.shared
    @Binding var recvSelection: TextSelection?
    var body : some View {
        HStack(alignment: .top) {
            VStack(spacing: 10) {
                Text("Decoded:")
                Button("Clear") {
                    receiver.text = ""
                }
            }
            VStack(spacing: 4) {
                TextEditor(text:$receiver.text, selection:$recvSelection)
                    .onChange(of: receiver.text) {
                        // Moving the insertion point keeps the newest text in view.
                        recvSelection = TextSelection(insertionPoint: receiver.text.endIndex)
                    }
                    .frame(maxWidth:.infinity, maxHeight: .infinity)
                    .padding(4)
                    .lineLimit(5)
                    .frame(height:200)
                    .border(.primary, width:1)
            }
        }
    }
}
