/// The radio's meters while sending, at their highest.
public struct TransmitReading: Sendable, Equatable {
    /// Power output and SWR as fractions of the meters' full scale, not in watts or as a ratio.
    public var power = 0.0
    public var swr = 0.0
    /// The radio showed its HI-SWR warning.
    public var isHighSWR = false

    public init() {}
}
