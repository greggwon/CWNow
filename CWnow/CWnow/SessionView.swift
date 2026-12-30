//
//  SessionView.swift
//  CWnow
//

import AppKit
import FTX1Kit
import SwiftUI
import UniformTypeIdentifiers

/// Makes a file of the last minutes, for finding out why they were copied poorly.
struct SendSession : View {
    @Environment(\.dismiss) private var dismiss
    @State private var receiver = CWReceiver.shared
    @State private var minutes = 5.0
    @State private var note = ""
    @State private var problem: String?
    @State private var isBusy = false
    var body : some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Send Poor Copy")
                .font(.title2)
                .bold()
            Text("Beginners' uneven sending is just what CWnow needs to learn from. This makes one file of what you just heard, so that the decoder can be improved.")
                .fixedSize(horizontal: false, vertical: true)
            Picker("Include the last", selection: $minutes) {
                Text("2 minutes").tag(2.0)
                Text("5 minutes").tag(5.0)
                Text("10 minutes").tag(10.0)
            }
            .fixedSize()
            Text("What was wrong? If you know what was really sent, write it here:")
            TextEditor(text: $note)
                .frame(height: 70)
                .border(.secondary, width: 0.5)
            Text(contents)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save…") { make(then: save) }
                Button("Email…") { make(then: email) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(NSSharingService(named: .composeEmail) == nil)
            }
            .disabled(isBusy)
        }
        .padding()
        .frame(width: 480)
    }

    private var contents: String {
        var text = "The file holds the audio, what CWnow read and sent in that time, your note above, the radio or input used, and the versions of CWnow and macOS. Callsigns and names that were sent are part of it."
        if case .input = receiver.listening { text += " It also holds anything else the audio input picked up, such as people talking." }
        return text + " Nothing is sent until you send the email yourself."
    }

    private func make(then use: @escaping (URL) throws -> Void) {
        isBusy = true
        problem = nil
        Task {
            defer { isBusy = false }
            do { try use(try await receiver.session(minutes: minutes, note: note)) } catch { problem = error.localizedDescription }
        }
    }

    private func save(_ file: URL) throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = file.lastPathComponent
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // The panel has asked already whether to replace it.
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.copyItem(at: file, to: url)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        dismiss()
    }

    private func email(_ file: URL) throws {
        guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [file]) else {
            problem = "No mail program is set up. Save the file instead, and attach it to a message."
            return
        }
        service.subject = "CWnow: poor copy"
        service.perform(withItems: [file])
        dismiss()
    }
}

/// What is kept of the audio received.
struct RecordingSettings : View {
    @State private var receiver = CWReceiver.shared
    @State private var size = 0
    @State private var isAsking = false
    @State private var problem: String?
    var body : some View {
        Form {
            Toggle("Keep the last two hours of audio from the radio", isOn: $receiver.keepsRecordings)
            Text("This lets you check doubtful copy later. Audio from a microphone or other input is never kept on disk. The last 10 minutes of any audio stay in memory while CWnow runs, so that you can use Send Poor Copy in the Help menu.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LabeledContent("On disk", value: "\(Int64(size).formatted(.byteCount(style: .file))), with the record of what was read and sent")
            if let problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Button("Show in Finder") {
                    if let folder = receiver.recordingsFolder { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                }
                Spacer()
                Button("Delete Recordings…", role: .destructive) { isAsking = true }
                    .disabled(size == 0)
            }
            .disabled(receiver.recordingsFolder == nil)
        }
        .padding()
        .frame(width: 440)
        .onAppear { size = receiver.recordingsSize }
        .confirmationDialog("Delete the recordings and the record of what was read and sent?", isPresented: $isAsking) {
            Button("Delete", role: .destructive) {
                do { try receiver.deleteRecordings() } catch { problem = error.localizedDescription }
                size = receiver.recordingsSize
            }
        } message: {
            Text("Your log of contacts is not affected.")
        }
    }
}
