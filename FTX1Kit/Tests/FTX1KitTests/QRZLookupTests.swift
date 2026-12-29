import Foundation
import Synchronization
import Testing
@testable import FTX1Kit

@Suite struct QRZLookupTests {
    /// Answers like QRZ, and notes what it was asked.
    final class FakeQRZ: Sendable {
        let asked = Mutex<[String]>([])
        /// How many lookups a session lasts.
        let lookups: Int
        let left = Mutex(0)
        init(lookups: Int = 100) { self.lookups = lookups }

        @Sendable func answer(_ request: URLRequest) async throws -> Data {
            if request.url?.host() == "callook.info" {
                asked.withLock { $0.append("callook") }
                guard request.url?.path() == "/W1AW/json" else { return Data(#"{"status":"INVALID"}"#.utf8) }
                return Data(#"{"status":"VALID","name":"ARRL HQ","address":{"line2":"NEWINGTON, CT 06111"},"location":{"gridsquare":"FN31pr"}}"#.utf8)
            }
            #expect(request.url?.scheme == "https" && request.url?.query == nil && request.httpMethod == "POST")
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            asked.withLock { $0.append(body) }
            func xml(_ inside: String) -> Data {
                Data("<?xml version=\"1.0\"?><QRZDatabase version=\"1.34\" xmlns=\"http://xmldata.qrz.com\">\(inside)</QRZDatabase>".utf8)
            }
            let end = body.contains("free") ? "non-subscriber" : "Wed Jan 1 12:34:03 2031"
            let session = "<Session><Key>abc123</Key><Count>1</Count><SubExp>\(end)</SubExp></Session>"
            if body.contains("username=") {
                if body.contains("password=busy") { return xml("<Session><Error>Too many connections</Error></Session>") }
                guard body.contains("password=p%26s%3Bs%20%C3%A9&") else {
                    return xml("<Session><Error>Username/password incorrect </Error></Session>")
                }
                left.withLock { $0 = lookups }
                return xml(session)
            }
            guard left.withLock({ $0 -= 1; return $0 >= 0 }) else { return xml("<Session><Error>Session Timeout</Error></Session>") }
            if body.contains("callsign=N9PIC") { return xml("<Callsign><call>N9PIC</call></Callsign>\(session)") }
            guard body.contains("callsign=N9XTA") else { return xml("<Session><Error>Not found: X</Error><Key>abc123</Key></Session>") }
            return xml("""
                <Callsign><call>N9XTA</call><fname>Ann</fname><name>Sample &amp; Co</name><addr2>Reno</addr2><state>NV</state>
                <country>United States</country><grid>DM09</grid><image>http://cdn.example/n9xta.jpg</image><new/></Callsign>\(session)
                """)
        }
    }

    private func lookup(_ fake: FakeQRZ, password: String = "p&s;s é") async -> QRZLookup {
        let lookup = QRZLookup(agent: "test", pause: .zero, fetch: fake.answer)
        await lookup.use(.init(username: "K5XYZ", password: password))
        return lookup
    }

    @Test func findsStationOnce() async throws {
        let fake = FakeQRZ(), lookup = await lookup(fake)
        let station = try await lookup.station("n9xta/4")
        #expect(station == QRZStation(callsign: "N9XTA", name: "Ann Sample & Co", place: "Reno, NV, United States", grid: "DM09",
                                      image: URL(string: "https://cdn.example/n9xta.jpg")))
        #expect(try await lookup.station("N9XTA") == station)
        #expect(try await lookup.station("K6ABC") == nil)
        #expect(try await lookup.station("K6ABC") == nil)
        // One login and one question each, and callook for the American one that QRZ does not know.
        #expect(fake.asked.withLock { $0.count } == 4)
        #expect(await lookup.subscription?.contains("2031") == true)
    }

    @Test func logsInAgainWhenSessionEnds() async throws {
        let fake = FakeQRZ(lookups: 1), lookup = await lookup(fake)
        #expect(try await lookup.station("K6ABC") == nil)
        #expect(try await lookup.station("N9XTA")?.grid == "DM09")
        #expect(fake.asked.withLock { $0.count { $0.contains("username=") } } == 2)
    }

