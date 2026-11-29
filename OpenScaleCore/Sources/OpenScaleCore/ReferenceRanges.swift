import Foundation

/// How a value compares with the reference range for the user's age and sex.
///
/// The labels follow what a body-fat scale prints next to a reading (偏低 / 正常 /
/// 偏高 / 过高). `level` exists so the UI can pick a colour without matching on text.
public enum MetricStatusLevel: String, Sendable {
    case low
    case normal
    case elevated
    case high
}

public struct MetricStatus: Equatable, Sendable {
    public var label: String
    public var level: MetricStatusLevel

    public init(label: String, level: MetricStatusLevel) {
        self.label = label
        self.level = level
    }

    public static let low = MetricStatus(label: "偏低", level: .low)
    public static let normal = MetricStatus(label: "正常", level: .normal)
    public static let elevated = MetricStatus(label: "偏高", level: .elevated)
    public static let high = MetricStatus(label: "过高", level: .high)
}

/// The parts of a profile the reference ranges depend on.
public struct MetricReferenceProfile: Equatable, Sendable {
    public var gender: Gender
    public var ageYears: Int
    public var heightCm: Double?

    public init(gender: Gender, ageYears: Int, heightCm: Double? = nil) {
        self.gender = gender
        self.ageYears = ageYears
        self.heightCm = heightCm
    }
}

extension Metrics {
    /// The reference evaluation for one metric, or nil when the metric has no
    /// published range (weight, lean mass, hip and chest circumference).
    ///
    /// Mass metrics are judged through the percentage they correspond to, so a
    /// 12 kg fat mass reads the same as the body-fat percentage it represents.
    public static func status(
        for type: MeasurementType,
        value: Double,
        weightKg: Double? = nil,
        profile: MetricReferenceProfile
    ) -> MetricStatus? {
        switch type {
        case .weight, .leanBodyMass, .hip, .chest:
            return nil

        case .bmi:
            return bmiStatus(value)

        case .bodyAge:
            return bodyAgeStatus(value, ageYears: profile.ageYears)

        case .bmr:
            guard let weight = weightKg, let height = profile.heightCm,
                  let predicted = bmrKcal(
                      weightKg: weight,
                      heightCm: height,
                      ageYears: profile.ageYears,
                      gender: profile.gender
                  ), predicted > 0 else { return nil }
            return classify(value, normal: (predicted * 0.95)...(predicted * 1.15), highIsFine: true)

        case .bodyFat, .subcutaneousFat, .visceralFat, .bodyWater, .muscle,
             .skeletalMuscle, .bonePercent, .protein:
            return percentStatus(type, value: value, profile: profile)

        case .fatMass:
            return percentStatus(.bodyFat, value: percent(value, weightKg), profile: profile)
        case .subcutaneousFatMass:
            return percentStatus(.subcutaneousFat, value: percent(value, weightKg), profile: profile)
        case .muscleMass:
            return percentStatus(.muscle, value: percent(value, weightKg), profile: profile)
        case .skeletalMuscleMass:
            return percentStatus(.skeletalMuscle, value: percent(value, weightKg), profile: profile)
        case .waterMass:
            return percentStatus(.bodyWater, value: percent(value, weightKg), profile: profile)
        case .proteinMass:
            return percentStatus(.protein, value: percent(value, weightKg), profile: profile)
        case .bone:
            return percentStatus(.bonePercent, value: percent(value, weightKg), profile: profile)

        case .waist:
            // WS/T 428-2013: 85/90 cm for men, 80/85 cm for women.
            let normal: ClosedRange<Double> = profile.gender == .male ? 0...85 : 0...80
            let elevated: ClosedRange<Double> = profile.gender == .male ? 85...90 : 80...85
            return classify(value, normal: normal, elevated: elevated, lowIsFine: true)

        case .waistToHeight:
            return classify(value, normal: 0...0.5, elevated: 0.5...0.6, lowIsFine: true)

        case .waistToHip:
            let normal: ClosedRange<Double> = profile.gender == .male ? 0...0.90 : 0...0.85
            let elevated: ClosedRange<Double> = profile.gender == .male ? 0.90...0.95 : 0.85...0.90
            return classify(value, normal: normal, elevated: elevated, lowIsFine: true)
        }
    }

