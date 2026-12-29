import Foundation

/// Judges how much a run of letters looks like something an operator would send.
/// Costs are negative log probabilities, so lower is more plausible.
struct CWLanguage: Sendable {
    static let shared = CWLanguage()

    /// Words on either list, and those particular to CW.
    private let words: Set<String>
    private let cwWords: Set<String>
    private let prefixes: Set<String>
    private let dictionary = EnglishDictionary()
    /// Letter-pair costs inside words; `^` starts a word and `$` ends one.
    private let pairs: [[Double]]

    private static let listedWordCost = 6.5
    private static let everydayWordCost = 8.0
    private static let dictionaryWordCost = 11.0
    private static let unlistedCost = 2.5
    /// Said in nearly every contact.
    private static let everyday = Set("CQ DE K R TU 5NN 599 73 ES UR OM TNX RST NAME QTH HW = HR IS SK FB".split(separator: " ").map(String.init))
    private static let everydayCost = 4.5

    private init() {
        cwWords = Set(Self.vocabulary.split(whereSeparator: \.isWhitespace).map(String.init))
        let list = Array(cwWords) + EverydayWords.text.split(whereSeparator: \.isWhitespace).map(String.init)
        words = Set(list)
        prefixes = Set(list.flatMap { word in (1...word.count).map { String(word.prefix($0)) } })
        var counts = [[Double]](repeating: [Double](repeating: 0.4, count: 28), count: 28)
        // Only over the CW words: everyday English would make HR and the like look wrong.
        for word in cwWords where word.allSatisfy({ $0.isASCII && $0.isLetter }) {
            var previous = 26
            for letter in word.utf8 {
                counts[previous][Int(letter) - 65] += 1
                previous = Int(letter) - 65
            }
            counts[previous][27] += 1
        }
        pairs = counts.map { row in
            let total = row.reduce(0, +)
            return row.map { min(-log($0 / total), 4.5) }
        }
    }

    /// Cost of a complete word.
    func cost(ofWord word: String) -> Double {
        if Self.everyday.contains(word) { return Self.everydayCost }
        if words.contains(word) { return cwWords.contains(word) ? Self.listedWordCost : Self.everydayWordCost }
        if dictionary.contains(word) { return min(Self.dictionaryWordCost, spelling(word, complete: true)) }
        if let last = word.last, "?.,=".contains(last), word.count > 1 {
            return 2.5 + cost(ofWord: String(word.dropLast()))
        }
        let digits = word.utf8.count { (48...57).contains($0) }
        if digits == word.utf8.count { return 4 + 2.5 * Double(word.count) }
        // Fragments such as "E", "TT" and "EI" are what mistimed code turns into.
        let fragment = word.count == 1 ? 6.0 : word.count == 2 ? 3 : 0
        let repeats = word.count > 1 && word.allSatisfy({ "ETI".contains($0) }) ? 4.0 : 0
        let spelled = spelling(word, complete: true)
        if digits > 0, Self.looksLikeCallsign(word) { return min(spelled, 5 + 2.6 * Double(word.count)) }
        return spelled + fragment + repeats
    }

    /// Cost so far of a word that may continue.
    func cost(ofStart start: String) -> Double {
        let spelled = spelling(start, complete: false)
        if prefixes.contains(start) { return min(spelled, 3 + 0.6 * Double(start.count)) }
        // Three letters or fewer start some word or other anyway.
        return start.count > 3 && dictionary.hasWord(startingWith: start) ? min(spelled, 5 + 0.7 * Double(start.count)) : spelled
    }

    private func spelling(_ word: String, complete: Bool) -> Double {
        var total = Self.unlistedCost
        var previous = 26
        for byte in word.utf8 {
            switch byte {
            case 65...90:
                total += pairs[previous][Int(byte) - 65]
                previous = Int(byte) - 65
            case 48...57: total += 3.8; previous = 26
            case UInt8(ascii: "/"), UInt8(ascii: "?"), UInt8(ascii: "="): total += 4.5; previous = 26
            case UInt8(ascii: "*"): total += 16; previous = 26
            default: total += 6; previous = 26
            }
        }
        return total + (complete && previous < 26 ? pairs[previous][27] : 0)
    }

