import Foundation

/// Weight unit shown to the user.
public enum WeightUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case kilogram
    case pound

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .kilogram: return "kg"
        case .pound: return "lb"
        }
    }

    public var displayName: String {
        switch self {
        case .kilogram: return "公斤 (kg)"
        case .pound: return "磅 (lb)"
        }
    }
}

/// Length unit used for body measurements.
public enum LengthUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case centimeter
    case inch

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .centimeter: return "cm"
        case .inch: return "in"
        }
    }

    public var displayName: String {
        switch self {
        case .centimeter: return "厘米 (cm)"
        case .inch: return "英寸 (in)"
        }
    }
}

/// Metric vs. imperial preference for a user profile.
public enum UnitSystem: String, Codable, CaseIterable, Identifiable, Sendable {
    case metric
    case imperial

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .metric: return "公制"
        case .imperial: return "英制"
        }
    }

    public var weightUnit: WeightUnit {
        switch self {
        case .metric: return .kilogram
        case .imperial: return .pound
        }
    }

    public var lengthUnit: LengthUnit {
        switch self {
        case .metric: return .centimeter
        case .imperial: return .inch
        }
    }
}

/// Conversions between the canonical storage units (kg / cm) and display units.
public enum UnitConverter {
    public static let poundsPerKilogram = 2.204_622_621_8
    public static let inchesPerCentimeter = 0.393_700_787_4

    public static func kilograms(fromPounds pounds: Double) -> Double {
        pounds / poundsPerKilogram
    }

    public static func pounds(fromKilograms kilograms: Double) -> Double {
        kilograms * poundsPerKilogram
    }

    public static func centimeters(fromInches inches: Double) -> Double {
        inches / inchesPerCentimeter
    }

    public static func inches(fromCentimeters centimeters: Double) -> Double {
        centimeters * inchesPerCentimeter
    }

    /// Value to show for a stored kilogram amount.
    public static func displayWeight(kilograms: Double, unit: WeightUnit) -> Double {
        switch unit {
        case .kilogram: return kilograms
        case .pound: return pounds(fromKilograms: kilograms)
        }
    }

    /// Convert a value the user typed back to kilograms for storage.
    public static func kilograms(fromDisplayWeight value: Double, unit: WeightUnit) -> Double {
        switch unit {
        case .kilogram: return value
        case .pound: return kilograms(fromPounds: value)
        }
    }

    public static func displayLength(centimeters: Double, unit: LengthUnit) -> Double {
        switch unit {
        case .centimeter: return centimeters
        case .inch: return inches(fromCentimeters: centimeters)
        }
    }

    public static func centimeters(fromDisplayLength value: Double, unit: LengthUnit) -> Double {
        switch unit {
        case .centimeter: return value
        case .inch: return centimeters(fromInches: value)
        }
    }
}
