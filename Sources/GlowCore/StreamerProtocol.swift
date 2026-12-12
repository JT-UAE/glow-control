import Foundation

/// Brightness of each LED channel, 0...255.
public struct Levels: Codable, Equatable, Hashable, Sendable {
    public var warm: Int
    public var cool: Int
    public var amber: Int
    public var master: Int

    public init(warm: Int, cool: Int, amber: Int, master: Int) {
        self.warm = warm
        self.cool = cool
        self.amber = amber
        self.master = master
    }

    public static let off = Levels(warm: 0, cool: 0, amber: 0, master: 0)
    public static let defaultOn = Levels(warm: 128, cool: 128, amber: 0, master: 255)
}

/// The USB serial protocol spoken by Streamer light firmware.
///
/// - Link: 115200 baud, 8N1.
/// - `SN~\n` → the light replies with its serial number and a newline.
/// - `FW~\n` → the light replies with its firmware version and a newline.
/// - `W###C###A###M###` sets warm, cool, amber and master (each 000–255, no newline).
///   Appending `P1`…`P4` also stores those levels in the light's on-board preset 5…8.
public enum StreamerProtocol {
    public static let usbVendorID = 0x1B4F
    public static let usbProductID = 0x9206
    public static let baudRate: Int = 115_200
    public static let bootloaderBaudRate: Int = 57_600

    public static let serialNumberQuery = "SN~\n"
    public static let firmwareQuery = "FW~\n"

    /// Latest firmware version known to work with this command set.
    public static let currentFirmware = "6"

    /// On-board preset slots that can be written, as labelled on the light (5...8).
    public static let presetSlots = 5...8

    public static func levelsCommand(_ levels: Levels, saveToPreset slot: Int? = nil) -> String {
        func field(_ v: Int) -> String {
            let clamped = min(max(v, 0), 255)
            return String(format: "%03d", clamped)
        }
        var cmd = "W\(field(levels.warm))C\(field(levels.cool))A\(field(levels.amber))M\(field(levels.master))"
        if let slot, presetSlots.contains(slot) {
            cmd += "P\(slot - presetSlots.lowerBound + 1)"
        }
        return cmd
    }
}
