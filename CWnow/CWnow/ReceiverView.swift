//
//  ReceiverView.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData
import MorseKit

import Foundation
import FTX1Kit
import Observation
import Synchronization


struct ReceiverView : View {
    @State private var receiver = CWReceiver.shared
    var body : some View {
        VStack {
            ScrollView {
                if let reply = receiver.receivedSinceSending {
                    HStack(alignment: .firstTextBaseline) {
                        Text("RX since TX:")
                        Text(reply.isEmpty ? "nothing yet" : reply)
                            .foregroundStyle(reply.isEmpty ? .secondary : .primary)
                            .lineLimit(2)
                            .cornerRadius(6)
                            .minimumScaleFactor(0.7)
                            .truncationMode(.head)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .help("What has been received since you last sent. It goes in the comment when you log the contact.")
                    .padding(6)
                    .cornerRadius(6)
                    .background(Gradient(colors: [.green.opacity(0.3), .green.opacity(0.25)]))
                    .cornerRadius(6)
                    
                }
                VStack(spacing:3) {
                    ForEach( receiver.stations ) { r in
                        Receiver(num: "\(r.num+1).", station: r)
                            .padding(2)
                            .border(.primary, width:1)
                    }
                }                   .padding(4)
                    .background(Gradient(colors: [.green.opacity(0.2),
//                        .green.opacity(0.25),
//                        .green.opacity(0.25),
//                        .green.opacity(0.15),
//                        .green.opacity(0.10),
                        .green.opacity(0.15)]))
                    .overlay {
                        RoundedRectangle(cornerRadius:6)
                            .stroke(.primary, lineWidth:1)
                    }
            }
            .padding(4)
            .overlay {
                RoundedRectangle(cornerRadius:6)
                    .stroke(.primary, lineWidth:1)
            }
        }
    }
}
