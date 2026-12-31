//
//  LogView.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData

struct LogView : View {
    @Query(sort: \LogItem.timestamp, order: .reverse) private var allLogs: [LogItem]
    var body : some View {
        VStack {
            HStack {
                Text("Logs (times in UTC)")
                ExportLog(logs: allLogs)
            }
            // A List scrolls by itself. Inside a ScrollView it would have no height.
            List(allLogs) { log in
                LogEntry(entry:log)
            }
            .overlay {
                if allLogs.isEmpty {
                    Text("Click a callsign on the QSOs tab to log it.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
