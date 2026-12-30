//
//  ScheduleSettings.swift
//  CWnow
//

import SwiftUI
import UniformTypeIdentifiers

/// Where the events under CW Sched come from.
struct ScheduleSettings : View {
    @State private var store = ScheduleStore.shared
    @State private var address = ScheduleStore.shared.address
    @State private var error: String?

    var body : some View {
        Form {
            Picker("Events from", selection: $store.source) {
                Text("CWnow website").tag(ScheduleStore.Source.website)
                Text("Another web address").tag(ScheduleStore.Source.address)
                Text("A file").tag(ScheduleStore.Source.file)
            }
            .pickerStyle(.radioGroup)
            .onChange(of: store.source) { reload() }
            switch store.source {
            case .website:
                EmptyView()
            case .address:
                HStack {
                    TextField("Address", text: $address, prompt: Text("https://example.org/events.json"))
                        .onSubmit(useAddress)
                    Button("Use", action: useAddress)
                        .disabled(ScheduleStore.url(from: address) == nil)
                }
            case .file:
                LabeledContent("File") {
                    HStack {
                        Text(store.fileName ?? "None chosen")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose…", action: chooseFile)
                    }
                }
            }
            if let problem = error ?? store.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Showing: \(store.status)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("To make your own schedule, save a copy, then change it in a text editor. CWnow uses the copy from then on, and reads it again whenever you open CW Sched.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Save a Copy to Edit…", action: saveCopy)
                    .disabled(store.data == nil)
                Spacer()
                Button("Read Again") { reload() }
                    .disabled(store.isLoading)
            }
        }
        .padding()
        .frame(width: 440)
        .task { await store.load() }
    }

    private func reload() {
        error = nil
        Task { await store.load(now: true) }
    }

    private func useAddress() {
        guard let url = ScheduleStore.url(from: address) else { return }
        address = url.absoluteString
        store.address = address
        reload()
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.message = "Choose a schedule, such as an events.json you have changed."
        if panel.runModal() == .OK, let url = panel.url { use(url) }
    }

    private func saveCopy() {
        guard let data = store.data else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "events.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url)
            use(url)
            if error == nil { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func use(_ url: URL) {
        do {
            try store.choose(url)
            reload()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
