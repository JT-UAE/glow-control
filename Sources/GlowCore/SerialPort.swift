import Darwin
import Foundation

public enum SerialPortError: Error, CustomStringConvertible {
    case open(path: String, errno: Int32)
    case configure(path: String, errno: Int32)

    public var description: String {
        switch self {
        case let .open(path, e): return "Couldn't open \(path): \(String(cString: strerror(e)))"
        case let .configure(path, e): return "Couldn't configure \(path): \(String(cString: strerror(e)))"
        }
    }
}

/// A raw POSIX serial port. All I/O runs on one private queue, so it can be used from any thread.
public final class SerialPort: @unchecked Sendable {
    public let path: String
    private var fd: Int32 = -1
    private let queue: DispatchQueue

    public init(path: String, baudRate: Int = StreamerProtocol.baudRate) throws {
        self.path = path
        self.queue = DispatchQueue(label: "serial:\(path)")

        // O_NONBLOCK so open() doesn't wait for carrier detect; cleared again below.
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw SerialPortError.open(path: path, errno: errno) }

        do {
            try Self.configure(fd: fd, baudRate: baudRate, path: path)
        } catch {
            Darwin.close(fd)
            throw error
        }
        self.fd = fd
    }

    deinit { if fd >= 0 { Darwin.close(fd) } }

    private static func configure(fd: Int32, baudRate: Int, path: String) throws {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) >= 0 else {
            throw SerialPortError.configure(path: path, errno: errno)
        }
        var t = termios()
        guard tcgetattr(fd, &t) == 0 else { throw SerialPortError.configure(path: path, errno: errno) }
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CS8 | CLOCAL | CREAD | HUPCL)
        t.c_cflag &= ~tcflag_t(PARENB | CSTOPB | CRTSCTS)
        // read() returns after at most 0.1 s even when nothing arrives.
        withUnsafeMutableBytes(of: &t.c_cc) { cc in
            cc[Int(VMIN)] = 0
            cc[Int(VTIME)] = 1
        }
        cfsetspeed(&t, speed_t(baudRate))
        guard tcsetattr(fd, TCSANOW, &t) == 0 else { throw SerialPortError.configure(path: path, errno: errno) }
        tcflush(fd, TCIOFLUSH)
    }

    public var isOpen: Bool { queue.sync { fd >= 0 } }

    /// Queue a write and return immediately.
    public func send(_ text: String) {
        queue.async { [self] in _ = writeAll(Array(text.utf8)) }
    }

    /// Write and wait until the bytes have been handed to the driver.
    @discardableResult
    public func sendAndWait(_ text: String) -> Bool {
        queue.sync { writeAll(Array(text.utf8)) && tcdrain(fd) == 0 }
    }

    /// Send a command and wait for one non-empty reply line.
    public func query(_ command: String, timeout: TimeInterval = 1.5) -> String? {
        queue.sync {
            guard fd >= 0 else { return nil }
            tcflush(fd, TCIFLUSH)
            guard writeAll(Array(command.utf8)) else { return nil }
            let deadline = Date().addingTimeInterval(timeout)
            var line: [UInt8] = []
            var byte: UInt8 = 0
            while Date() < deadline {
                let n = Darwin.read(fd, &byte, 1)
                if n == 1 {
                    if byte == UInt8(ascii: "\n") {
                        let text = String(decoding: line, as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty { return text }
                        line.removeAll()
                    } else {
                        line.append(byte)
                    }
                } else if n < 0, errno != EINTR, errno != EAGAIN {
                    return nil
                }
            }
            return nil
        }
    }

    public func close() {
        queue.sync {
            if fd >= 0 { Darwin.close(fd); fd = -1 }
        }
    }

    private func writeAll(_ bytes: [UInt8]) -> Bool {
        guard fd >= 0 else { return false }
        var offset = 0
        while offset < bytes.count {
            let n = bytes.withUnsafeBufferPointer { buf in
                Darwin.write(fd, buf.baseAddress! + offset, bytes.count - offset)
            }
            if n > 0 { offset += n; continue }
            if n < 0, errno == EINTR || errno == EAGAIN { continue }
            return false
        }
        return true
    }

    /// The ATmega32u4 "1200-baud touch": opening and closing the port at 1200 baud
    /// makes the board reboot into its bootloader for a firmware upload.
    public static func touchForBootloader(path: String) throws {
        let port = try SerialPort(path: path, baudRate: 1200)
        port.close()
    }
}
