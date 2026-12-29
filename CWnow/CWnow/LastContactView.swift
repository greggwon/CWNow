//
//  LastContactView.swift
//  CWnow
//
//  Created by gregg on 12/27/26.
//

import SwiftUI
import SwiftData

struct LastContactView : View {
    @Binding var lastTXStation : String
    @Query(sort:\LogItem.timestamp, order:.reverse) var logs : [LogItem]
    /// The latest contact with that station. Worked out anew when the station or the log changes.
    private var log : LogItem? {
        logs.first { $0.callsign.uppercased() == lastTXStation.uppercased() }
    }
    var body : some View {
        HStack {
            Text("Last QSO: ")
            if let l = log {
                // Goes on counting while it is shown.
                TimelineView(.everyMinute) { _ in
                    Text(l.timestamp.elapsedOrDate())
                }
                .help("\(l.timestamp.logTime) UTC")
                Text(lastTXStation)
            } else {
                Text(lastTXStation.isEmpty ? "none..." : "none with \(lastTXStation)")
            }
        }.foregroundColor( log != nil ? .accentColor : .primary )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(log != nil ? .quaternary : .primary, lineWidth: log != nil ? 2 : 1)
            }
            .font( log != nil ? .title : .title3)
    }
}

extension Date {
    /// The time since then, such as `2d 3h ago`, for a week: about as long as a contest or event lasts.
    /// After that the date and time in UTC, as in the log.
    func elapsedOrDate(now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(self) / 60)
        guard minutes < 7 * 24 * 60, minutes > -5 else { return logTime + " UTC" } // The time in a log entry can be edited.
        let (days, hours) = (minutes / 1440, minutes / 60 % 24)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        return days > 0 ? "\(days)d \(hours)h ago" : "\(hours)h \(minutes % 60)m ago"
    }
}
