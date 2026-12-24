import Foundation
import Network

/// Lets other programs on this Mac control the radio while this one holds its CAT port.
///
/// Clients connect to 127.0.0.1 and exchange ordinary CAT commands: `FA;` is answered
/// `FA007029000;`, a set command is silent, and anything refused is answered `?;`.
/// Commands that would transmit or switch the radio off are refused.
public final class CATServer: Sendable {
    public static let defaultPort: UInt16 = 4540

    /// Answers one command, given without its semicolon.
    public typealias Handler = @Sendable (String) async -> String

    private let listener: NWListener
    private let queue = DispatchQueue(label: "FTX1Kit.CATServer")

    /// - Parameter onFailure: called if the port cannot be opened, for example because it is in use.
    public init(port: UInt16 = CATServer.defaultPort, handler: @escaping Handler,
                onReady: @escaping @Sendable (UInt16) -> Void = { _ in },
                onFailure: @escaping @Sendable (Error) -> Void = { _ in }) throws {
        let parameters = NWParameters.tcp
        // Only this Mac can connect.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready: onReady(listener?.port?.rawValue ?? port)
            case .failed(let error): onFailure(error)
            default: break
            }
        }
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            Task {
                await Self.serve(connection, handler)
                connection.cancel()
            }
        }
        listener.start(queue: queue)
    }

    public func stop() { listener.cancel() }

    deinit { stop() }

    private static func serve(_ connection: NWConnection, _ handler: Handler) async {
        var pending: [UInt8] = []
        while let data = await receive(connection) {
            pending += data
            while let end = pending.firstIndex(of: UInt8(ascii: ";")) {
                let command = String(decoding: pending[..<end], as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                pending.removeSubrange(...end)
                // Anything else is not a CAT client. It could be a web page posting to this port.
                guard isWellFormed(command) else { return }
                let reply = mayRelay(command) ? await handler(command) : "?;"
                if !reply.isEmpty { connection.send(content: Data(reply.utf8), completion: .idempotent) }
            }
            if pending.count > 200 { return }
        }
    }

    private static func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                continuation.resume(returning: data.flatMap { $0.isEmpty ? nil : $0 })
            }
        }
    }

    static func isWellFormed(_ command: String) -> Bool {
        let bytes = Array(command.utf8)
        return (2...60).contains(bytes.count) && bytes.allSatisfy { (0x20...0x7e).contains($0) }
            && bytes.prefix(2).allSatisfy { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) }
    }

    /// False for commands that can key the transmitter, or switch the radio off.
    static func mayRelay(_ command: String) -> Bool {
        switch command.prefix(2) {
        // Transmit, MOX, message keyer, antenna tuner, voice messages, VOX, power switch.
        case "TX", "MX", "KY", "AC", "PB", "VX", "PS":
            command.count == 2 || ["TX0", "MX0", "KY00", "VX0"].contains(command)
        default: true
        }
    }
}
