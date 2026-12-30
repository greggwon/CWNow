import Foundation

/// Asks a radio what it can tell about itself, for finding out how CWnow works with models that were not tried yet.
///
/// Every command here only reads. None changes a setting, and none transmits: `TX;` asks a Yaesu radio whether it
/// transmits but turns a Kenwood's transmitter on, so it is only for Yaesu.
public enum RadioCheck {
    /// The questions and answers, as text. Nothing else may have the port open.
    public static func run(model: RadioModel, port: String, baud: Int) async -> String {
        var lines = ["Radio chosen: \(model.name)", "Port: \(port.replacingOccurrences(of: "/dev/cu.", with: ""))"]
        // Only the likely speeds, the one chosen first.
        for speed in [baud] + RadioModel.bauds.reversed().filter({ $0 != baud }) {
            let link: SerialLink
            do {
                link = try SerialLink(path: port, baud: speed, raisesRTS: model.raisesRTS)
            } catch {
                return (lines + ["The port could not be opened: \(error.localizedDescription)"]).joined(separator: "\n")
            }
            // Some radios need a moment after the port is opened.
            try? await Task.sleep(for: .milliseconds(200))
            let answers = await identify(model, on: link)
            guard let identity = answers.first(where: { $0.isAnswer }) else {
                lines.append("At \(speed): " + (answers.map(\.text).joined(separator: ", ")))
                link.close()
                continue
            }
            lines.append("At \(speed): \(identity.text)")
            if let warning = mismatch(identity, model) {
                lines.append(warning)
            } else {
                for question in questions(for: model) { lines.append(await ask(question, model, on: link).text) }
            }
            link.close()
            return lines.joined(separator: "\n")
        }
        lines.append("The radio did not answer at any speed.")
        return lines.joined(separator: "\n")
    }

    struct Reply {
        let question: String, answer: String
        var isAnswer: Bool { answer != "no answer" }
        var text: String { "\(question)  ->  \(answer)" }
    }

    private static func identify(_ model: RadioModel, on link: SerialLink) async -> [Reply] {
        guard case .icom(let address, _, _, _) = model.language else { return [await ask("ID;", model, on: link)] }
        // Address 0 is everybody, in case the radio was given another address.
        var replies: [Reply] = []
        for used in [address, 0] {
            replies.append(await ask("19 00", model, address: used, on: link))
            if replies.last!.isAnswer { break }
        }
        return replies
    }

    /// Why to stop asking, or nil if it is the radio that was chosen.
    private static func mismatch(_ identity: Reply, _ model: RadioModel) -> String? {
        if case .icom(let address, _, _, _) = model.language {
            let end = String(format: "19 00 %02X", address)
            return identity.answer.hasSuffix(end) ? nil : "This is not the address of the \(model.name), so nothing more was asked."
        }
        let id = String(identity.answer.dropFirst(2).dropLast())
        guard !model.ids.contains(id) else { return nil }
        let others = RadioModel.allCases.filter { $0.ids.contains(id) }.map(\.name)
        return "This is not the answer of the \(model.name)"
            + (others.isEmpty ? "" : ", but of the " + others.joined(separator: " or ")) + ", so nothing more was asked."
    }

    /// Commands that only read.
    static func questions(for model: RadioModel) -> [String] {
        switch model.language {
        case .yaesu:
            var menus: [String] = []
            switch model {
            // CW memory 3, CAT speed and RTS, break-in type and delay, PC keying.
            case .ft991, .ft991a: menus = ["EX020;", "EX031;", "EX033;", "EX056;", "EX057;", "EX060;"]
            case .ft891: menus = ["EX0506;", "EX0508;", "EX0708;", "EX0712;"]
            default: break
            }
            return ["FA;", "FB;", "MD0;", "IF;", "BI;", "KS;", "KP;", "KR;", "SD;", "NA0;", "SH0;", "GT0;", "SM0;", "RM5;", "RM6;",
                    "PC;", "FT;", "VX;", "TX;", "KM3;", "RI0;"] + menus
        case .kenwood(_, _, let breakIn, let mode):
            var common = ["FA;", "FB;", mode + ";", "KS;", "PC;"] + (breakIn.map { [$0 + ";"] } ?? [])
            switch model {
            case .elecraftK3, .elecraftK4, .elecraftKX2: common += ["BW;", "CW;", "SM;", "TQ;", "OM;", "RVM;"]
            case .qmx: common += ["FW;", "IF;", "TQ;", "VN;"]
            case .ts890s, .ts990s: common += ["IF;", "SL0;", "SH0;", "PT;", "SD;", "SM;", "FV;"]
            default: common += ["IF;", "FW;", "PT;", "SD;", "SM0;", "FV;"]
            }
            return common
        case .icom:
            // Frequency, mode, keyer speed, pitch, power, S meter, squelch, break-in, filter width, transmitting.
            return ["03", "04", "14 0C", "14 09", "14 0A", "15 02", "15 01", "16 47", model == .ic7200 ? "1A 02" : "1A 03", "1C 00"]
        }
    }

    private static func ask(_ question: String, _ model: RadioModel, address: UInt8? = nil, on link: SerialLink) async -> Reply {
        do {
            if case .icom(let usual, _, _, _) = model.language {
                let bytes = question.split(separator: " ").compactMap { UInt8($0, radix: 16) }
                let answer = try await link.exchange(CATRadio.frame(bytes, to: address ?? usual), end: 0xFD) { frame -> String? in
                    // Everything addressed to this program, from any radio. Its own words may come back too.
                    guard let start = frame.lastIndex(of: 0xFE), frame.count > start + 3, frame[start + 1] == 0xE0 else { return nil }
                    let body = Array(frame[(start + 3)...])
                    guard body == [0xFA] || body.starts(with: bytes) else { return nil }
                    return String(format: "from %02X: ", frame[start + 2]) + body.map { String(format: "%02X", $0) }.joined(separator: " ")
                }
                return Reply(question: question, answer: answer)
            }
            let name = String(question.dropLast())
            let answer = try await link.exchange(Array(question.utf8), end: UInt8(ascii: ";")) { frame -> String? in
                let text = String(decoding: frame, as: UTF8.self)
                return ["?", "E", "O"].contains(text) || text.hasPrefix(name.prefix(2)) ? text + ";" : nil
            }
            // A refusal is no identity, but it shows that somebody is there.
            return Reply(question: question, answer: answer)
        } catch {
            return Reply(question: question, answer: "no answer") // In time, or the port went away.
        }
    }
}
