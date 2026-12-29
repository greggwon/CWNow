/// What Morse code is sent with, as far as its timing tells.
public enum Keying: Sendable {
    /// Straight key or bug: the operator makes every dah.
    case hand
    /// A keyer makes every dit and dah alike, but the operator decides when the next letter starts.
    case paddle
    /// The spaces between the letters are even too.
    case computer

    /// On 40 m, operators' letter gaps had 0.10 to 0.18, and those of simulated computers at most 0.07.
    /// Dahs from their keyers had 0.03 or less, and those of simulated straight keys and bugs 0.085 or more.
    /// A very steady operator can pass for a machine.
    private static let evenGaps = 0.08
    private static let evenDahs = 0.07

    init?(_ habits: MorseTiming.Habits) {
        guard let dahs = habits.dahSpread, let gaps = habits.gapSpread else { return nil }
        self = dahs > Self.evenDahs ? .hand : gaps > Self.evenGaps ? .paddle : .computer
    }
}
