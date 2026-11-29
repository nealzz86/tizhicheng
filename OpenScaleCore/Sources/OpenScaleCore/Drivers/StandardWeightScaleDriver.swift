import Foundation

/// Parser for the Bluetooth SIG Weight Scale (0x181D) and Body Composition (0x181B) services.
public enum StandardWeightScaleParser {
    public static let weightService = "181D"
    public static let weightMeasurement = "2A9D"
    public static let bodyCompositionService = "181B"
    public static let bodyCompositionMeasurement = "2A9C"
    public static let currentTimeService = "1805"
    public static let currentTime = "2A2B"
    public static let batteryService = "180F"
    public static let batteryLevel = "2A19"

    /// Weight Measurement (0x2A9D).
    public static func parseWeightMeasurement(_ data: Data) -> ScaleReading? {
        var reader = ByteReader(data)
        guard let flags = reader.uint8() else { return nil }

        let isImperial = flags & 0x01 != 0
        let hasTimestamp = flags & 0x02 != 0
        let hasUserID = flags & 0x04 != 0
        let hasBMIAndHeight = flags & 0x08 != 0

        guard let rawWeight = reader.uint16() else { return nil }
        let weightKg: Double
        if isImperial {
            // Resolution 0.01 lb.
            weightKg = UnitConverter.kilograms(fromPounds: Double(rawWeight) * 0.01)
        } else {
            // Resolution 0.005 kg.
            weightKg = Double(rawWeight) * 0.005
        }

        var timestamp: Date?
        if hasTimestamp {
            timestamp = reader.sigTimestamp()
        }

        var userIndex: Int?
        if hasUserID, let user = reader.uint8() {
            userIndex = Int(user)
        }

        if hasBMIAndHeight {
            _ = reader.uint16() // BMI, resolution 0.1
            _ = reader.uint16() // height, resolution 0.001 m
        }

        return ScaleReading(weightKg: weightKg, timestamp: timestamp, userIndex: userIndex)
    }

    /// Body Composition Measurement (0x2A9C).
    public static func parseBodyComposition(_ data: Data) -> ScaleReading? {
        var reader = ByteReader(data)
        guard let flags = reader.uint16() else { return nil }

        var reading = ScaleReading()

        if flags & (1 << 0) != 0, let raw = reader.uint16() {
            reading.bodyFatPercent = Double(raw) * 0.1
        }
        if flags & (1 << 1) != 0 {
            reading.timestamp = reader.sigTimestamp()
        }
        if flags & (1 << 2) != 0, let user = reader.uint8() {
            reading.userIndex = Int(user)
        }
        if flags & (1 << 3) != 0, let raw = reader.uint16() {
            reading.bmrKcal = Double(raw)
        }
        if flags & (1 << 4) != 0, let raw = reader.uint16() {
            reading.musclePercent = Double(raw) * 0.1
        }
        var muscleMassKg: Double?
        if flags & (1 << 5) != 0, let raw = reader.uint16() {
            // Muscle mass (kg). The app shows muscle percentage, so keep the mass and
            // derive the percentage from weight below when none was sent directly.
            muscleMassKg = Double(raw) * 0.005
        }
        if flags & (1 << 6) != 0 {
            _ = reader.uint16() // fat free mass, 0.005 kg
        }
        if flags & (1 << 7) != 0 {
            _ = reader.uint16() // soft lean mass, 0.005 kg
        }
        var bodyWaterMassKg: Double?
        if flags & (1 << 8) != 0, let raw = reader.uint16() {
            bodyWaterMassKg = Double(raw) * 0.005
        }
        if flags & (1 << 9) != 0, let raw = reader.uint16() {
            reading.impedanceOhm = Double(raw) * 0.1
        }
        if flags & (1 << 10) != 0, let raw = reader.uint16() {
            reading.weightKg = Double(raw) * 0.005
        }
        if flags & (1 << 11) != 0 {
            _ = reader.uint16() // height, 0.001 m
        }

        if let weight = reading.weightKg {
            if reading.musclePercent == nil, let mass = muscleMassKg, weight > 0 {
                reading.musclePercent = mass / weight * 100
            }
            if let waterMass = bodyWaterMassKg, weight > 0 {
                reading.bodyWaterPercent = waterMass / weight * 100
            }
        }

        return reading.hasValues ? reading : nil
    }

    /// Payload for the Current Time characteristic (0x2A2B).
    public static func currentTimePayload(date: Date = .now, calendar: Calendar = Calendar(identifier: .gregorian)) -> Data {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
        var data = Data()
        func append16(_ value: Int) {
            data.append(UInt8(value & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
        }
        append16(parts.year ?? 2026)
        data.append(UInt8(parts.month ?? 1))
        data.append(UInt8(parts.day ?? 1))
        data.append(UInt8(parts.hour ?? 0))
        data.append(UInt8(parts.minute ?? 0))
        data.append(UInt8(parts.second ?? 0))
        // Calendar weekday: 1 = Sunday ... 7 = Saturday. SIG: 1 = Monday ... 7 = Sunday.
        let weekday = parts.weekday ?? 2
        data.append(UInt8(((weekday + 5) % 7) + 1))
        data.append(0) // fractions of a second (1/256)
        data.append(0) // adjust reason: manual time update
        return data
    }
}

/// Driver for scales implementing the standard Bluetooth SIG weight profile.
public struct StandardWeightScaleDriver: ScaleDriver {
    public let id = "standard-weight-profile"

    public init() {}

    public var displayName: String { "标准蓝牙体重秤 (0x181D)" }

    public func support(for advertisement: ScaleAdvertisement) -> ScaleDeviceSupport? {
        guard advertisement.hasService(0x181D) || advertisement.hasService(0x181B) else {
            return nil
        }
        return ScaleDeviceSupport(
            driverID: id,
            displayName: displayName,
            capabilities: [.weight, .bodyComposition, .timeSync, .liveWeight]
        )
    }
}

/// Ordered registry of drivers; first match wins.
public struct ScaleDriverRegistry: Sendable {
    public let drivers: [any ScaleDriver]

    public init(drivers: [any ScaleDriver]) {
        self.drivers = drivers
    }

    public static let `default` = ScaleDriverRegistry(drivers: [
        AfuB1Driver(),
        SenssunDriver(),
        StandardWeightScaleDriver()
    ])

    public func match(_ advertisement: ScaleAdvertisement) -> (driver: any ScaleDriver, support: ScaleDeviceSupport)? {
        for driver in drivers {
            if let support = driver.support(for: advertisement) {
                return (driver, support)
            }
        }
        return nil
    }
}