    func isListed(_ word: String, atLeast length: Int = 3) -> Bool { word.count >= length && words.contains(word) }
    func startsListedWord(_ start: String) -> Bool { prefixes.contains(start) }

    /// Whether a word is on the list, a callsign or a number.
    func isKnown(_ word: String) -> Bool {
        words.contains(word) || Self.looksLikeCallsign(word) || word.allSatisfy(\.isNumber)
    }

    /// Follows a callsign that may well be wrong.
    static let doubt = "(?)"
    static func withoutDoubt(_ word: String) -> String {
        word.hasSuffix(doubt) ? String(word.dropLast(doubt.count)) : word
    }

    /// Never true of a doubtful word, which is in small letters.
    static func looksLikeCallsign(_ word: String) -> Bool {
        guard !word.contains(where: \.isLowercase) else { return false }
        let parts = word.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let base = parts[0]
        guard parts.count <= 2, parts.count == 1 || (1...2).contains(parts[1].count) || parts[1] == "QRP" else { return false }
        guard (3...7).contains(base.count), let digit = base.lastIndex(where: \.isNumber) else { return false }
        let suffix = base[base.index(after: digit)...], prefix = base[..<digit]
        return (1...3).contains(suffix.count) && suffix.allSatisfy(\.isLetter)
            && prefix.contains(where: \.isLetter)
            // Three only with a digit, as in 3DA0RU: DEW1AW is DE and W1AW run together.
            && (1...(prefix.contains(where: \.isNumber) ? 3 : 2)).contains(prefix.count)
    }

