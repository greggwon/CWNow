//
//  RadioSettings.swift
//  CWnow
//

import FTX1Kit
import SwiftUI

/// Which radio to use and how it is connected. Kept between launches.
struct RadioChoice : Codable, Equatable {
    var model = RadioModel.ftx1
    /// Empty to find it, which works for the FTX-1.
    var port = ""
    var audio = ""
    var baud = RadioModel.ftx1.usualBaud
    /// For radios that have not been tested.
    var allowsTransmit = false

    private static let key = "radioChoice"

    static var saved: RadioChoice {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let choice = try? JSONDecoder().decode(RadioChoice.self, from: data) else { return RadioChoice() }
            return choice
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    func makeRadio() throws -> any Transceiver {
        if model == .ftx1 {
            guard !port.isEmpty else { return try FTX1(baud: baud) }
            return try FTX1(device: FTX1Device(catPortPath: port, audioDeviceUID: audio.isEmpty ? nil : audio), baud: baud)
        }
        guard !port.isEmpty, !audio.isEmpty else { throw FTX1Error.noPortChosen }
        return CATRadio(model: model, portPath: port, baud: baud, audioDeviceUID: audio, allowsTransmit: allowsTransmit)
    }
}

/// The settings window, under CWnow > Settings….
struct RadioSettings : View {
    @State private var choice = RadioChoice.saved
    @State private var ports: [String] = []
    @State private var inputs: [(uid: String, name: String)] = []

    var body : some View {
        Form {
            Picker("Radio", selection: $choice.model) {
                ForEach(RadioModel.allCases) { model in
                    Text(model.name + (model.canSendText ? "" : " (receive only)")).tag(model)
                }
            }
            .onChange(of: choice.model) { _, model in
                choice.baud = model.usualBaud
                choice.allowsTransmit = false
            }
            Picker("CAT port", selection: $choice.port) {
                Text(choice.model == .ftx1 ? "Automatic" : "Choose…").tag("")
                ForEach(listed(ports, choice.port), id: \.self) { Text($0.replacingOccurrences(of: "/dev/cu.", with: "")).tag($0) }
            }
            Picker("Audio from", selection: $choice.audio) {
                Text(choice.model == .ftx1 ? "Automatic" : "Choose…").tag("")
                ForEach(listed(inputs.map(\.uid), choice.audio), id: \.self) { uid in
                    Text(inputs.first { $0.uid == uid }?.name ?? uid).tag(uid)
                }
            }
            Picker("CAT speed", selection: $choice.baud) {
                ForEach(RadioModel.bauds, id: \.self) { Text(String($0)).tag($0) }
            }
            if !choice.model.isTested {
                if choice.model.canSendText {
                    Toggle("Allow transmitting", isOn: $choice.allowsTransmit)
                    Text("This radio has not been tested with CWnow. Send into a dummy load first, and keep a hand on the radio."
                         + (choice.model.canStopAtOnce ? "" : " Its manual gives no command to stop a message, so Stop takes effect after the word being sent."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("This radio has no command for sending Morse code, so CWnow can only receive and tune with it. It has not been tested.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if choice.model.name.hasPrefix("Icom") {
                    Text("In the radio's menu, turn USB SEND and USB Keying off, or connecting may key the transmitter.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            HStack {
                Button("Look Again", action: look)
                Spacer()
                Button("Use This Radio") {
                    RadioChoice.saved = choice
                    Task { await CWReceiver.shared.radioChanged() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(CWReceiver.shared.choice == choice || !isComplete)
            }
        }
        .padding()
        .frame(width: 440)
        .onAppear(perform: look)
    }

    /// Only the FTX-1's connections can be found without help.
    private var isComplete: Bool { choice.model == .ftx1 || !choice.port.isEmpty && !choice.audio.isEmpty }

    private func look() {
        ports = FTX1Device.serialPorts()
        inputs = FTX1Device.audioInputs()
    }

    /// What was chosen stays in the list while the radio is off.
    private func listed(_ found: [String], _ chosen: String) -> [String] {
        chosen.isEmpty || found.contains(chosen) ? found : found + [chosen]
    }
}
