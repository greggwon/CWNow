import Darwin
import Foundation
import Testing
@testable import FTX1Kit

@Suite struct CATServerTests {
    /// Sends text to a server backed by a simulated radio and returns all it answers within 0.6 s,
    /// and whether it hung up.
    func exchange(_ text: String, with fake: FakeRadio, keyed: Bool = false) async throws -> (reply: String, closed: Bool) {
        let radio = try FTX1(device: FTX1Device(catPortPath: fake.path))
        try await radio.connect()
        if keyed { try await radio.setPTT(true) }
        let (ports, found) = AsyncStream.makeStream(of: UInt16.self)
        let server = try CATServer(port: 0, handler: { (try? await radio.relay($0)) ?? "?;" }, onReady: { found.yield($0) })
        defer { server.stop() }
        var iterator = ports.makeAsyncIterator()
        let port = try #require(await iterator.next())

        let result = await Task.detached { () -> (String, Bool) in
            let client = socket(AF_INET, SOCK_STREAM, 0)
            defer { close(client) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(client, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            var limit = timeval(tv_sec: 0, tv_usec: 600_000)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            _ = text.withCString { write(client, $0, strlen($0)) }
            var reply = "", bytes = [UInt8](repeating: 0, count: 500)
            while true {
                let count = read(client, &bytes, bytes.count)
                guard count > 0 else { return (reply, count == 0 || errno == ECONNRESET) }
                reply += String(decoding: bytes[..<count], as: UTF8.self)
            }
        }.value
        await radio.disconnect()
        return result
    }

    @Test func relaysCommands() async throws {
        let fake = FakeRadio()
        let result = try await exchange("FA;FA014029000;\nFA;ID;ZZ;\n", with: fake)
        #expect(result == ("FA007035000;FA014029000;ID0840;?;", false))
    }

    @Test(arguments: ["TX1;", "TX2;", "MX1;", "KY03;", "AC002;", "PB01;", "VX1;", "PS0;"])
    func refusesToTransmit(command: String) async throws {
        let fake = FakeRadio()
        #expect(try await exchange(command, with: fake).reply == "?;")
        #expect(!fake.log.contains(String(command.dropLast())))
        #expect(fake.transmit == "0")
    }

    @Test func leavesTransmissionsAlone() async throws {
        let fake = FakeRadio()
        #expect(try await exchange("FA014029000;", with: fake, keyed: true).reply == "?;")
        #expect(!fake.log.contains("FA014029000"))
        #expect(try await exchange("TX0;TX;", with: FakeRadio(), keyed: true).reply == "TX0;")
    }

    @Test func hangsUpOnWebPages() async throws {
        let fake = FakeRadio()
        let result = try await exchange("POST / HTTP/1.1\r\nAccept: a;q=1\r\n\r\nFA014029000;", with: fake)
        #expect(result == ("", true))
        #expect(!fake.log.contains("FA014029000"))
    }
}
