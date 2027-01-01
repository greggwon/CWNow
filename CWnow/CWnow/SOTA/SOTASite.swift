//
//  SOTASite.swift
//  CWnow
//
//  Created by gregg on 1/1/27.
//


import SwiftUI
import SwiftData
import CoreLocation

nonisolated struct SOTASite : Hashable, Identifiable {
    var id : String { SummitCode }
    let SummitCode : String
    let AssociationName : String
    let RegionName : String
    let SummitName : String
    let AltM : Int64
    let AltFt : Int64
    /// A national grid reference, or the longitude and latitude again.
    let GridRef1 : String
    let GridRef2 : String
    let Longitude : Double
    let Latitude : Double
    let Points : Int?
    let BonusPoints : Int?
    let ValidFrom : Date?  // day/month/year
    let ValidTo : Date?    // day/month/year
    let ActivationCount : Int?
    let ActivationDate : Date?
    let ActivationCall : String?
    /// What a search looks in, without capitals or accents.
    private let searched : String

    var place: Place? { Place(latitude: Latitude, longitude: Longitude) }
    var link: URL? { URL(string: "https://www.sotadata.org.uk/en/summit/\(SummitCode)") }

    /// Nil if the line is not a summit, such as the two header lines.
    init?(_ line : String ) {
        let l = Self.fields(of: line)
        guard l.count >= 17, l[0].contains("/") else { return nil }
        SummitCode = l[0]
        AssociationName = l[1]
        RegionName = l[2]
        SummitName = l[3]
        AltM = Int64(l[4]) ?? 0
        AltFt = Int64(l[5]) ?? 0
        GridRef1 = l[6]
        GridRef2 = l[7]
        Longitude = Double(l[8]) ?? 0
        Latitude = Double(l[9]) ?? 0
        Points = Int(l[10])
        BonusPoints = Int(l[11])
        ValidFrom = Self.date(l[12])
        ValidTo = Self.date(l[13])
        ActivationCount = Int(l[14])
        ActivationDate = Self.date(l[15])
        ActivationCall = l[16].isEmpty ? nil : l[16]
        searched = Self.folded("\(l[0]) \(l[3]) \(l[2]) \(l[1])")
    }

    /// Day/month/year in UTC. A `DateFormatter` would take far too long for the whole list.
    private static func date(_ text: String) -> Date? {
        let parts = text.split(separator: "/").compactMap { Int($0) }
        guard parts.count == 3, (1...31).contains(parts[0]), (1...12).contains(parts[1]) else { return nil }
        // Counts from March, so that a leap day comes last.
        let year = parts[1] > 2 ? parts[2] : parts[2] - 1, month = (parts[1] + 9) % 12
        let days = 365 * year + year / 4 - year / 100 + year / 400 + (153 * month + 2) / 5 + parts[0] - 1 - 719_468
        return Date(timeIntervalSince1970: Double(days) * 86_400)
    }

    private static func folded(_ text: String) -> String {
        text.utf8.allSatisfy { $0 < 128 } ? text.lowercased()
            : text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }

    /// Names may have commas in them, and are then in quotes. Empty fields count too.
    private static func fields(of line: String) -> [String] {
        var fields : [String] = [], field : [UInt8] = [], isQuoted = false
        for byte in line.utf8 {
            switch byte {
            case UInt8(ascii: "\""): isQuoted.toggle()
            case UInt8(ascii: ",") where !isQuoted:
                fields.append(String(decoding: field, as: UTF8.self))
                field.removeAll(keepingCapacity: true)
            default: field.append(byte)
            }
        }
        return fields + [String(decoding: field, as: UTF8.self)]
    }

    /// Reads the list.
    static func sites(from data: Data) -> [String:SOTASite] {
        var sites : [String:SOTASite] = [:]
        for line in data.split(whereSeparator: { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }) {
            if let site = SOTASite(String(decoding: line, as: UTF8.self)) { sites[site.SummitCode] = site }
        }
        return sites
    }

    /// Those with every word of the search in their code, name, region or association, and still valid.
    /// Codes that start with the search come first.
    static func found(_ search: String, in sites: [String:SOTASite], now: Date = .now) -> [SOTASite] {
        let words = folded(search).split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first, words.joined().count > 1 else { return [] }
        let matches = sites.values.filter { site in
            words.allSatisfy { site.searched.contains($0) } && (site.ValidTo.map { $0.addingTimeInterval(86_400) > now } ?? true)
        }
        return matches.map { (isCode: $0.searched.hasPrefix(first), site: $0) }
            .sorted { $0.isCode != $1.isCode ? $0.isCode : $0.site.SummitCode < $1.site.SummitCode }.map(\.site)
    }
}
