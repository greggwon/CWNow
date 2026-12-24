//
//  LogEntry.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData

struct LogEntry : View {
    @Bindable var entry : LogItem
    @State private var isEditing = false
    var body: some View {
        HStack {
            Text(entry.timestamp.logTime)
                .frame(width:120, alignment: .leading)
            Text(entry.callsign)
                .bold()
                .frame(width:100, alignment: .leading)
            Text(entry.frequency.megahertz)
                .frame(width:80, alignment: .trailing)
            Text(entry.mode.rawValue)
                .frame(width:60, alignment: .leading)
            TextField("Comment", text: $entry.comment, prompt: Text("Comment").foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .frame(maxWidth:.infinity)
            Button("Edit", systemImage: "pencil") { isEditing = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Edit this contact")
        }
        .monospacedDigit()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { isEditing = true }
        .contextMenu {
            Button("Edit…") { isEditing = true }
            Button("Delete", role: .destructive) { entry.modelContext?.delete(entry) }
        }
        .sheet(isPresented: $isEditing) { EditLogEntry(entry: entry) }
    }
}
