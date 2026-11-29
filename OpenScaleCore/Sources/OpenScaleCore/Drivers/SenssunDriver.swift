import Foundation

/// Wire protocol of 香山 (SENSSUN) body-composition scales, ported from the Android
/// openScale `SenssunHandler`.
///
/// Two GATT layouts ship under the same protocol:
///
/// | 型号 | 服务 | 通知特征 | 写入特征 |
/// | --- | --- | --- | --- |
/// | A | `0xFFF0` | `0xFFF1` | `0xFFF2` |
/// | B | `0xFFB0` | `0xFFB2` | `0xFFB2` |
///
/// Notifications start with a padding byte `0xFF`; the frame after it begins with a
/// type byte:
///
///     0xA5 体重帧（[5] = 0xA0 实时 / 0xAA 稳定）
///     0xB0 体脂 + 体水分
///     0xC0 肌肉 + 骨量
///     0xD0 千卡
///     0xBE 测量失败
///
/// Every value is a big-endian 16-bit integer in tenths. A measurement is complete
/// once all four groups (weight, fat/water, muscle/bone, kcal) have arrived.
public enum Senssun {
    // Model A
    public static let serviceA = "FFF0"
    public static let notifyA = "FFF1"
    public static let writeA = "FFF2"

    // Model B
    public static let serviceB = "FFB0"
    public static let notifyB = "FFB2"
    public static let writeB = "FFB2"

    /// Advertising names 香山 scales use. The Android driver matched exactly
    /// "SENSSUN FAT"; firmware revisions also drop the space, so both are accepted.
    public static let nameMarkers = ["SENSSUN FAT", "SENSSUN-FAT", "SENSSUN"]

    public static let paddingByte: UInt8 = 0xFF
    public static let frameHeader: UInt8 = 0xA5

    public static let typeMeasurement: UInt8 = 0xA5
    public static let typeFatWater: UInt8 = 0xB0
    public static let typeMuscleBone: UInt8 = 0xC0
    public static let typeKcal: UInt8 = 0xD0
    public static let typeError: UInt8 = 0xBE

    /// Byte 5 of a measurement frame.
    public static let weightLive: UInt8 = 0xA0
    public static let weightStable: UInt8 = 0xAA

    // MARK: - Decoded frames

    public struct MeasurementFrame: Equatable, Sendable {
        public var weightKg: Double
        /// True when the scale says the weight has settled.
        public var isStable: Bool
    }

    public struct FatWaterFrame: Equatable, Sendable {
        public var bodyFatPercent: Double
        public var bodyWaterPercent: Double
    }

    public struct MuscleBoneFrame: Equatable, Sendable {
        public var musclePercent: Double
        public var boneKg: Double
    }

    public struct KcalFrame: Equatable, Sendable {
        public var kcal: Double
    }

    public enum DecodedFrame: Equatable, Sendable {
        case measurement(MeasurementFrame)
        case fatWater(FatWaterFrame)
        case muscleBone(MuscleBoneFrame)
        case kcal(KcalFrame)
        /// The scale reported a failed fat measurement; it expects a disconnect.
        case measurementFailed
    }

    /// Decodes one notification. Returns nil for the padding-only packets and for
    /// frame types the app does not use.
    public static func decode(_ data: Data) -> DecodedFrame? {
        let raw = [UInt8](data)
        guard raw.count >= 2, raw[0] == paddingByte else { return nil }
        let frame = Array(raw.dropFirst())
        guard let type = frame.first else { return nil }

        switch type {
        case typeMeasurement:
            guard frame.count > 5 else { return nil }
            let mode = frame[5]
            guard mode == weightLive || mode == weightStable else { return nil }
            return .measurement(MeasurementFrame(
                weightKg: Double(be16(frame, 1)) / 10,
                isStable: mode == weightStable
            ))

        case typeFatWater:
            guard frame.count > 4 else { return nil }
            return .fatWater(FatWaterFrame(
                bodyFatPercent: Double(be16(frame, 1)) / 10,
                bodyWaterPercent: Double(be16(frame, 3)) / 10
            ))

        case typeMuscleBone:
            guard frame.count > 4 else { return nil }
            // The firmware puts the bone value in [4][3] rather than [3][4].
            let bone = (UInt16(frame[4]) << 8) | UInt16(frame[3])
            return .muscleBone(MuscleBoneFrame(
                musclePercent: Double(be16(frame, 1)) / 10,
                boneKg: Double(bone) / 10
            ))

        case typeKcal:
            guard frame.count > 2 else { return nil }
            return .kcal(KcalFrame(kcal: Double(be16(frame, 1))))

        case typeError:
            return .measurementFailed

        default:
            return nil
        }
    }

