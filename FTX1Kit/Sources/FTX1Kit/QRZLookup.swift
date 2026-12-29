import Foundation
import MorseKit

/// What QRZ.com knows about a station.
public struct QRZStation: Sendable, Equatable {
    public var callsign = ""
    public var name = ""
    /// City, state and country, as far as given.
    public var place = ""
    public var grid = ""
    /// The main picture on its page. QRZ gives it only to subscribers.
    public var image: URL?
    /// QRZ says that it has no main picture. False if QRZ was not asked, or keeps it from those without a subscription.
    public var hasNoImage = false
    /// False if only callook.info knows the station.
    public var isOnQRZ = true
    /// Why QRZ could not be asked. The rest is then from callook.info.
    public var problem: QRZError?
}

public enum QRZError: LocalizedError, Equatable {
    case noAccount
    /// QRZ did not accept the login. In its own words.
    case refused(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .noAccount: "Enter your QRZ username and password in CWnow > Settings…, QRZ."
        case .refused(let reason): "QRZ did not accept the login: \(reason)"
        case .failed(let reason): "QRZ: \(reason)"
        }
    }
}

/// Looks up stations with QRZ's XML service, which needs the user's QRZ account,
/// and those of the USA also with callook.info, which needs none.
/// Easy on QRZ: every answer is kept, so that each station is asked for only once while the app runs,
/// questions go one after another with a pause between, and there is a limit for each hour.
public actor QRZLookup {
    public struct Account: Sendable, Equatable {
        public var username: String, password: String
        public init(username: String, password: String) { (self.username, self.password) = (username, password) }
    }

    private static let service = URL(string: "https://xmldata.qrz.com/xml/current/")!
    private let agent: String
    private let fetch: @Sendable (URLRequest) async throws -> Data
    private var account: Account?
    private var key: String?
    /// Why logging in is pointless until the account is changed. Trying again and again might get it locked.
    private var refusal: QRZError?
    /// When to try again. Nil for a wrong password.
    private var refusalEnds: Date?
    private var answers: [String: QRZStation?] = [:]
    /// What failed, or was found elsewhere, and until when to leave it at that.
    private var recent: [String: (result: Result<QRZStation?, any Error>, until: Date)] = [:]
    private var pending: [String: Task<QRZStation?, any Error>] = [:]
    private var last: Task<QRZStation?, any Error>?
    private let pause: Duration, hourlyLimit: Int
    private var nextQuestion = ContinuousClock.now
    private var questions: [Date] = []
    /// When the subscription ends, or `non-subscriber`. Nil before the first login.
    public private(set) var subscription: String?

    public init(agent: String, pause: Duration = .seconds(1), hourlyLimit: Int = 60, fetch: @escaping @Sendable (URLRequest) async throws -> Data = { try await URLSession.shared.data(for: $0).0 }) {
        self.agent = agent
        self.pause = pause
        self.hourlyLimit = hourlyLimit
        self.fetch = fetch
    }

    public func use(_ account: Account?) {
        guard account != self.account else { return }
        self.account = account
        (key, refusal, subscription) = (nil, nil, nil)
        answers = [:]
        recent = [:]
    }

    /// Logs in anew, to check the account. Returns the end of the subscription, or `non-subscriber`.
    public func logIn() async throws -> String {
        guard let account, !account.username.isEmpty, !account.password.isEmpty else { throw QRZError.noAccount }
        if let refusal {
            if refusalEnds.map({ $0 > .now }) ?? true { throw refusal }
            self.refusal = nil
        }
        let answer = try await ask(["username": account.username, "password": account.password, "agent": agent])
        guard account == self.account else { throw QRZError.failed("The account was changed meanwhile.") }
        guard let key = answer.session["Key"] else {
            let reason = answer.session["Error"] ?? "no reason given"
            let error = QRZError.refused(reason)
            refusal = error
            // Anything else, such as too many connections, passes.
            refusalEnds = reason.lowercased().contains("password") ? nil : .now + 300
            throw error
        }
        self.key = key
        subscription = answer.session["SubExp"] ?? ""
        return subscription!
    }

    /// Nil if there is no such station. That is remembered, unlike a failure, which says nothing about the station.
    public func station(_ callsign: String) async throws -> QRZStation? {
        let call = Self.homeCall(callsign)
        if let known = answers[call] { return known }
        if let recent = recent[call], recent.until > .now { return try recent.result.get() }
        if let pending = pending[call] { return try await pending.value }
        // A task of its own: it goes on for the next time even if nobody waits for it any more.
        let search = Task { [last] in
            _ = await last?.result
            return try await find(call)
        }
        pending[call] = search
        last = search
        defer { pending[call] = nil }
        return try await search.value
    }

    private func find(_ call: String) async throws -> QRZStation? {
        let isAmerican = call.wholeMatch(of: /(A[A-L]|[KNW][A-Z]?)[0-9][A-Z]{1,3}/) != nil
        do {
            if let station = try await askQRZ(call) { return station }
        } catch {
            guard isAmerican, var station = try? await askCallook(call) else {
                recent[call] = (.failure(error), .now + 120)
                throw error
            }
            station.problem = error as? QRZError ?? .failed(error.localizedDescription)
            // Not kept for long, as QRZ knows more.
            recent[call] = (.success(station), .now + 600)
            return station
        }
        guard isAmerican, var station = try? await askCallook(call) else { return nil }
        station.isOnQRZ = false
        answers[call] = station
        return station
    }

    /// The licence data of the FCC.
    private func askCallook(_ call: String) async throws -> QRZStation? {
        struct Answer: Decodable {
            struct Address: Decodable { var line2: String? }
            struct Location: Decodable { var gridsquare: String? }
            var status: String, name: String?, address: Address?, location: Location?
        }
        let request = URLRequest(url: URL(string: "https://callook.info/\(call)/json")!, timeoutInterval: 15)
        let answer = try JSONDecoder().decode(Answer.self, from: try await fetch(request))
        guard answer.status == "VALID" else { return nil }
        return QRZStation(callsign: call, name: answer.name ?? "", place: answer.address?.line2 ?? "",
                          grid: answer.location?.gridsquare ?? "")
    }

    private func askQRZ(_ call: String) async throws -> QRZStation? {
        for attempt in 0..<2 {
            if key == nil { _ = try await logIn() }
            guard let key else { throw QRZError.noAccount }
            questions.removeAll { $0 < .now - 3600 }
            guard questions.count < hourlyLimit else { throw QRZError.failed("enough lookups for this hour") }
            questions.append(.now)
            let answer = try await ask(["s": key, "callsign": call])
            if let fields = answer.callsign {
                var station = Self.station(from: fields)
                let isSubscriber = !["", "non-subscriber"].contains(subscription ?? "")
                station.hasNoImage = isSubscriber && fields["image"] == nil
                answers[call] = station
                return station
            }
            let error = answer.session["Error"] ?? "no answer about \(call)"
            if error.lowercased().hasPrefix("not found") {
                answers[call] = QRZStation?.none
                return nil
            }
            // Without a key the session is over. They last a few hours.
            guard attempt == 0, answer.session["Key"] == nil else { throw QRZError.failed(error) }
            self.key = nil
        }
        throw QRZError.failed("the session ended at once")
    }

    /// `W1AW/4` and `VE3/W5GGW` without the part that says where: that is how QRZ lists them.
    public static func homeCall(_ callsign: String) -> String {
        let call = callsign.uppercased().trimmingCharacters(in: .whitespaces)
        let parts = call.split(separator: "/").map(String.init)
        return parts.filter(CWDecoder.isCallsign).max { $0.count < $1.count } ?? call
    }

    /// In the body of the request, so that the password does not end up in anybody's list of addresses.
    private func ask(_ values: [String: String]) async throws -> QRZAnswer {
        var request = URLRequest(url: Self.service, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.httpBody = Data(values.map { $0.key + "=" + $0.value.addingPercentEncoding(withAllowedCharacters: plain)! }
            .sorted().joined(separator: "&").utf8)
        let turn = max(.now, nextQuestion)
        nextQuestion = turn + pause
        try? await Task.sleep(until: turn)
        let data: Data
        do { data = try await fetch(request) } catch { throw QRZError.failed(error.localizedDescription) }
        guard let answer = QRZAnswer(data) else { throw QRZError.failed("the answer was not understood") }
        return answer
    }

    private static func station(from fields: [String: String]) -> QRZStation {
        var station = QRZStation()
        station.callsign = fields["call"] ?? ""
        station.name = [fields["fname"], fields["name"]].compactMap(\.self).joined(separator: " ")
        station.place = [fields["addr2"], fields["state"], fields["country"]].compactMap(\.self).joined(separator: ", ")
        station.grid = fields["grid"] ?? ""
        if let image = fields["image"], var parts = URLComponents(string: image) {
            if parts.scheme == "http" { parts.scheme = "https" } // The system blocks the other.
            station.image = parts.scheme == "https" ? parts.url : nil
        }
        return station
    }
}

/// The two parts of an answer, each as names and values. Empty values are left out.
struct QRZAnswer {
    private(set) var session: [String: String] = [:]
    private(set) var callsign: [String: String]?

    init?(_ data: Data) {
        let reader = Reader(), parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), let session = reader.parts["Session"] else { return nil }
        self.session = session
        callsign = reader.parts["Callsign"]
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var parts: [String: [String: String]] = [:]
        private var part: String?, text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            text = ""
            if ["Session", "Callsign"].contains(name) {
                part = name
                parts[name] = [:]
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == part { part = nil; return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let part, !value.isEmpty { parts[part]?[name] = value }
            text = ""
        }
    }
}
