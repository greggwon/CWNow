import Foundation

/// Turns decoded text into words that a voice can read aloud.
public enum SpokenText {
    /// - Parameters:
    ///   - text: decoded text that will not be corrected any more.
    ///   - expanding: says `thanks` for TNX, instead of its letters.
    /// - Returns: Nil if there is nothing worth saying, such as noise.
    public static func speech(for text: String, expanding: Bool = true) -> String? {
        var spoken: [String] = [], isClear = false
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            guard let next = say(word, expanding: expanding) else { continue }
            if next == unclear {
                // Once for several in a row.
                if spoken.last != unclear { spoken.append(next) }
            } else if next == "," || next == "?" {
                if let last = spoken.last, last.last?.isPunctuation != true { spoken[spoken.count - 1] = last + next }
            } else {
                isClear = true
                spoken.append(next)
            }
        }
        return isClear ? spoken.joined(separator: " ") : nil
    }

    static let unclear = "unclear"

    /// Nil for what is not to be said.
    private static func say(_ word: String, expanding: Bool) -> String? {
        if word.hasSuffix(CWLanguage.doubt) {
            let call = CWLanguage.withoutDoubt(word).uppercased()
            return CWLanguage.looksLikeCallsign(call) ? "maybe " + phonetic(call) : unclear
        }
        if word.hasPrefix("<") { return expanding ? prosigns[word.uppercased()] : nil }
        if ["=", "-", "‖"].contains(word) { return "," }
        if word == "?" { return "?" }
        let core = word.trimmingCharacters(in: .alphanumerics.inverted)
        guard !core.isEmpty else { return nil }
        let end = word.hasSuffix("?") ? "?" : [",", ".", "=", ":", ";"].contains(where: word.hasSuffix) ? "," : ""
        // Mostly noise.
        if core.count == 1, "ETI".contains(core.uppercased()), core != "I" { return nil }
        guard !core.contains(where: \.isLowercase) else { return unclear }
        return (known(core, expanding: expanding) ?? plain(core)) + end
    }

    private static func known(_ word: String, expanding: Bool) -> String? {
        if ContactDetails.isReport(word) { return word.map { digits[$0 == "N" ? "9" : $0] ?? "" }.joined(separator: " ") }
        if CWLanguage.looksLikeCallsign(word) { return phonetic(word) }
        return expanding ? abbreviations[word] : nil
    }

    private static func plain(_ word: String) -> String {
        if word.allSatisfy(\.isNumber) {
            // A serial number such as 012 is said digit by digit.
            return word.hasPrefix("0") ? word.compactMap { digits[$0] }.joined(separator: " ") : word
        }
        // Without a vowel, and the Q codes, letter by letter. A voice may also spell capitals, so words are in small letters.
        let isCode = word.count == 3 && word.hasPrefix("Q")
        if isCode || word.count > 1 && !word.contains(where: { "AEIOUY".contains($0) }) { return word.map(String.init).joined(separator: " ") }
        return word == "I" || word.count == 1 ? word : word.lowercased()
    }

    private static func phonetic(_ call: String) -> String {
        call.map { digits[$0] ?? phonetics[$0] ?? ($0 == "/" ? "slash" : String($0)) }.joined(separator: " ")
    }

    private static let digits: [Character: String] = [
        "0": "zero", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five", "6": "six", "7": "seven", "8": "eight", "9": "nine",
    ]
    private static let phonetics: [Character: String] = Dictionary(uniqueKeysWithValues: """
        Alfa Bravo Charlie Delta Echo Foxtrot Golf Hotel India Juliett Kilo Lima Mike November Oscar Papa Quebec Romeo Sierra \
        Tango Uniform Victor Whiskey X-ray Yankee Zulu
        """.split(separator: " ").map { ($0.first!, String($0)) })
    private static let prosigns = ["<SK>": "end of contact", "<AS>": "wait", "<BK>": "back to you", "<KN>": "over to you only", "<AR>": "end of message"]
    private static let abbreviations = [
        "CQ": "C Q", "DE": "from", "K": "over", "KN": "over to you only", "BK": "back to you", "SK": "end of contact", "AR": "end of message",
        "R": "roger", "TU": "thank you", "TNX": "thanks", "TKS": "thanks", "THX": "thanks", "FER": "for", "UR": "your", "U": "you",
        "RST": "report", "NM": "name", "OP": "operator", "HR": "here", "HW": "how do you copy", "CPY": "copy", "ES": "and", "FB": "fine business",
        "OM": "old man", "GM": "good morning", "GA": "good afternoon", "GE": "good evening", "GN": "good night", "GL": "good luck",
        "AGN": "again", "PSE": "please", "PLS": "please", "ABT": "about", "WX": "weather", "RIG": "rig", "ANT": "antenna", "PWR": "power",
        "TEMP": "temperature", "DEG": "degrees", "WID": "with", "WUD": "would", "CUD": "could", "SHUD": "should", "VY": "very", "GUD": "good",
        "CUL": "see you later", "CU": "see you", "HPE": "hope", "HVE": "have", "HV": "have", "WKD": "worked", "WRK": "work", "NR": "number",
        "NBR": "number", "SIG": "signal", "SIGS": "signals", "CONDX": "conditions", "RPT": "repeat", "SRI": "sorry", "YRS": "years",
        "MNI": "many", "STN": "station", "TMW": "tomorrow", "SKED": "schedule", "FM": "from", "HI": "hi", "QTH": "location", "QSO": "contact",
        "QRM": "interference", "QRN": "static", "QSB": "fading", "QRP": "low power", "QRO": "high power", "QRQ": "send faster", "QRS": "send slower",
        "QRT": "closing down", "QRX": "stand by", "QSY": "change frequency", "QSL": "confirmed", "QRZ": "who is calling",
        "QRL": "is this frequency in use",
    ]
}