    // MARK: - Commands

    /// `0xA5 0x30` — date: two-digit year and day-of-year.
    public static func dateCommand(_ date: Date = .now, calendar: Calendar = .current) -> Data {
        let year = calendar.component(.year, from: date) % 100
        let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        var message = command(0x30)
        message[2] = UInt8(year & 0xFF)
        message[3] = UInt8((dayOfYear >> 8) & 0xFF)
        message[4] = UInt8(dayOfYear & 0xFF)
        return withChecksum(message)
    }

    /// `0xA5 0x31` — clock.
    public static func timeCommand(_ date: Date = .now, calendar: Calendar = .current) -> Data {
        var message = command(0x31)
        message[2] = UInt8(calendar.component(.hour, from: date))
        message[3] = UInt8(calendar.component(.minute, from: date))
        message[4] = UInt8(calendar.component(.second, from: date))
        return withChecksum(message)
    }

    /// `0xA5 0x10` — user profile. The high nibble of byte 2 is the sex flag
    /// (15 for male, 0 for female), the low nibble the scale's user slot.
    public static func userCommand(
        ageYears: Int,
        isMale: Bool,
        heightCm: Double,
        slot: Int = 1
    ) -> Data {
        var message = command(0x10)
        let sex = (isMale ? 15 : 0) * 16
        message[2] = UInt8((sex + slot) & 0xFF)
        message[3] = UInt8(clamping: ageYears)
        message[4] = UInt8(clamping: Int(heightCm.rounded()))
        return withChecksum(message)
    }

    /// Nine-byte command buffer with the type in [1] and zeros elsewhere.
    private static func command(_ type: UInt8) -> [UInt8] {
        var message = [UInt8](repeating: 0, count: 9)
        message[0] = frameHeader
        message[1] = type
        return message
    }

    /// Checksum over [1 .. 6] stored in [7]; [8] stays zero.
    static func withChecksum(_ message: [UInt8]) -> Data {
        var copy = message
        var sum = 0
        for index in 1..<(copy.count - 2) {
            sum = (sum + Int(copy[index])) & 0xFF
        }
        copy[copy.count - 2] = UInt8(sum)
        return Data(copy)
    }

    static func be16(_ raw: [UInt8], _ offset: Int) -> Int {
        guard offset + 1 < raw.count else { return 0 }
        return (Int(raw[offset]) << 8) | Int(raw[offset + 1])
    }
}

/// Driver that claims 香山 (SENSSUN) body-composition scales.
public struct SenssunDriver: ScaleDriver {
    public static let identifier = "senssun"

    public var id: String { Self.identifier }

    public init() {}

    public var displayName: String { "香山 SENSSUN 体脂秤" }

    public func support(for advertisement: ScaleAdvertisement) -> ScaleDeviceSupport? {
        let name = advertisement.name.uppercased()
        let byName = Senssun.nameMarkers.contains { name.contains($0) }
        let byService = advertisement.normalizedServiceUUIDs.contains {
            $0 == Senssun.serviceA || $0 == Senssun.serviceB
        }
        guard byName || byService else { return nil }
        return ScaleDeviceSupport(
            driverID: id,
            displayName: displayName,
            capabilities: [.weight, .bodyComposition, .timeSync, .userSync, .liveWeight]
        )
    }
}
