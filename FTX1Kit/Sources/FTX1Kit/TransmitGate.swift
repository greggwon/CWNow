import Foundation

/// Keeps what is received between the end of a transmission and the moment that is noticed.
///
/// The radio goes back to receive by itself, up to a second before a message is known to be over, and
/// a quick answer starts within that time. While transmitting, receive audio is all but silent, which
/// tells when it ended.
public struct TransmitGate: Sendable {
    private var held: [Float] = []
    /// Measured on the air: receive audio stays above -62 dBFS, and transmitting below -79.
    private static let silence: Float = 0.00025 // -72 dBFS
    /// More than this cannot be the pause at the end of a message, in seconds.
    private static let longest = 5.0

    public init() {}

    /// Takes a block of about 10 ms received during a transmission.
    public mutating func hold(_ chunk: AudioChunk) {
        let power = chunk.samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(1, chunk.samples.count))
        if power < Self.silence * Self.silence {
            // Still transmitting. Between words the radio may have received for a moment.
            held.removeAll(keepingCapacity: true)
        } else {
            held += chunk.samples
            held.removeFirst(max(0, held.count - Int(Self.longest * chunk.sampleRate)))
        }
    }

    /// Everything received since the transmission ended.
    public mutating func release() -> [Float] {
        defer { held = [] }
        return held
    }
}
