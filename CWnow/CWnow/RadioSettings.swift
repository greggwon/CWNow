//
//  RadioSettings.swift
//  CWnow
//

import FTX1Kit
import MorseKit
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
struct SettingsTabs : View {
    var body : some View {
        TabView {
            RadioSettings()
                .tabItem { Label("Radio", systemImage: "antenna.radiowaves.left.and.right") }
            StationSettings()
                .tabItem { Label("My Station", systemImage: "person") }
            QRZSettings()
                .tabItem { Label("QRZ", systemImage: "photo") }
            ScheduleSettings()
                .tabItem { Label("Schedule", systemImage: "calendar") }
            RecordingSettings()
                .tabItem { Label("Recordings", systemImage: "waveform") }
        }
    }
}

/// The user's own details, for messages. Saved as they are typed.
struct StationSettings : View {
    var body : some View {
        Form {
            TextField("Callsign <mycall>", text: detail(.mycall))
            TextField("Name <name>", text: detail(.name))
            TextField("Location <qth>", text: detail(.qth))
            TextField("Rig <rig>", text: detail(.rig))
            TextField("Antenna <antenna>", text: detail(.antenna), prompt: Text("such as VERTICAL or DIPOLE"))
            TextField("Power <powerout>", text: detail(.powerout),
                      prompt: Text(CWReceiver.shared.radioWatts.map { "\($0)W, as the radio is set" } ?? "such as 100W"))
            TextField("State <state>", text: detail(.state), prompt: Text("two letters, such as NV"))
            TextField("CQ zone <zone>", text: detail(.zone), prompt: Text("3, 4 or 5 in most of the USA"))
            TextField("Grid square <grid>", text: detail(.grid), prompt: Text("such as EM26 or EM26ab, for bearings"))
            if let grid = CWReceiver.shared.ownDetails[.grid], !grid.isEmpty, Place(grid: grid) == nil {
                Text("A grid square is two letters and two digits, and may have two more letters.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text("Write <mycall>, <name>, <qth>, <rig>, <antenna>, <powerout>, <state>, <zone> or <grid> in a message, and this is sent in its place. <call> and <rst> stand for the station you answer. Keep these short: every letter is sent.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(width: 440)
    }

    private func detail(_ field: MessageFields.Field) -> Binding<String> {
        Binding { CWReceiver.shared.ownDetails[field] ?? "" } set: { CWReceiver.shared.ownDetails[field] = $0 }
    }
}

/// The QRZ login, for looking up stations.
struct QRZSettings : View {
    @State private var username = QRZAccount.shared.username
    @State private var password = ""
    private var account: QRZAccount { .shared }

    var body : some View {
        Form {
            TextField("QRZ username", text: $username)
                .textContentType(.username)
            SecureField("Password", text: $password, prompt: account.hasAccount ? Text("saved") : nil)
                .textContentType(.password)
            switch account.status {
            case .signedOut: Text(account.hasAccount ? "The saved login is used when a station is heard." : "Enter your QRZ username and password. Your callsign is usually your username.")
            case .checking: Text("Logging in…")
            case .signedIn(let end) where end == "non-subscriber":
                Text("Logged in, without an XML subscription: QRZ may leave out some details.")
            case .signedIn(let end): Text("Logged in. Subscription until \(end).")
            case .failed(let reason): Text(reason).foregroundStyle(.red)
            }
            Text("The password is kept in your Mac's keychain, and sent only to QRZ. The callsigns of stations you hear are looked up at QRZ and, for US stations, callook.info.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Logout") {
                    username = ""
                    password = ""
                    Task { await account.signOut() }
                }
                .disabled(!account.hasAccount)
                Spacer()
                Button("Login to QRZ") { Task { await account.signIn(username: username, password: password) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(username.isEmpty || password.isEmpty || account.status == .checking)
            }
        }
        .padding()
        .frame(width: 440)
    }
}

/// Which radio to use.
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
