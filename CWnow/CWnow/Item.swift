//
//  Item.swift
//  CWnow
//
//  Created by gregg on 12/22/26.
//

import Foundation
import FTX1Kit
import SwiftData

nonisolated enum RadioMode: String, Codable, CaseIterable {
    case CWL, CWU, LSB, USB, AMS, FM, AM, AM_N, FM_N, C4FM, DATAL, DATAU, D_FM, D_FM_N, VW, RTTYL, RTTYU, PSK

    /// The radio's name for this mode. AMS has none, because it cannot be chosen by CAT.
    var radio: FTX1Mode? {
        switch self {
        case .CWL: .cwL
        case .CWU: .cwU
        case .LSB: .lsb
        case .USB: .usb
        case .AMS: nil
        case .FM: .fm
        case .AM: .am
        case .AM_N: .amN
        case .FM_N: .fmN
        case .C4FM: .c4fmDN
        case .DATAL: .dataL
        case .DATAU: .dataU
        case .D_FM: .dataFM
        case .D_FM_N: .dataFMN
        case .VW: .c4fmVW
        case .RTTYL: .rttyL
        case .RTTYU: .rttyU
        case .PSK: .psk
        }
    }

    init?(_ mode: FTX1Mode) {
        guard let match = Self.allCases.first(where: { $0.radio == mode }) else { return nil }
        self = match
    }
}

// Every property needs a default value here, so that data saved before it was added can still be opened.
// The mode is stored as text, because SwiftData cannot give older entries a default for an enum.

/// A frequency to tune the radio to.
@Model
final class Item {
    var timestamp: Date = Date.now
    var band: String = ""
    /// In Hz.
    var frequency: Int64 = 0
    private var modeName: String = RadioMode.CWU.rawValue
    var mode: RadioMode {
        get { RadioMode(rawValue: modeName) ?? .CWU }
        set { modeName = newValue.rawValue }
    }
    var comment: String = ""
    /// One message a line, stored as text for the same reason as the mode.
    private var messageLines: String = ""
    /// A 1 or 0 for each message.
    private var clearFlags: String = ""
    var clearsAfterSending: [Bool] {
        get { clearFlags.map { $0 == "1" } }
        set { clearFlags = String(newValue.map { $0 ? "1" : "0" }) }
    }
    /// The TX messages to use here, as many as were showing. Empty if none were stored.
    var messages: [String] {
        get { messageLines.isEmpty ? [] : messageLines.components(separatedBy: "\n") }
        set {
            let isBlank = newValue.allSatisfy { $0.allSatisfy(\.isWhitespace) }
            messageLines = isBlank ? "" : newValue
                .map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") }.joined(separator: "\n")
        }
    }

    init(timestamp: Date = .now, frequency: Int64, mode: RadioMode, comment: String = "") {
        self.timestamp = timestamp
        self.band = Band.name(for: frequency)
        self.frequency = frequency
        self.modeName = mode.rawValue
        self.comment = comment
    }
}

extension Item {
    /// Adds an entry, or asks first if there is one that could be updated instead: the one in use,
    /// or else one with the radio's frequency and mode.
    static func requestStore(from receiver: CWReceiver, in context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<Item>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))) ?? []
        let mode = receiver.mode.flatMap { RadioMode($0) }
        if let match = items.first(where: { $0.persistentModelID == receiver.activeItem })
            ?? items.first(where: { $0.frequency == receiver.frequency && $0.mode == mode }) {
            receiver.itemToUpdate = match
        } else {
            receiver.checkMode { store(from: receiver, in: context) }
        }
    }

    /// Adds an entry for the frequency and mode the radio is on now, with the TX messages.
    /// Does nothing while the radio is not connected.
    static func store(from receiver: CWReceiver, in context: ModelContext) {
        guard let frequency = receiver.frequency else { return }
        // Named after its band until it is given another name.
        let item = Item(frequency: frequency, mode: .CWU, comment: Band.fullName(for: frequency))
        context.insert(item)
        item.update(from: receiver)
        receiver.activeItem = item.persistentModelID
    }

    /// Replaces everything but the name with what is in use now. A name that is only the band
    /// follows the frequency.
    func update(from receiver: CWReceiver) {
        guard let frequency = receiver.frequency else { return }
        let isNamedAfterBand = comment == Band.fullName(for: self.frequency)
        self.frequency = frequency
        band = Band.name(for: frequency)
        if isNamedAfterBand { comment = Band.fullName(for: frequency) }
        mode = receiver.mode.flatMap { RadioMode($0) } ?? .CWU
        messages = Array(receiver.messages.prefix(receiver.messageCount))
        clearsAfterSending = Array(receiver.clearsAfterSending.prefix(receiver.messageCount))
        try? modelContext?.save()
    }
}

