//
//  LogExport.swift
//  CWnow
//

import AppKit
import FTX1Kit
import MorseKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension LogItem {
    /// Whether other programs can take it: not without a band, nor with a data mode, as it does not tell which one was used.
    var isExportable: Bool { !callsign.isEmpty && !band.isEmpty && mode.adif != nil }

    fileprivate var adif: ADIF.Contact? {
        guard isExportable, let mode = mode.adif else { return nil }
        return ADIF.Contact(callsign: callsign, date: timestamp, hertz: frequency, band: band, mode: mode.mode, submode: mode.submode, more: [
            ("RST_SENT", reportSent), ("RST_RCVD", reportReceived),
            ("STX_STRING", exchangeSent), ("SRX_STRING", exchangeReceived),
            ("NAME", name), ("STATE", state),
            ("STATION_CALLSIGN", CWReceiver.shared.ownDetails[.mycall]?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""),
            ("COMMENT", comment),
        ])
    }
}

private extension RadioMode {
    var adif: (mode: String, submode: String)? {
        switch self {
        case .CWL, .CWU: ("CW", "")
        case .LSB: ("SSB", "LSB")
        case .USB: ("SSB", "USB")
        case .AM, .AM_N, .AMS: ("AM", "")
        case .FM, .FM_N: ("FM", "")
        case .C4FM, .VW: ("DIGITALVOICE", "C4FM")
        case .RTTYL, .RTTYU: ("RTTY", "")
        case .PSK: ("PSK", "")
        case .DATAL, .DATAU, .D_FM, .D_FM_N: nil
        }
    }
}

/// Saves contacts for Logbook of The World, QRZ or another logging program.
struct ExportLog : View {
    @Environment(\.modelContext) private var modelContext
    let logs: [LogItem]
    @State private var result: String?

    private var new: [LogItem] { logs.filter { $0.exported == nil && $0.isExportable } }

    var body : some View {
        Menu("Export Log") {
            Button("New Contacts (\(new.count))…") { export(new, name: "CWnow new contacts") }
                .disabled(new.isEmpty)
            Button("All Contacts…") { export(logs.filter(\.isExportable), name: "CWnow log") }
                .disabled(!logs.contains(where: \.isExportable))
        }
        .fixedSize()
        .help("Saves an ADIF file for Logbook of The World, QRZ or another logging program. New contacts are those not exported yet, or changed since.")
        .alert("Export Log", isPresented: Binding { result != nil } set: { if !$0 { result = nil } }) {
        } message: { Text(result ?? "") }
    }

    private func export(_ chosen: [LogItem], name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "adi") ?? .plainText]
        panel.nameFieldStringValue = "\(name) \(Date().logTime.prefix(10)).adi"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        do {
            try ADIF.file(of: chosen.compactMap(\.adif), version: version).write(to: url, atomically: true, encoding: .utf8)
            for log in chosen { log.exported = .now }
            try modelContext.save()
            let left = logs.count { !$0.isExportable }
            result = "\(chosen.count) saved." + (left == 0 ? "" : " \(left) left out: without a callsign, outside the bands or in a data mode.")
        } catch { result = error.localizedDescription }
    }
}

/// What was exchanged, while it is edited.
struct ContactFields: Equatable {
    var reportSent = "", reportReceived = "", exchangeSent = "", exchangeReceived = "", name = "", state = ""

    /// - Parameter text: a contact's comment, as CWnow fills it in.
    init(text: String = "") {
        let found = ContactDetails(text: text)
        (reportSent, reportReceived) = (found.reportSent, found.reportReceived)
        (exchangeSent, exchangeReceived, state) = (found.exchangeSent, found.exchangeReceived, found.state)
    }

    init(_ log: LogItem) {
        (reportSent, reportReceived) = (log.reportSent, log.reportReceived)
        (exchangeSent, exchangeReceived) = (log.exchangeSent, log.exchangeReceived)
        (name, state) = (log.name, log.state)
    }

    func store(in log: LogItem) {
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        (log.reportSent, log.reportReceived) = (clean(reportSent), clean(reportReceived))
        (log.exchangeSent, log.exchangeReceived) = (clean(exchangeSent), clean(exchangeReceived))
        (log.name, log.state) = (clean(name), clean(state).uppercased())
    }
}

/// The fields for what was exchanged.
struct ExchangeFields : View {
    @Binding var details: ContactFields
    var body : some View {
        Grid(alignment: .leading) {
            GridRow {
                TextField("RST sent", text: $details.reportSent, prompt: Text("RST sent"))
                TextField("Exchange sent", text: $details.exchangeSent, prompt: Text("Exchange sent"))
                TextField("Name", text: $details.name, prompt: Text("Name"))
            }
            GridRow {
                TextField("RST received", text: $details.reportReceived, prompt: Text("RST received"))
                TextField("Exchange received", text: $details.exchangeReceived, prompt: Text("Exchange received"))
                TextField("State", text: $details.state, prompt: Text("State"))
            }
        }
        .labelsHidden()
        .help("RST and exchange sent, and name. Below: RST and exchange received, and state. A report, number or state is filled in if the text tells it, so check it.")
    }
}
