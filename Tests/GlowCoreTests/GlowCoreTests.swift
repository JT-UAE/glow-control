import Darwin
import Foundation
import Testing
@testable import GlowCore

@Suite struct ProtocolTests {
    @Test func formatsLevelsWithZeroPadding() {
        let cmd = StreamerProtocol.levelsCommand(Levels(warm: 128, cool: 64, amber: 0, master: 255))
        #expect(cmd == "W128C064A000M255")
    }

    @Test func clampsOutOfRangeValues() {
        let cmd = StreamerProtocol.levelsCommand(Levels(warm: -5, cool: 300, amber: 7, master: 1000))
        #expect(cmd == "W000C255A007M255")
    }

    @Test func offIsAllZeros() {
        #expect(StreamerProtocol.levelsCommand(.off) == "W000C000A000M000")
    }

    @Test func mapsPresetSlotsFiveToEightToP1ToP4() {
        let l = Levels(warm: 1, cool: 2, amber: 3, master: 4)
        #expect(StreamerProtocol.levelsCommand(l, saveToPreset: 5) == "W001C002A003M004P1")
        #expect(StreamerProtocol.levelsCommand(l, saveToPreset: 8) == "W001C002A003M004P4")
        #expect(StreamerProtocol.levelsCommand(l, saveToPreset: 9) == "W001C002A003M004")
        #expect(StreamerProtocol.levelsCommand(l, saveToPreset: 4) == "W001C002A003M004")
    }
}

/// A pseudo-terminal pair standing in for a light: the app side opens the slave path
/// through `SerialPort`; the test plays the firmware on the master side.
final class FakeLight {
    let master: Int32
    let slave: Int32
    let path: String

    init() throws {
        var m: Int32 = 0, s: Int32 = 0
        guard openpty(&m, &s, nil, nil, nil) == 0 else { throw POSIXError(.ENODEV) }
        master = m
        slave = s
        path = String(cString: ttyname(s))
        // Raw mode on the master too, so nothing is echoed or translated.
        var t = termios()
        tcgetattr(m, &t)
        cfmakeraw(&t)
        tcsetattr(m, TCSANOW, &t)
    }

    deinit { close(master); close(slave) }

    func readAvailable(timeout: TimeInterval = 1) -> String {
        var out: [UInt8] = []
        let deadline = Date().addingTimeInterval(timeout)
        var pfd = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
        while Date() < deadline {
            if poll(&pfd, 1, 50) > 0 {
                var buf = [UInt8](repeating: 0, count: 256)
                let n = read(master, &buf, buf.count)
                if n > 0 { out += buf[0..<n] }
            } else if !out.isEmpty {
                break
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    func reply(_ text: String) {
        _ = text.withCString { write(master, $0, strlen($0)) }
    }

    /// Answer `SN~` and `FW~` like real firmware, on a background thread.
    func respondToQueries(serial: String, firmware: String) {
        Thread.detachNewThread { [self] in
            for _ in 0..<2 {
                let request = readAvailable(timeout: 3)
                if request.contains("SN~") { reply("\(serial)\r\n") }
                if request.contains("FW~") { reply("\(firmware)\r\n") }
            }
        }
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

@Suite(.serialized) struct SerialPortTests {
    @Test func readsSerialNumberAndFirmware() throws {
        let light = try FakeLight()
        light.respondToQueries(serial: "06161234", firmware: "6")
        let port = try SerialPort(path: light.path)
        defer { port.close() }

        #expect(port.query(StreamerProtocol.serialNumberQuery, timeout: 2) == "06161234")
        #expect(port.query(StreamerProtocol.firmwareQuery, timeout: 2) == "6")
    }

    @Test func skipsBlankLinesBeforeReply() throws {
        let light = try FakeLight()
        Thread.detachNewThread {
            _ = light.readAvailable(timeout: 3)
            light.reply("\r\n\r\nABC\r\n")
        }
        let port = try SerialPort(path: light.path)
        defer { port.close() }
        #expect(port.query("SN~\n", timeout: 2) == "ABC")
    }

    @Test func queryTimesOutWhenLightIsSilent() throws {
        let light = try FakeLight()
        let port = try SerialPort(path: light.path)
        defer { port.close() }
        let start = Date()
        #expect(port.query("SN~\n", timeout: 0.5) == nil)
        #expect(Date().timeIntervalSince(start) < 1.5)
        _ = light
    }

    @Test func sendsLevelCommandBytesExactly() throws {
        let light = try FakeLight()
        let port = try SerialPort(path: light.path)
        defer { port.close() }
        // Read on another thread: sendAndWait drains, which on a pty needs a reader.
        let received = LockedBox("")
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            received.value = light.readAvailable(timeout: 2)
            done.signal()
        }
        #expect(port.sendAndWait(StreamerProtocol.levelsCommand(Levels(warm: 10, cool: 20, amber: 30, master: 40))))
        done.wait()
        #expect(received.value == "W010C020A030M040")
    }

    @Test func writesAfterCloseAreIgnored() throws {
        let light = try FakeLight()
        let port = try SerialPort(path: light.path)
        port.close()
        #expect(port.sendAndWait("W000C000A000M000") == false)
        #expect(port.query("SN~\n", timeout: 0.2) == nil)
    }

    @Test func openingMissingPathThrows() {
        #expect(throws: SerialPortError.self) {
            _ = try SerialPort(path: "/dev/cu.does-not-exist")
        }
    }
}

@Suite struct ScannerTests {
    @Test func scanningDoesNotCrashAndReturnsCalloutPaths() {
        for device in DeviceScanner.allSerialDevices() {
            #expect(device.path.hasPrefix("/dev/cu."))
        }
    }
}