    /// A wrong password is tried once, not for every station heard.
    @Test func doesNotRepeatRefusedLogin() async throws {
        let fake = FakeQRZ(), lookup = await lookup(fake, password: "wrong")
        for _ in 0..<3 {
            await #expect(throws: QRZError.refused("Username/password incorrect")) { try await lookup.station("N9XTA") }
        }
        #expect(fake.asked.withLock { $0.count { $0 != "callook" } } == 1)
        await lookup.use(.init(username: "K5XYZ", password: "p&s;s é"))
        #expect(try await lookup.station("N9XTA") != nil)
    }

    @Test func needsAccount() async {
        let lookup = QRZLookup(agent: "test", pause: .zero, fetch: FakeQRZ().answer)
        await #expect(throws: QRZError.noAccount) { try await lookup.station("N9XTA") }
    }

    @Test func remembersUnknownForeignStation() async throws {
        let fake = FakeQRZ(), lookup = await lookup(fake)
        for _ in 0..<3 { #expect(try await lookup.station("DL1ABC") == nil) }
        #expect(fake.asked.withLock { $0.count } == 2 && !fake.asked.withLock { $0.contains("callook") })
    }

    /// American stations need no login, and are found while QRZ refuses.
    @Test(arguments: [nil, "wrong", "busy"]) func findsAmericanStationWithoutQRZ(password: String?) async throws {
        let lookup = if let password { await lookup(FakeQRZ(), password: password) } else { QRZLookup(agent: "test", pause: .zero, fetch: FakeQRZ().answer) }
        let problem: QRZError = switch password {
        case nil: .noAccount
        case "busy": .refused("Too many connections")
        default: .refused("Username/password incorrect")
        }
        #expect(try await lookup.station("W1AW/4") == QRZStation(callsign: "W1AW", name: "ARRL HQ", place: "NEWINGTON, CT 06111", grid: "FN31pr", problem: problem))
        await #expect(throws: QRZError.self) { try await lookup.station("DL1ABC") }
    }

    /// Without a subscription, a missing picture may only be kept back.
    @Test(arguments: [("K5XYZ", true), ("free", false)]) func tellsWhetherThereIsNoPicture(username: String, isKnown: Bool) async throws {
        let lookup = QRZLookup(agent: "test", pause: .zero, fetch: FakeQRZ().answer)
        await lookup.use(.init(username: username, password: "p&s;s é"))
        #expect(try await lookup.station("N9PIC")?.hasNoImage == isKnown)
        #expect(try await lookup.station("N9XTA")?.hasNoImage == false)
        let unknown = try await lookup.station("W1AW")
        #expect(unknown?.isOnQRZ == false && unknown?.problem == nil)
    }

    @Test func asksOnceForManyViews() async throws {
        let fake = FakeQRZ(), lookup = await lookup(fake)
        await withTaskGroup { group in
            for call in ["N9XTA", "DL1ABC", "N9XTA", "DL1ABC", "N9XTA"] { group.addTask { _ = try? await lookup.station(call) } }
        }
        #expect(fake.asked.withLock { $0.count } == 3) // One login too.
    }

    @Test func stopsAtHourlyLimit() async throws {
        let fake = FakeQRZ(), lookup = QRZLookup(agent: "test", pause: .zero, hourlyLimit: 2, fetch: fake.answer)
        await lookup.use(.init(username: "K5XYZ", password: "p&s;s é"))
        for call in ["DL1ABC", "DL2ABC", "DL3ABC", "DL4ABC", "DL3ABC"] { _ = try? await lookup.station(call) }
        #expect(fake.asked.withLock { $0.count } == 3)
        #expect(try await lookup.station("DL1ABC") == nil) // Known already.
    }

    @Test func pausesBetweenQuestions() async throws {
        let lookup = QRZLookup(agent: "test", pause: .milliseconds(100), fetch: FakeQRZ().answer)
        await lookup.use(.init(username: "K5XYZ", password: "p&s;s é"))
        let time = try await ContinuousClock().measure { for call in ["DL1ABC", "DL2ABC"] { _ = try await lookup.station(call) } }
        #expect(time >= .milliseconds(200))
    }

    @Test(arguments: [("W1AW/4", "W1AW"), ("VE3/W5GGW", "W5GGW"), ("w5ggw", "W5GGW"), ("K5XYZ/QRP", "K5XYZ")])
    func findsHomeCall(call: String, home: String) { #expect(QRZLookup.homeCall(call) == home) }
}