    private static let vocabulary = """
    CQ DE K KN AR SK BK BT R TU TNX TKS TNKS THX QSL QSO QRZ QRL QRM QRN QRP QRO QRS QRQ QRT QRV QRX QSB QSY \
    QTH QRG RST UR URS RPT RPRT NAME NM OP HR HW CPY COPY ES FB OM YL XYL HI GM GA GE GN GD GL 73 72 88 599 \
    579 589 559 569 449 5NN 57N 55N 56N 58N 44N 5W 10W 15W 20W 25W 50W 100W 200W 500W KW WATTS WATT PWR RIG \
    ANT ANTENNA DIPOLE DPL VERT VERTICAL YAGI BEAM LOOP EFHW WIRE ENDFED LONGWIRE TOWER FT FEET HIGH UP WX \
    TEMP DEG F C SUNNY CLOUDY RAIN RAINY SNOW SNOWY WINDY WIND COLD HOT WARM COOL CLEAR FAIR STORM ICE FOG \
    AGE YRS YR YEARS YEAR OLD BEEN HAM HAMS SINCE LICENSED LIC RETIRED RTD WORK WORKED WKD WRK JOB FER FOR \
    FM FROM TEST CONTEST DX DXCC POTA SOTA PARK SUMMIT IOTA CWT SKCC FISTS NAQCC NR NBR SOLID SOLD AGN AGAIN \
    PSE PLS PLEASE CALL CALLING CLG CUL CU LATER SN SOON HPE HOPE HVE HAVE HV WL WILL WUD WOULD CUD COULD \
    SHUD SHOULD ABT ABOUT VY VERY GUD GOOD GREAT GRT NICE BAND BANDS COND CONDX SIG SIGS SIGNAL SIGNALS \
    STRONG WEAK LOUD NOISE NOISY FADING STATION STN KEY KEYER PADDLE PADDLES STRAIGHT BUG KEYS CW SSB FT8 \
    RADIO RIGS XCVR TRANSCEIVER AMP TUNER HOMEBREW HB KIT BUILT BUILD ELECRAFT KENWOOD ICOM YAESU FLEX K3 KX2 \
    W1AW W1AW/0 W1AW/1 W1AW/2 W1AW/3 W1AW/4 W1AW/5 W1AW/6 W1AW/7 W1AW/8 W1AW/9 250 \
    KX3 K4 TS IC FTX1 METERS METER M MHZ KHZ BACK BCK COMPUTER PC LOG LOGGED EQSL LOTW BURO DIRECT CARD INFO \
    SUM MNI MANY MUCH MORE MOST LITTLE BIT LONG SHORT TIME DAY DAYS NIGHT MORNING AFTERNOON EVENING TODAY \
    TONIGHT TOMORROW YESTERDAY WEEK WEEKS MONTH MONTHS WEEKEND SPRING SUMMER FALL WINTER JAN FEB MAR APR MAY \
    JUN JUL AUG SEP OCT NOV DEC JANUARY MONDAY TUESDAY WEDNESDAY THURSDAY FRIDAY SATURDAY SUNDAY CHRISTMAS \
    XMAS MX HNY HNY2U HOLIDAY HOLIDAYS NEW MERRY HAPPY THE THAT THIS THESE THOSE THERE THEIR THEY THEM THEN THAN A AN AND \
    ANY ALL ALSO ALWAYS AM ARE AS AT BE BECAUSE BEFORE AFTER BEST BETTER BIG BOTH BUT BUY BY CAME CAN CANT CAR \
    CITY COME COMING COUNTRY COUNTY DID DIDNT DO DOES DOG DOGS CAT DOING DONE DONT DOWN DRIVE EACH EARLY EAST \
    EAT ELSE END ENJOY ENJOYED ENJOYING EVEN EVER EVERY FAMILY FAR FARM FAST FEEL FEW FIND FINE FIRST FOUND \
    FRIEND FRIENDS FULL FUN GET GETS GETTING GIVE GO GOES GOING GONE GOT HAD HALF HAND HARD HAS HE HEAR HEARD \
    HEARING HELLO HELP HER HERE HIM HIS HOME HOT HOUR HOURS HOUSE HOW I IF IM IN INTO IS ISNT IT ITS JUST KEEP \
    KIDS KIND KNOW LAKE LAST LEARN LEARNING LEFT LESS LET LIFE LIKE LINE LISTEN LISTENING LIVE LIVING LOOK \
    LOOKING LOST LOT LOTS LOVE LOW MADE MAKE MAKING MAN ME MEET MEN MET MILE MILES MIN MINS MINUTES MISS MOUNTAIN \
    MOVE MOVED MY NEAR NEED NEVER NEXT NO NONE NORTH NOT NOTHING NOW OF OFF OFTEN OK ON ONCE ONE ONLY OPEN OR \
    OTHER OUR OUT OUTSIDE OVER OWN PART PAST PEOPLE PLACE PLAN PLAY PRETTY PROBLEM PUT QUITE RAN READ READY \
    REAL REALLY REST RIGHT RIVER ROOM RUN RUNNING SAID SAME SAW SAY SCHOOL SEA SEE SEEN SEND SENDING SENT SHACK \
    SHE SIDE SMALL SO SOME SOMETHING SON SOUTH SPEED START STARTED STATE STAY STILL STOP SURE TAKE TAKING TALK \
    TELL THANK THANKS THING THINGS THINK THO THOUGHT THROUGH THRU TILL TO TOLD TOO TOOK TOP TOWN TREE TREES \
    TRIP TRY TRYING TWO THREE FOUR FIVE SIX SEVEN EIGHT NINE TEN UNDER UNTIL US USE USED USING VISIT WAIT WALK \
    WANT WAS WATER WAY WE WELL WENT WERE WEST WHAT WHEN WHERE WHICH WHILE WHO WHY WIFE WITH WID WITHOUT WONT \
    WORKING WORLD WRITE YES YET YOU YOUR U R B4 HEE = <SK> <BK> <AS> + JOHN JIM BOB BILL MIKE DAVE TOM \
    DAN STEVE RON KEN RICH JOE JACK FRANK GEORGE PAUL MARK GARY LARRY DON ED AL ROB SCOTT BRIAN KEVIN JEFF GREG \
    CHRIS DOUG PETE PHIL RAY ROGER TIM TONY WAYNE MARY TX CA AZ NM NV UT CO WA OR ID MT WY ND SD NE KS OK MN IA \
    MO AR LA WI IL MI IN OH KY TN MS AL GA FL SC NC VA WV MD DE PA NJ NY CT RI MA VT NH ME ON BC AB USA
    """
}
