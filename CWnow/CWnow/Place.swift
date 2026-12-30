//
//  Place.swift
//  CWnow
//

import Foundation

/// A point on the earth, in degrees. North and east are positive.
nonisolated struct Place: Equatable {
    let latitude: Double
    let longitude: Double

    init?(latitude: Double, longitude: Double) {
        // Zero for both is how a missing position is often given.
        guard abs(latitude) <= 90, abs(longitude) <= 180, latitude != 0 || longitude != 0 else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    /// The middle of a grid square (Maidenhead locator) of 4, 6 or 8 characters, such as `EM26` or `EM26ab`.
    init?(grid: String) {
        let characters = Array(grid.trimmingCharacters(in: .whitespaces).uppercased().utf8)
        guard [4, 6, 8].contains(characters.count) else { return nil }
        var longitude = -180.0, latitude = -90.0, width = 360.0, height = 180.0
        for pair in 0..<characters.count / 2 {
            // 18 letters, then 10 digits, then 24 letters, then 10 digits.
            let (first, count) = [(UInt8(ascii: "A"), 18), (UInt8(ascii: "0"), 10), (UInt8(ascii: "A"), 24), (UInt8(ascii: "0"), 10)][pair]
            let east = Int(characters[2 * pair]) - Int(first), north = Int(characters[2 * pair + 1]) - Int(first)
            guard (0..<count).contains(east), (0..<count).contains(north) else { return nil }
            width /= Double(count)
            height /= Double(count)
            longitude += Double(east) * width
            latitude += Double(north) * height
        }
        self.init(latitude: latitude + height / 2, longitude: longitude + width / 2)
    }

    /// Where to aim for the short way there, in degrees from true north.
    func bearing(to other: Place) -> Double {
        let (from, to, across) = (radians(latitude), radians(other.latitude), radians(other.longitude - longitude))
        let angle = atan2(sin(across) * cos(to), cos(from) * sin(to) - sin(from) * cos(to) * cos(across)) * 180 / .pi
        return (angle + 360).truncatingRemainder(dividingBy: 360)
    }

    func distance(to other: Place) -> Measurement<UnitLength> {
        let north = sin(radians(other.latitude - latitude) / 2), east = sin(radians(other.longitude - longitude) / 2)
        let part = north * north + cos(radians(latitude)) * cos(radians(other.latitude)) * east * east
        return Measurement(value: 2 * 6371 * asin(min(1, part.squareRoot())), unit: .kilometers)
    }

    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    /// Such as `305° NW`.
    static func text(bearing: Double) -> String {
        let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let degrees = Int(bearing.rounded()) % 360
        return "\(degrees)° \(points[Int((bearing / 45).rounded()) % 8])"
    }

    /// In miles or kilometers, as is usual where the user is.
    static func text(distance: Measurement<UnitLength>, locale: Locale = .current) -> String {
        let isMetric = locale.measurementSystem == .metric
        let value = distance.converted(to: isMetric ? .kilometers : .miles).value.rounded()
        return "\(Int(value).formatted(.number.locale(locale))) \(isMetric ? "km" : "mi")"
    }
}
