import Foundation
import IOKit

public struct SerialDevice: Equatable, Hashable, Sendable {
    public let path: String
    public let vendorID: Int?
    public let productID: Int?
}

/// Finds USB serial devices through the I/O Registry.
public enum DeviceScanner {
    public static func allSerialDevices() -> [SerialDevice] {
        guard let matching = IOServiceMatching("IOSerialBSDClient") else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var devices: [SerialDevice] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let path = IORegistryEntryCreateCFProperty(
                service, "IOCalloutDevice" as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? String else { continue }

            func usbNumber(_ key: String) -> Int? {
                IORegistryEntrySearchCFProperty(
                    service, "IOService", key as CFString, kCFAllocatorDefault,
                    IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
                ) as? Int
            }
            devices.append(SerialDevice(path: path, vendorID: usbNumber("idVendor"), productID: usbNumber("idProduct")))
        }
        return devices.sorted { $0.path < $1.path }
    }

    /// Callout paths (/dev/cu.*) of connected Streamer lights.
    public static func streamerPaths() -> [String] {
        allSerialDevices()
            .filter { $0.vendorID == StreamerProtocol.usbVendorID && $0.productID == StreamerProtocol.usbProductID }
            .map(\.path)
    }

    /// All USB-modem style ports; used to spot a board re-appearing in bootloader mode.
    public static func usbModemPaths() -> Set<String> {
        Set(allSerialDevices().map(\.path).filter { $0.hasPrefix("/dev/cu.usbmodem") })
    }
}
