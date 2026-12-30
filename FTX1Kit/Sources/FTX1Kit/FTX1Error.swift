import Foundation

public enum FTX1Error: Error, Equatable, LocalizedError {
    case radioNotFound
    case codecNotFound
    case inputNotFound
    case emptyRecording
    /// Audio had started, then stopped arriving.
    case audioStopped
    case portBusy(String)
    case serial(operation: String, errno: Int32)
    case notConnected
    case timeout(command: String)
    /// The radio answered `?;`.
    case rejected(command: String)
    case unexpectedReply(command: String, reply: String)
    case wrongRadio(id: String)
    case wrongModel(expected: String)
    case cannotSendText(String)
    case transmitNotAllowed(String)
    case noPortChosen
    case pttNotConfirmed
    /// A setting needed for sending could not be changed.
    case settingNotConfirmed(String)
    case filterNotConfirmed
    case microphoneAccessDenied
    case audio(operation: String, status: Int32)
    case notInCWMode
    case cannotSend(characters: String)
    case messageNotStored
    /// The radio went to transmit but its power meter never moved.
    case noOutput
    case alreadyTransmitting

    public var errorDescription: String? {
        switch self {
        case .radioNotFound: "No FTX-1 found. Check that it is powered on and connected by USB."
        case .codecNotFound: "The FTX-1's USB audio device was not found."
        case .inputNotFound: "The audio input was not found. Is it plugged in?"
        case .emptyRecording: "There is no sound in the recording."
        case .audioStopped: "Audio from the radio stopped."
        case .portBusy(let path): "\(path) is in use by another program."
        case .serial(let op, let code): "Serial \(op) failed: \(String(cString: strerror(code)))"
        case .notConnected: "Not connected to the radio."
        case .timeout(let command): "The radio did not answer \(command)"
        case .rejected(let command): "The radio rejected \(command)"
        case .unexpectedReply(let command, let reply): "Unexpected reply to \(command): \(reply)"
        case .wrongRadio(let id): "Expected an FTX-1 (ID 0840) but found ID \(id)."
        case .wrongModel(let expected): "The radio that answered is not a \(expected). Check the radio type."
        case .cannotSendText(let name): "The \(name) has no command for sending Morse code."
        case .transmitNotAllowed(let name): "Sending with the \(name) has not been tested. Allow it in the radio settings."
        case .noPortChosen: "Choose the radio's serial port and audio input in the radio settings."
        case .pttNotConfirmed: "The radio did not confirm the PTT change."
        case .settingNotConfirmed(let name): "The radio did not accept the \(name) setting that sending Morse code needs. Nothing was sent."
        case .filterNotConfirmed: "The radio did not take that width."
        case .microphoneAccessDenied: "Audio input access is denied. Allow it in System Settings > Privacy & Security > Microphone."
        case .notInCWMode: "The radio is not in a CW mode, so it cannot send Morse code."
        case .cannotSend(let characters): "These characters cannot be sent: \(characters)"
        case .messageNotStored: "The radio did not store the message, so nothing was sent."
        case .noOutput: "The radio went to transmit but showed no output power."
        case .alreadyTransmitting: "A transmission is already in progress."
        case .audio(let op, let status): "Audio \(op) failed (\(status))."
        }
    }
}
