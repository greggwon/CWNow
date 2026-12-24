import Darwin
import Foundation

/// A raw 8N1 serial port. Not thread-safe; `CATConnection` confines it to one queue.
final class SerialPort {
    private var fd: Int32
    let path: String

    init(path: String, baud: Int) throws {
        self.path = path
        fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else {
            throw errno == EBUSY ? FTX1Error.portBusy(path)
                                 : FTX1Error.serial(operation: "open", errno: errno)
        }
        do {
            // Refuse later opens, so two programs cannot interleave CAT commands.
            try check(ioctl(fd, TIOCEXCL), "exclusive access")
            var options = termios()
            try check(tcgetattr(fd, &options), "configuration")
            cfmakeraw(&options)
            options.c_cflag = tcflag_t(CS8 | CREAD | CLOCAL)
            try check(cfsetspeed(&options, speed_t(baud)), "configuration")
            try check(tcsetattr(fd, TCSANOW, &options), "configuration")
            tcflush(fd, TCIOFLUSH)
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    func close() {
        guard fd >= 0 else { return }
        _ = Darwin.close(fd)
        fd = -1
    }

    func discardInput() { tcflush(fd, TCIFLUSH) }

    /// Sets the control lines, which on some radios key the transmitter.
    func setLines(rts: Bool, dtr: Bool) {
        guard fd >= 0 else { return }
        var on = (rts ? TIOCM_RTS : 0) | (dtr ? TIOCM_DTR : 0), off = (rts ? 0 : TIOCM_RTS) | (dtr ? 0 : TIOCM_DTR)
        _ = ioctl(fd, TIOCMBIC, &off)
        _ = ioctl(fd, TIOCMBIS, &on)
    }

    /// Waits until everything has been sent.
    func drain() { if fd >= 0 { tcdrain(fd) } }

    func write(_ text: String) throws { try write(Array(text.utf8)) }

    func write(_ data: [UInt8]) throws {
        guard fd >= 0 else { throw FTX1Error.notConnected }
        var bytes = data[...]
        while !bytes.isEmpty {
            let count = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                bytes = bytes.dropFirst(count)
            } else if errno == EAGAIN {
                guard try wait(for: POLLOUT, milliseconds: 500) else {
                    throw FTX1Error.serial(operation: "write", errno: ETIMEDOUT)
                }
            } else if errno != EINTR {
                throw FTX1Error.serial(operation: "write", errno: errno)
            }
        }
    }

    /// Returns whatever arrives before the timeout; empty means it timed out.
    func read(timeoutMilliseconds: Int) throws -> [UInt8] {
        guard fd >= 0 else { throw FTX1Error.notConnected }
        guard try wait(for: POLLIN, milliseconds: timeoutMilliseconds) else { return [] }
        var buffer = [UInt8](repeating: 0, count: 256)
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count > 0 { return Array(buffer[..<count]) }
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return [] }
        // Zero bytes after poll reported input means the device went away.
        throw FTX1Error.serial(operation: "read", errno: count == 0 ? ENXIO : errno)
    }

    private func wait(for events: Int32, milliseconds: Int) throws -> Bool {
        var descriptor = pollfd(fd: fd, events: Int16(events), revents: 0)
        let result = poll(&descriptor, 1, Int32(max(0, milliseconds)))
        if result < 0 {
            if errno == EINTR { return false }
            throw FTX1Error.serial(operation: "poll", errno: errno)
        }
        if descriptor.revents & Int16(events) != 0 { return true }
        if result > 0 { throw FTX1Error.serial(operation: "poll", errno: ENXIO) }
        return false
    }

    private func check(_ result: Int32, _ operation: String) throws {
        if result != 0 { throw FTX1Error.serial(operation: operation, errno: errno) }
    }
}