/// A contact in the log.
@Model
final class LogItem {
    var timestamp: Date = Date.now
    var callsign: String = ""
    var band: String = ""
    /// In Hz.
    var frequency: Int64 = 0
    var comment: String = ""
    var reportSent: String = ""
    var reportReceived: String = ""
    /// Sent with the report, such as a number or a state.
    var exchangeSent: String = ""
    var exchangeReceived: String = ""
    var name: String = ""
    /// The other station's, such as `SC`.
    var state: String = ""
    /// What was being called there when it was logged, such as `POTA`. Empty if not known.
    var event: String = ""
    /// Whether it seems to be a contact with a park. `CQ POTA` often comes before the part that is in the comment.
    var isParkContact: Bool {
        event == "POTA" || [comment, exchangeSent, exchangeReceived].contains {
            $0.uppercased().split { !$0.isLetter && !$0.isNumber }.contains("POTA")
        }
    }
    /// When it was last saved to a file for other programs. Nil if never, or if it was changed since.
    var exported: Date?
    private var modeName: String = RadioMode.CWU.rawValue
    var mode: RadioMode {
        get { RadioMode(rawValue: modeName) ?? .CWU }
        set { modeName = newValue.rawValue }
    }

    init(timestamp: Date = .now, callsign: String, frequency: Int64, mode: RadioMode, comment: String = "") {
        self.timestamp = timestamp
        self.callsign = callsign
        self.band = Band.name(for: frequency)
        self.frequency = frequency
        self.comment = comment
        self.modeName = mode.rawValue
    }
}

nonisolated enum Band {
    /// The amateur band holding a frequency in Hz, such as `20m`, or an empty string.
    static func name(for frequency: Int64) -> String {
        bands.first { $0.kilohertz.contains(Double(frequency) / 1000) }?.name ?? ""
    }
    
    static func baseFreq(_ forBand : String ) -> String? {
        if let b = bands.first(where: { $0.name == forBand}) {
            return String(Int(b.kilohertz.lowerBound/1000))
        }
        return nil
    }

    /// The band spelled out, such as `20 meters`, or an empty string.
    static func fullName(for frequency: Int64) -> String {
        let name = name(for: frequency)
        if name.hasSuffix("cm") { return name.dropLast(2) + " centimeters" }
        return name.isEmpty ? "" : name.dropLast() + " meters"
    }
    
    static func freqRangeFor( _ forBand: String ) -> String? {
        if let b = bands.first(where: { $0.name == forBand}) {
            let low = b.kilohertz.lowerBound/1000
            let high = b.kilohertz.upperBound/1000
            return "\(low.formatted(.number.precision(.fractionLength(3)))) - \(high.formatted(.number.precision(.fractionLength(3))))"
        }
        return nil
    }

    /// The mode of the same kind that is customary at a frequency in Hz: the lower sideband up to 40 meters,
    /// but the upper one on 60 meters and from 30 meters up. Nil outside the bands and for other modes.
    static func usualMode(like mode: RadioMode, at frequency: Int64) -> RadioMode? {
        let name = name(for: frequency)
        guard !name.isEmpty else { return nil }
        let isLower = frequency < 10_000_000 && name != "60m"
        switch mode {
        case .CWL, .CWU: return isLower ? .CWL : .CWU
        case .LSB, .USB: return isLower ? .LSB : .USB
        default: return nil
        }
    }

    /// From the lowest up.
    static var names: [String] { bands.map(\.name) }

    private static let bands: [(name: String, kilohertz: ClosedRange<Double>)] = [
        ("160m", 1800...2000), ("80m", 3500...4000), ("60m", 5250...5450), ("40m", 7000...7300),
        ("30m", 10100...10150), ("20m", 14000...14350), ("17m", 18068...18168), ("15m", 21000...21450),
        ("12m", 24890...24990), ("10m", 28000...29700), ("6m", 50000...54000), ("2m", 144000...148000),
        ("70cm", 420000...450000),
    ]
}

nonisolated extension Int64 {
    /// A frequency in Hz as MHz, such as `14.02300`.
    var megahertz: String { String(format: "%.5f", Double(self) / 1_000_000) }

    /// Reads a frequency typed in MHz. Nil if it is not one the radio could be on.
    init?(megahertz text: String) {
        let typed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(typed), (0.03...470).contains(value) else { return nil }
        self = Int64((value * 1_000_000).rounded())
    }
}

extension Date {
    /// Logs are kept in UTC.
    var logTime: String {
        formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: Calendar(identifier: .gregorian)))
    }
}
