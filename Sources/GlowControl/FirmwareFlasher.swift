import Foundation
import GlowCore
import Observation

/// Uploads a firmware .hex to a light with a native (Apple Silicon) avrdude.
@Observable @MainActor
final class FirmwareFlasher {
    var hexPath: String?
    private(set) var avrdudePath: String?
    private(set) var log = ""
    private(set) var isRunning = false

    /// Where the original vendor app keeps its firmware file, if it's still installed.
    static let legacyHexLocation = "/Applications/GLP-Streamer.app/Contents/macavrdude/ledtest5e.ino.hex"

    init() {
        refreshAvrdude()
        if let saved = UserDefaults.standard.string(forKey: "firmware.hexPath"),
           FileManager.default.fileExists(atPath: saved) {
            hexPath = saved
        } else if FileManager.default.fileExists(atPath: Self.legacyHexLocation) {
            hexPath = Self.legacyHexLocation
        }
    }

    func setHexPath(_ path: String) {
        hexPath = path
        UserDefaults.standard.set(path, forKey: "firmware.hexPath")
    }

    func refreshAvrdude() {
        avrdudePath = ["/opt/homebrew/bin/avrdude", "/usr/local/bin/avrdude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func flash(_ light: Light, store: LightStore) {
        guard !isRunning, let avrdude = avrdudePath, let hex = hexPath else { return }
        isRunning = true
        log = "Flashing \(light.name) (\(light.serial))…\n"
        let originalPath = light.path
        store.release(light)

        Task.detached(priority: .userInitiated) {
            let ok = Self.runUpload(originalPath: originalPath, avrdude: avrdude, hex: hex) { line in
                Task { @MainActor in self.log += line }
            }
            await MainActor.run {
                self.log += ok ? "\nDone. Reconnecting…\n" : "\nUpload failed. The light should still work with its previous firmware; unplug and replug it if it doesn't reappear.\n"
                self.isRunning = false
                // The bootloader times out after ~8 s and the board comes back as a normal light.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    store.resume(path: originalPath)
                }
            }
        }
    }

    private nonisolated static func runUpload(
        originalPath: String, avrdude: String, hex: String, output: @escaping @Sendable (String) -> Void
    ) -> Bool {
        let before = DeviceScanner.usbModemPaths()
        do {
            output("Resetting into bootloader…\n")
            try SerialPort.touchForBootloader(path: originalPath)
        } catch {
            output("\(error)\n")
            return false
        }

        // The bootloader shows up as a new port, or as the same one after it briefly disappears.
        var bootPort: String?
        var originalVanished = false
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, bootPort == nil {
            Thread.sleep(forTimeInterval: 0.25)
            let now = DeviceScanner.usbModemPaths()
            if !now.contains(originalPath) { originalVanished = true }
            if let fresh = now.subtracting(before).sorted().first {
                bootPort = fresh
            } else if originalVanished, now.contains(originalPath) {
                bootPort = originalPath
            }
        }
        guard let port = bootPort else {
            output("The light didn't enter its bootloader within 10 seconds.\n")
            return false
        }
        output("Bootloader on \(port)\n")
        Thread.sleep(forTimeInterval: 0.5)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: avrdude)
        process.arguments = [
            "-p", "m32u4", "-c", "avr109", "-D",
            "-P", port, "-b", String(StreamerProtocol.bootloaderBaudRate),
            "-U", "flash:w:\(hex):i",
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { output(String(decoding: data, as: UTF8.self)) }
        }
        do {
            try process.run()
        } catch {
            output("Couldn't start avrdude: \(error)\n")
            return false
        }
        process.waitUntilExit()
        pipe.fileHandleForReading.readabilityHandler = nil
        return process.terminationStatus == 0
    }
}
