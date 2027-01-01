//
//  TrackedSite.swift
//  CWnow
//

import Foundation
import SwiftData

// Every property needs a default value here, as in Item.swift.

/// A summit or park whose spots the user wants to know about.
@Model
final class TrackedSite {
    /// Either `TrackedSite.sota` or `TrackedSite.pota`.
    var program: String = ""
    /// Such as `W5O/WI-002` or `US-12547`, as it is in a spot.
    var code: String = ""
    /// For when the list it came from has not been loaded.
    var name: String = ""
    var added: Date = Date.now

    static let sota = "SOTA", pota = "POTA"

    init(program: String, code: String, name: String) {
        self.program = program
        self.code = code
        self.name = name
    }
}
