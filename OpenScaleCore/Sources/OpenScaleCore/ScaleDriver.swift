import Foundation

/// What a scale driver can do with a device.
public struct ScaleCapabilities: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let weight = ScaleCapabilities(rawValue: 1 << 0)
    public static let bodyComposition = ScaleCapabilities(rawValue: 1 << 1)
    public static let timeSync = ScaleCapabilities(rawValue: 1 << 2)
    public static let userSync = ScaleCapabilities(rawValue: 1 << 3)
    public static let liveWeight = ScaleCapabilities(rawValue: 1 << 4)
}

/// How the app gets data out of a scale.
public enum ScaleLinkMode: String, Sendable, Equatable {
    /// Connect over GATT and exchange frames (薄荷 B1, 香山 SENSSUN FAT, standard profiles).
    case gatt
    /// The scale never accepts a connection: every reading is broadcast in the
    /// advertisement itself (香山 IF_B7 / Grifema GA2001 / ANKO iF1012D).
    case advertisement
}

/// Result of a driver claiming a device.
public struct ScaleDeviceSupport: Equatable, Sendable {
    public var driverID: String
    public var displayName: String
    public var capabilities: ScaleCapabilities
    public var linkMode: ScaleLinkMode

    public init(
        driverID: String,
        displayName: String,
        capabilities: ScaleCapabilities,
        linkMode: ScaleLinkMode = .gatt
    ) {
        self.driverID = driverID
        self.displayName = displayName
        self.capabilities = capabilities
        self.linkMode = linkMode
    }
}

/// A driver knows how to recognise its devices and (in the app layer) how to talk to them.
public protocol ScaleDriver: Sendable {
    /// Stable identifier, used to persist the selected driver.
    var id: String { get }
    /// Human readable name shown in the UI.
    var displayName: String { get }
    /// Returns support info when this driver can handle the advertised device.
    func support(for advertisement: ScaleAdvertisement) -> ScaleDeviceSupport?
}

/// A decoded measurement coming from a scale.
public struct ScaleReading: Equatable, Sendable {
    public var weightKg: Double?
    public var bodyFatPercent: Double?
    public var subcutaneousFatPercent: Double?
    public var fatMassKg: Double?
    public var bodyWaterPercent: Double?
    public var waterMassKg: Double?
    public var musclePercent: Double?
    public var muscleMassKg: Double?
    public var skeletalMusclePercent: Double?
    public var skeletalMuscleMassKg: Double?
    public var boneKg: Double?
    public var bonePercent: Double?
    public var proteinPercent: Double?
    public var proteinMassKg: Double?
    public var leanBodyMassKg: Double?
    public var visceralFat: Double?
    public var bmrKcal: Double?
    public var bodyAge: Double?
    public var impedanceOhm: Double?
    public var timestamp: Date?
    /// 1-based user slot reported by the scale, when it has one.
    public var userIndex: Int?
    /// False while the scale is still settling (live weight stream).
    public var isFinal: Bool

    public init(
        weightKg: Double? = nil,
        bodyFatPercent: Double? = nil,
        subcutaneousFatPercent: Double? = nil,
        fatMassKg: Double? = nil,
        bodyWaterPercent: Double? = nil,
        waterMassKg: Double? = nil,
        musclePercent: Double? = nil,
        muscleMassKg: Double? = nil,
        skeletalMusclePercent: Double? = nil,
        skeletalMuscleMassKg: Double? = nil,
        boneKg: Double? = nil,
        bonePercent: Double? = nil,
        proteinPercent: Double? = nil,
        proteinMassKg: Double? = nil,
        leanBodyMassKg: Double? = nil,
        visceralFat: Double? = nil,
        bmrKcal: Double? = nil,
        bodyAge: Double? = nil,
        impedanceOhm: Double? = nil,
        timestamp: Date? = nil,
        userIndex: Int? = nil,
        isFinal: Bool = true
    ) {
        self.weightKg = weightKg
        self.bodyFatPercent = bodyFatPercent
        self.subcutaneousFatPercent = subcutaneousFatPercent
        self.fatMassKg = fatMassKg
        self.bodyWaterPercent = bodyWaterPercent
        self.waterMassKg = waterMassKg
        self.musclePercent = musclePercent
        self.muscleMassKg = muscleMassKg
        self.skeletalMusclePercent = skeletalMusclePercent
        self.skeletalMuscleMassKg = skeletalMuscleMassKg
        self.boneKg = boneKg
        self.bonePercent = bonePercent
        self.proteinPercent = proteinPercent
        self.proteinMassKg = proteinMassKg
        self.leanBodyMassKg = leanBodyMassKg
        self.visceralFat = visceralFat
        self.bmrKcal = bmrKcal
        self.bodyAge = bodyAge
        self.impedanceOhm = impedanceOhm
        self.timestamp = timestamp
        self.userIndex = userIndex
        self.isFinal = isFinal
    }

