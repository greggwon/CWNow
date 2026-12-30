//
//  RadioCheckView.swift
//  CWnow
//

import AppKit
import FTX1Kit
import SwiftUI
import UniformTypeIdentifiers

/// Makes a report of what the radio answers, for improving CWnow's support of it.
struct CheckRadio : View {
    @Environment(\.dismiss) private var dismiss
    @State private var receiver = CWReceiver.shared
    @State private var width = ""
    @State private var speed = ""
    @State private var pitch = ""
    @State private var note = ""
    @State private var answers = ""
    @State private var problem: String?
    var body : some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Check My Radio")
                .font(.title2)
                .bold()
            Text("This asks your \(RadioChoice.saved.model.name) about its settings, so that CWnow can be made to work better with it. It only reads: it changes nothing in the radio and does not transmit. Reception stops for up to half a minute.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Put the radio in CW. What does its own display show now? Leave empty what you do not know.")
                .fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Filter width", text: $width, prompt: Text("such as 500 Hz"))
                TextField("Keyer speed", text: $speed, prompt: Text("such as 20 WPM"))
                TextField("CW pitch", text: $pitch, prompt: Text("such as 700 Hz"))
                TextField("Anything else", text: $note, prompt: Text("such as what does not work"), axis: .vertical)
                    .lineLimit(1...4)
            }
            ScrollView {
                Text(answers.isEmpty ? "The questions and answers will show here." : answers)
                    .font(.caption)
                    .monospaced()
                    .foregroundStyle(answers.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            }
            .frame(height: 180)
            .border(.secondary, width: 0.5)
            Text("The report holds what you see here and wrote above, and the versions of CWnow and macOS. The answers include the frequency and, on Yaesu radios, the text in keyer memory 3. Nothing is sent until you send it yourself.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let problem { Text(problem).foregroundStyle(.red) }
            HStack {
                if receiver.isChecking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Close", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                }
                .disabled(answers.isEmpty)
                Button("Save…", action: save)
                    .disabled(answers.isEmpty)
                Button(answers.isEmpty ? "Check" : "Check Again", action: check)
                    .keyboardShortcut(.defaultAction)
                    .disabled(receiver.isSending)
            }
            .disabled(receiver.isChecking)
        }
        .padding()
        .frame(width: 520)
        .interactiveDismissDisabled(receiver.isChecking)
    }

    private var report: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let shown = [("Filter width", width), ("Keyer speed", speed), ("CW pitch", pitch), ("Note", note)]
            .map { "\($0): \($1.isEmpty ? "-" : $1)" }.joined(separator: "\n")
        return """
            CWnow radio check
            CWnow \(version) (\(build)), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)

            On the radio's display
            \(shown)

            Asked by CWnow
            \(answers)

            """
    }

    private func check() {
        problem = nil
        Task {
            do { answers = try await receiver.checkRadio() } catch { problem = error.localizedDescription }
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "CWnow check \(RadioChoice.saved.model.name).txt".replacingOccurrences(of: "/", with: "-")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try report.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { problem = error.localizedDescription }
    }
}
