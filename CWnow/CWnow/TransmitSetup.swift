//
//  TransmitSetup.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData
import MorseKit
import FTX1Kit

/// What was found when the radio's settings were checked before the first message.
struct TransmitSetup : View {
    var audit : TransmitAudit

    var body : some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Radio set up for CW" + (audit.watts.map { ", \($0) W" } ?? "") + ": "
                 + (audit.corrected.isEmpty ? "all settings were right" : audit.corrected.joined(separator: ", ")))
                .foregroundStyle(.secondary)
            ForEach(audit.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .font(.caption)
    }
}