    public var hasValues: Bool {
        weightKg != nil || bodyFatPercent != nil || bodyWaterPercent != nil
            || musclePercent != nil || boneKg != nil || visceralFat != nil
            || proteinPercent != nil || subcutaneousFatPercent != nil
    }

    /// Converts the reading into a record, filling in whatever the scale left out
    /// (masses from percentages, percentages from masses, BMI, lean mass, body age).
    public func measurementSample(
        source: MeasurementSource = .bluetooth,
        heightCm: Double? = nil,
        ageYears: Int? = nil,
        gender: Gender? = nil
    ) -> MeasurementSample {
        var sample = MeasurementSample(
            date: timestamp ?? .now,
            weightKg: weightKg,
            bodyAge: bodyAge,
            bodyFatPercent: bodyFatPercent,
            fatMassKg: fatMassKg,
            subcutaneousFatPercent: subcutaneousFatPercent,
            visceralFat: visceralFat,
            musclePercent: musclePercent,
            muscleMassKg: muscleMassKg,
            skeletalMusclePercent: skeletalMusclePercent,
            skeletalMuscleMassKg: skeletalMuscleMassKg,
            bonePercent: bonePercent,
            boneKg: boneKg,
            bodyWaterPercent: bodyWaterPercent,
            waterMassKg: waterMassKg,
            proteinPercent: proteinPercent,
            proteinMassKg: proteinMassKg,
            leanBodyMassKg: leanBodyMassKg,
            bmrKcal: bmrKcal,
            source: source
        )
        sample.fillDerivedValues(heightCm: heightCm)
        sample.fillProfileDerivedValues(
            heightCm: heightCm,
            ageYears: ageYears,
            gender: gender ?? .male
        )
        return sample
    }
}

/// Little-endian byte reader that never reads out of bounds.
public struct ByteReader {
    public let bytes: [UInt8]
    public private(set) var offset: Int = 0

    public init(_ data: Data) {
        bytes = [UInt8](data)
    }

    public var remaining: Int { bytes.count - offset }

    public mutating func uint8() -> UInt8? {
        guard remaining >= 1 else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func uint16() -> UInt16? {
        guard remaining >= 2 else { return nil }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    public mutating func uint24() -> UInt32? {
        guard remaining >= 3 else { return nil }
        defer { offset += 3 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
    }

    public mutating func skip(_ count: Int) -> Bool {
        guard remaining >= count else { return false }
        offset += count
        return true
    }

    /// Bluetooth SIG date/time: year(2) month day hour minute second.
    public mutating func sigTimestamp() -> Date? {
        guard let year = uint16(),
              let month = uint8(),
              let day = uint8(),
              let hour = uint8(),
              let minute = uint8(),
              let second = uint8()
        else { return nil }

        var components = DateComponents()
        components.year = Int(year)
        components.month = Int(month)
        components.day = Int(day)
        components.hour = Int(hour)
        components.minute = Int(minute)
        components.second = Int(second)
        let calendar = Calendar(identifier: .gregorian)
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }
}