    // MARK: - Individual metrics

    private static func bmiStatus(_ value: Double) -> MetricStatus {
        switch value {
        case ..<18.5: return MetricStatus(label: "偏瘦", level: .low)
        case 18.5..<24: return .normal
        case 24..<28: return MetricStatus(label: "超重", level: .elevated)
        default: return MetricStatus(label: "肥胖", level: .high)
        }
    }

    private static func bodyAgeStatus(_ value: Double, ageYears: Int) -> MetricStatus {
        if value <= Double(ageYears) { return .normal }
        if value <= Double(ageYears + 5) { return .elevated }
        return .high
    }

    /// Reference bands for the percentage metrics, by sex and (where it matters) age.
    private static func percentStatus(
        _ type: MeasurementType,
        value: Double?,
        profile: MetricReferenceProfile
    ) -> MetricStatus? {
        guard let value else { return nil }
        let male = profile.gender == .male

        switch type {
        case .bodyFat:
            let (normal, elevated): (ClosedRange<Double>, ClosedRange<Double>)
            switch (male, profile.ageYears) {
            case (true, ..<40): (normal, elevated) = (8...20, 20...25)
            case (true, 40..<60): (normal, elevated) = (11...22, 22...28)
            case (true, _): (normal, elevated) = (13...25, 25...30)
            case (false, ..<40): (normal, elevated) = (21...33, 33...39)
            case (false, 40..<60): (normal, elevated) = (23...34, 34...40)
            case (false, _): (normal, elevated) = (24...36, 36...42)
            }
            return classify(value, normal: normal, elevated: elevated)

        case .subcutaneousFat:
            return male
                ? classify(value, normal: 8...15, elevated: 15...20)
                : classify(value, normal: 18...25, elevated: 25...30)

        case .visceralFat:
            return classify(value, normal: 1...9, elevated: 9...14, lowIsFine: true)

        case .bodyWater:
            return male
                ? classify(value, normal: 55...65, lowIsFine: true, highIsFine: true)
                : classify(value, normal: 50...60, lowIsFine: true, highIsFine: true)

        case .muscle:
            return male
                ? classify(value, normal: 40...60, lowIsFine: true, highIsFine: true)
                : classify(value, normal: 35...50, lowIsFine: true, highIsFine: true)

        case .skeletalMuscle:
            return male
                ? classify(value, normal: 35...45, lowIsFine: true, highIsFine: true)
                : classify(value, normal: 28...36, lowIsFine: true, highIsFine: true)

        case .bonePercent:
            return male
                ? classify(value, normal: 3.0...4.5, lowIsFine: true, highIsFine: true)
                : classify(value, normal: 2.5...3.8, lowIsFine: true, highIsFine: true)

        case .protein:
            return classify(value, normal: 16...20, lowIsFine: true, highIsFine: true)

        default:
            return nil
        }
    }

    private static func percent(_ massKg: Double?, _ weightKg: Double?) -> Double? {
        guard let massKg, let weightKg else { return nil }
        return Metrics.percent(weightKg: weightKg, massKg: massKg)
    }

    // MARK: - Classification

    /// Sorts a value into 偏低 / 正常 / 偏高 / 过高.
    ///
    /// `lowIsFine` and `highIsFine` are for metrics where one side of the band is
    /// not a health concern (a high muscle percentage, a small waist).
    private static func classify(
        _ value: Double,
        normal: ClosedRange<Double>,
        elevated: ClosedRange<Double>? = nil,
        lowIsFine: Bool = false,
        highIsFine: Bool = false
    ) -> MetricStatus {
        if value < normal.lowerBound { return lowIsFine ? .normal : .low }
        if value <= normal.upperBound { return .normal }
        if let elevated, value <= elevated.upperBound { return .elevated }
        return highIsFine ? .normal : .high
    }
}
