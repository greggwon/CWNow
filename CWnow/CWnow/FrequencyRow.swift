//
//  FrequencyRow.swift
//  CWnow
//
//  Created by gregg on 12/24/26.
//

import SwiftUI
import SwiftData

/// A kept frequency. Clicking it tunes the radio there and puts back its messages.
/// Its comment serves as its name.
struct FrequencyRow : View {
    @Bindable var item : Item
    @State private var receiver = CWReceiver.shared
    @State private var isNaming = false
    @FocusState private var nameFocused: Bool
    var body: some View {
        HStack {
            if isNaming {
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Name", text: $item.comment, prompt: Text("Name, such as CWT"))
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                        .onSubmit(finishNaming)
                        .onExitCommand(perform: finishNaming)
                        .onAppear { nameFocused = true }
                        .onChange(of: nameFocused) { if !nameFocused { finishNaming() } }
                    details
                }
            } else {
                Button(action: activate) {
                    VStack(alignment: .leading, spacing: 2) {
                        if !item.comment.isEmpty {
                            Text(item.comment)
                                .fontWeight(isTuned ? .bold : .medium)
                                .lineLimit(1)
                        }
                        details
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!receiver.isConnected || receiver.isSending || item.frequency == 0)
                .help(item.messages.joined(separator: "\n"))
                Button { isNaming = true } label: {
                    Image(systemName: "pencil")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Rename")
            }
        }
        .padding(4)
        .cornerRadius(6)
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(.primary, lineWidth:1)
        }
        .background(Gradient(colors:[.white.opacity(0.8), .gray.opacity(0.6)]))
        .cornerRadius(6)
        .contextMenu {
            Button("Rename") { isNaming = true }
            Button("Update to Current Setup") {
                receiver.checkMode {
                    item.update(from: receiver)
                    receiver.activeItem = item.persistentModelID
                }
            }
            .disabled(receiver.frequency == nil)
            Button("Delete", role: .destructive) { item.modelContext?.delete(item) }
        }
    }

    private var details: some View {
        HStack {
            Text(item.frequency.megahertz)
                .monospacedDigit()
                .fontWeight(isTuned ? .bold : .regular)
            Text(item.mode.rawValue)
                .foregroundStyle(.secondary)
            Spacer()
            Text(item.band)
                .foregroundStyle(.secondary)
        }
        .font(item.comment.isEmpty && !isNaming ? .body : .caption)
    }

    /// Entries may share a frequency, so only the one in use counts.
    private var isTuned: Bool {
        receiver.frequency == item.frequency && receiver.activeItem == item.persistentModelID
    }

    private func activate() {
        Task {
            await receiver.tune(to: item.frequency, mode: item.mode.radio)
            if receiver.frequency == item.frequency {
                receiver.activeItem = item.persistentModelID
                receiver.recall(item.messages, clearing: item.clearsAfterSending)
            }
        }
    }

    private func finishNaming() {
        isNaming = false
        try? item.modelContext?.save()
    }
}
