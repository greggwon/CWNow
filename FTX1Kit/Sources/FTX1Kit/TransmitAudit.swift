import Foundation

/// The radio's settings that decide whether Morse code really goes out, and on which frequency,
/// as found before the first message on a connection.
public struct TransmitAudit: Sendable, Equatable {
    /// Settings that were wrong and have been put right, such as "BK-IN on (was off)".
    public internal(set) var corrected: [String] = []
    /// Settings that may be intended, but change what is transmitted.
    public internal(set) var warnings: [String] = []
    /// The power setting in watts.
    public internal(set) var watts: Int?

    public init() {}

    /// A setting that sending Morse code depends on.
    struct Requirement {
        let name: String
        let command: String
        let wanted: String
        /// For the report.
        let change: String
    }

    static func requirements(memory: Int) -> [Requirement] {
        [
            // Without break-in a message is only heard in the sidetone.
            Requirement(name: "BK-IN", command: "BI", wanted: "1", change: "BK-IN on (was off)"),
            // Either of these can hold the key down.
            Requirement(name: "MOX", command: "MX", wanted: "0", change: "MOX off (was on)"),
            Requirement(name: "PC KEYING", command: "EX020114", wanted: "0", change: "PC KEYING off (was on)"),
            Requirement(name: "CW MEMORY \(memory)", command: String(format: "EX0202%02d", memory + 5), wanted: "0",
                        change: "CW MEMORY \(memory) to TEXT (was MESSAGE)"),
        ]
    }
}
