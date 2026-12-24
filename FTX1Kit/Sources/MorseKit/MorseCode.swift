/// International Morse code.
public enum MorseCode {
    static let table: [Character: String] = [
        "A": ".-", "B": "-...", "C": "-.-.", "D": "-..", "E": ".", "F": "..-.", "G": "--.",
        "H": "....", "I": "..", "J": ".---", "K": "-.-", "L": ".-..", "M": "--", "N": "-.",
        "O": "---", "P": ".--.", "Q": "--.-", "R": ".-.", "S": "...", "T": "-", "U": "..-",
        "V": "...-", "W": ".--", "X": "-..-", "Y": "-.--", "Z": "--..",
        "0": "-----", "1": ".----", "2": "..---", "3": "...--", "4": "....-",
        "5": ".....", "6": "-....", "7": "--...", "8": "---..", "9": "----.",
        ".": ".-.-.-", ",": "--..--", "?": "..--..", "/": "-..-.", "=": "-...-",
        "+": ".-.-.", "-": "-....-", ":": "---...", "'": ".----.", "\"": ".-..-.",
        "@": ".--.-.", "(": "-.--.", ")": "-.--.-", "!": "-.-.--",
    ]

    private static let prosigns = ["...-.-": "<SK>", ".-...": "<AS>", "...-.": "<SN>", "-...-.-": "<BK>"]

    /// Every character and prosign with its pattern. In a fixed order, because it decides between equally good
    /// readings, and a dictionary's own order is different each time the app starts.
    static let allPatterns: [(text: String, pattern: String)] =
        (table.map { (String($0), $1) } + prosigns.map { ($1, $0) }).sorted { $0.0 < $1.0 }

    private static let encoding = Dictionary(uniqueKeysWithValues: allPatterns.map { ($0.text, $0.pattern) })

    /// The pattern for a character or a prosign such as `<SK>`.
    static func anyPattern(for text: String) -> String? { encoding[text] }

    /// How long `text` takes to send, in dits, including the space after it.
    public static func length(of text: String, dahLength: Double = 3) -> Double {
        text.reduce(0) { total, character in
            guard let pattern = pattern(for: character) else { return total + 4 } // Makes 7 with the 3 below.
            let marks = pattern.reduce(0) { $0 + ($1 == "-" ? dahLength : 1) }
            return total + marks + Double(pattern.count - 1) + 3
        }
    }

    public static func pattern(for character: Character) -> String? {
        table[Character(character.uppercased())]
    }
}
