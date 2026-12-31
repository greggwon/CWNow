//
//  Speaker.swift
//  CWnow
//

import AVFoundation
import MorseKit
import Observation
import SwiftUI

/// Reads the received text aloud, once it is settled.
@Observable
final class Speaker {
    static let shared = Speaker()

    enum Moment: String, CaseIterable {
        case off
        /// After the other station stops, so that the code can be copied by ear first.
        case overs
        case words
    }
    enum Pace: String, CaseIterable {
        case slow, normal, fast
        var rate: Float { AVSpeechUtteranceDefaultSpeechRate * (self == .slow ? 0.8 : self == .fast ? 1.12 : 1) }
    }

    var moment = Speaker.saved("speechMoment", Moment.off) {
        didSet {
            UserDefaults.standard.set(moment.rawValue, forKey: "speechMoment")
            stop()
        }
    }
    var pace = Speaker.saved("speechPace", Pace.normal) {
        didSet { UserDefaults.standard.set(pace.rawValue, forKey: "speechPace") }
    }
    /// Says `thanks` for TNX.
    var expandsAbbreviations = UserDefaults.standard.object(forKey: "speechExpands") as? Bool ?? true {
        didSet { UserDefaults.standard.set(expandsAbbreviations, forKey: "speechExpands") }
    }

    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    /// Of an over that is not finished.
    @ObservationIgnored private var pending = ""
    @ObservationIgnored private var last: String?

    private static func saved<Choice: RawRepresentable<String>>(_ key: String, _ other: Choice) -> Choice {
        UserDefaults.standard.string(forKey: key).flatMap(Choice.init) ?? other
    }

    /// - Parameter text: that will not be corrected any more. A line break ends an over.
    func hear(_ text: String) {
        guard moment != .off, !text.isEmpty else { return }
        pending += text
        if moment == .overs {
            guard let end = pending.lastIndex(where: \.isNewline) else { return }
            say(String(pending[..<end]))
            pending = String(pending[pending.index(after: end)...])
        } else {
            say(pending)
            pending = ""
        }
    }

    private func say(_ text: String) {
        guard let speech = SpokenText.speech(for: text, expanding: expandsAbbreviations) else { return }
        last = text
        let utterance = AVSpeechUtterance(string: speech)
        utterance.rate = pace.rate
        voice.speak(utterance)
    }

    func sayAgain() {
        guard let last else { return }
        voice.stopSpeaking(at: .immediate)
        say(last)
    }

    /// Also forgets what has not been said yet.
    func stop() {
        pending = ""
        voice.stopSpeaking(at: .immediate)
    }
}

/// Chooses when the received text is read aloud.
struct SpeechMenu : View {
    @State private var speaker = Speaker.shared
    var body : some View {
        Menu {
            Picker("Read Aloud", selection: $speaker.moment) {
                Text("Off").tag(Speaker.Moment.off)
                Text("After Each Over").tag(Speaker.Moment.overs)
                Text("As Words Settle").tag(Speaker.Moment.words)
            }
            .pickerStyle(.inline)
            Button("Say Again") { speaker.sayAgain() }
            Button("Stop Talking") { speaker.stop() }
            Divider()
            Toggle("Say Abbreviations in Full", isOn: $speaker.expandsAbbreviations)
            Picker("Speed", selection: $speaker.pace) {
                Text("Slow").tag(Speaker.Pace.slow)
                Text("Normal").tag(Speaker.Pace.normal)
                Text("Fast").tag(Speaker.Pace.fast)
            }
        } label: {
            Image(systemName: speaker.moment == .off ? "speaker.slash" : "speaker.wave.2")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Read the received text aloud. After Each Over lets you copy the code by ear first. Use headphones if CWnow listens by microphone.")
        .accessibilityLabel("Read aloud")
    }
}
