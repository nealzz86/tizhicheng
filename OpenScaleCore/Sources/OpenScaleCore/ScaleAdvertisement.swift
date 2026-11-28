import Foundation

/// A platform-independent snapshot of a BLE advertisement, so driver matching can be unit tested.
public struct ScaleAdvertisement: Equatable, Sendable {
    public var name: String
    /// Service UUIDs as advertised (e.g. "181D" or a full 128-bit UUID string).
    public var serviceUUIDs: [String]
    public var manufacturerData: Data?
    public var rssi: Int
    public var isConnectable: Bool

    public init(
        name: String,
        serviceUUIDs: [String] = [],
        manufacturerData: Data? = nil,
        rssi: Int = 0,
        isConnectable: Bool = true
    ) {
        self.name = name
        self.serviceUUIDs = serviceUUIDs
        self.manufacturerData = manufacturerData
        self.rssi = rssi
        self.isConnectable = isConnectable
    }

    /// Uppercased, canonical form: 16-bit UUIDs become "181D", 128-bit stay as-is.
    public var normalizedServiceUUIDs: Set<String> {
        Set(serviceUUIDs.map(ScaleAdvertisement.normalize))
    }

    public func hasService(_ uuid: String) -> Bool {
        normalizedServiceUUIDs.contains(ScaleAdvertisement.normalize(uuid))
    }

    public func hasService(_ uuid16: UInt16) -> Bool {
        hasService(String(format: "%04X", uuid16))
    }

    public static func normalize(_ uuid: String) -> String {
        var value = uuid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if value.hasPrefix("0X") { value.removeFirst(2) }

        // Bluetooth base UUID with a 16-bit short form inside.
        let baseSuffix = "-0000-1000-8000-00805F9B34FB"
        if value.hasSuffix(baseSuffix), value.count == 36 {
            let short = String(value.prefix(8))
            if short.hasPrefix("0000") {
                return String(short.suffix(4))
            }
            return short
        }
        if value.count == 4 {
            return value
        }
        return value
    }
}
