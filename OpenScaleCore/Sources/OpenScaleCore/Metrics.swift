import Foundation

/// Derived body metrics: BMI, basal metabolic rate, body age, lean mass.
public enum Metrics {
    /// Body mass index (kg / m²). Returns nil for non-positive inputs.
    public static func bmi(weightKg: Double, heightCm: Double) -> Double? {
        guard weightKg > 0, heightCm > 0 else { return nil }
        let meters = heightCm / 100
        return weightKg / (meters * meters)
    }

    /// Chinese BMI classification (WS/T 428-2013).
    public static func bmiCategory(_ bmi: Double) -> String {
        switch bmi {
        case ..<18.5: return "偏瘦"
        case 18.5..<24: return "正常"
        case 24..<28: return "超重"
        default: return "肥胖"
        }
    }

    public static func ageYears(birthDate: Date, on date: Date = .now) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        let components = calendar.dateComponents([.year], from: birthDate, to: date)
        return max(0, components.year ?? 0)
    }

    /// Mifflin-St Jeor basal metabolic rate in kcal/day.
    public static func bmrKcal(
        weightKg: Double,
        heightCm: Double,
        ageYears: Int,
        gender: Gender
    ) -> Double? {
        guard weightKg > 0, heightCm > 0, ageYears >= 0 else { return nil }
        let base = 10 * weightKg + 6.25 * heightCm - 5 * Double(ageYears)
        switch gender {
        case .male: return base + 5
        case .female: return base - 161
        }
    }

    /// Metabolic age: the age at which the Mifflin-St Jeor estimate would equal
    /// the measured BMR, at this weight and height. Scales call this "身体年龄".
    ///
    /// Solving `10w + 6.25h − 5·age + c = bmr` for `age` gives `(10w + 6.25h + c − bmr) / 5`.
    /// Results outside a plausible range are clamped, and the value is nil when the
    /// inputs are missing or the equation produces something nonsensical.
    public static func bodyAge(
        weightKg: Double,
        heightCm: Double,
        bmrKcal: Double,
        gender: Gender
    ) -> Double? {
        guard weightKg > 0, heightCm > 0, bmrKcal > 0 else { return nil }
        let offset: Double
        switch gender {
        case .male: offset = 5
        case .female: offset = -161
        }
        let age = (10 * weightKg + 6.25 * heightCm + offset - bmrKcal) / 5
        guard age.isFinite else { return nil }
        return min(max(age.rounded(), 18), 90)
    }

    /// Fat-free mass in kg.
    public static func leanBodyMassKg(weightKg: Double, bodyFatPercent: Double) -> Double? {
        guard weightKg > 0, (0...100).contains(bodyFatPercent) else { return nil }
        return weightKg * (1 - bodyFatPercent / 100)
    }

    /// Mass in kg for a percentage of body weight.
    public static func massKg(weightKg: Double, percent: Double) -> Double? {
        guard weightKg > 0, (0...100).contains(percent) else { return nil }
        return weightKg * percent / 100
    }

    /// Percentage of body weight for a mass in kg.
    public static func percent(weightKg: Double, massKg: Double) -> Double? {
        guard weightKg > 0, massKg > 0 else { return nil }
        return massKg / weightKg * 100
    }

    /// Body water mass in kg, derived from a percentage.
    public static func waterMassKg(weightKg: Double, bodyWaterPercent: Double) -> Double? {
        massKg(weightKg: weightKg, percent: bodyWaterPercent)
    }

    /// Percentage of a goal weight that has been reached, for progress rings.
    public static func goalProgress(startKg: Double, currentKg: Double, goalKg: Double) -> Double? {
        let total = startKg - goalKg
        guard abs(total) > 0.001 else { return nil }
        let done = startKg - currentKg
        return min(max(done / total, 0), 1)
    }

    // MARK: - 围度比值

    /// 腰高比 (waist-to-height ratio). Both inputs in the same unit.
    public static func waistToHeightRatio(waistCm: Double, heightCm: Double) -> Double? {
        guard waistCm > 0, heightCm > 0 else { return nil }
        return waistCm / heightCm
    }

    /// 腰臀比 (waist-to-hip ratio). Both inputs in the same unit.
    public static func waistToHipRatio(waistCm: Double, hipCm: Double) -> Double? {
        guard waistCm > 0, hipCm > 0 else { return nil }
        return waistCm / hipCm
    }
}
