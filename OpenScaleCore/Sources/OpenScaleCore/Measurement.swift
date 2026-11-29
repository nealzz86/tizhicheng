import Foundation

public enum Gender: String, Codable, CaseIterable, Identifiable, Sendable {
    case male
    case female

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .male: return "男"
        case .female: return "女"
        }
    }

    /// Older builds also stored `other`; such profiles fall back to male.
    public static func stored(_ rawValue: String) -> Gender {
        Gender(rawValue: rawValue) ?? .male
    }

    /// Backups written by older builds may contain `other`; keep them importable.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Gender.stored(raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Groups the body metrics the way body-fat scales present them.
public enum MetricCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case basic
    case fat
    case muscle
    case water
    case other
    case circumference

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .basic: return "基本指标"
        case .fat: return "脂肪相关"
        case .muscle: return "肌肉与骨骼"
        case .water: return "水分与蛋白质"
        case .other: return "其他"
        case .circumference: return "围度"
        }
    }
}

/// The individual metrics openScale tracks. Storage is always metric (kg, cm, %).
///
/// The first twenty follow a body-fat scale read-out: basic, fat, muscle/bone,
/// water/protein, then the derived totals. The circumferences at the end are
/// carried over from the original model.
public enum MeasurementType: String, Codable, CaseIterable, Identifiable, Sendable {
    // 基本指标
    case weight
    case bmi
    case bodyAge
    // 脂肪相关
    case bodyFat
    case fatMass
    case subcutaneousFat
    case subcutaneousFatMass
    case visceralFat
    // 肌肉与骨骼
    case muscle
    case muscleMass
    case skeletalMuscle
    case skeletalMuscleMass
    case bonePercent
    case bone
    // 水分与蛋白质
    case bodyWater
    case waterMass
    case protein
    case proteinMass
    // 其他
    case leanBodyMass
    case bmr
    // 围度
    case waist
    case hip
    case chest
    // 围度比值（由腰围、臀围、身高计算）
    case waistToHeight
    case waistToHip

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .weight: return "体重"
        case .bmi: return "BMI"
        case .bodyAge: return "身体年龄"
        case .bodyFat: return "体脂率"
        case .fatMass: return "脂肪量"
        case .subcutaneousFat: return "皮下脂肪率"
        case .subcutaneousFatMass: return "皮下脂肪量"
        case .visceralFat: return "内脏脂肪"
        case .muscle: return "肌肉率"
        case .muscleMass: return "肌肉量"
        case .skeletalMuscle: return "骨骼肌率"
        case .skeletalMuscleMass: return "骨骼肌量"
        case .bonePercent: return "骨率"
        case .bone: return "骨量"
        case .bodyWater: return "体水分率"
        case .waterMass: return "体水分量"
        case .protein: return "蛋白质率"
        case .proteinMass: return "蛋白质量"
        case .leanBodyMass: return "去脂体重"
        case .bmr: return "基础代谢率"
        case .waist: return "腰围"
        case .hip: return "臀围"
        case .chest: return "胸围"
        case .waistToHeight: return "腰高比"
        case .waistToHip: return "腰臀比"
        }
    }

    /// Unit symbol for the stored value. Empty for dimensionless metrics.
    public var unitSymbol: String {
        switch self {
        case .weight, .fatMass, .subcutaneousFatMass, .muscleMass,
             .skeletalMuscleMass, .bone, .waterMass, .proteinMass, .leanBodyMass:
            return "kg"
        case .bodyFat, .subcutaneousFat, .muscle, .skeletalMuscle,
             .bonePercent, .bodyWater, .protein:
            return "%"
        case .visceralFat: return "级"
        case .bmr: return "kcal"
        case .bodyAge: return "岁"
        case .waist, .hip, .chest: return "cm"
        case .bmi, .waistToHeight, .waistToHip: return ""
        }
    }

    /// How many decimals are meaningful for this metric.
    public var precision: Int {
        switch self {
        case .weight, .bone, .leanBodyMass: return 1
        case .bmi: return 1
        case .bodyFat, .fatMass, .subcutaneousFat, .subcutaneousFatMass,
             .muscle, .muscleMass, .skeletalMuscle, .skeletalMuscleMass,
             .bonePercent, .bodyWater, .waterMass, .protein, .proteinMass:
            return 1
        case .visceralFat, .bmr, .bodyAge: return 0
        case .waist, .hip, .chest: return 1
        case .waistToHeight, .waistToHip: return 2
        }
    }

    /// Whether the metric is a body circumference (stored in cm, shown in cm/in).
    public var isLength: Bool {
        switch self {
        case .waist, .hip, .chest: return true
        default: return false
        }
    }

    /// Whether the metric is a mass in kilograms (shown in kg/lb).
    public var isMass: Bool { unitSymbol == "kg" }

    /// Whether the metric is a percentage.
    public var isPercent: Bool { unitSymbol == "%" }

    /// Whether the app computes this metric instead of a scale reporting it.
    public var isDerived: Bool {
        switch self {
        case .bmi, .waistToHeight, .waistToHip: return true
        default: return false
        }
    }

    public var category: MetricCategory {
        switch self {
        case .weight, .bmi, .bodyAge: return .basic
        case .bodyFat, .fatMass, .subcutaneousFat, .subcutaneousFatMass, .visceralFat: return .fat
        case .muscle, .muscleMass, .skeletalMuscle, .skeletalMuscleMass, .bonePercent, .bone:
            return .muscle
        case .bodyWater, .waterMass, .protein, .proteinMass: return .water
        case .leanBodyMass, .bmr: return .other
        case .waist, .hip, .chest, .waistToHeight, .waistToHip: return .circumference
        }
    }

    /// All metrics in a category, in declaration order.
    public static func types(in category: MetricCategory) -> [MeasurementType] {
        allCases.filter { $0.category == category }
    }

    /// The percentage a mass is derived from, for the pairs a scale reports as one value.
    public var percentPair: MeasurementType? {
        switch self {
        case .fatMass: return .bodyFat
        case .subcutaneousFatMass: return .subcutaneousFat
        case .muscleMass: return .muscle
        case .skeletalMuscleMass: return .skeletalMuscle
        case .waterMass: return .bodyWater
        case .proteinMass: return .protein
        default: return nil
        }
    }

    /// The mass a percentage is derived from.
    public var massPair: MeasurementType? {
        switch self {
        case .bodyFat: return .fatMass
        case .subcutaneousFat: return .subcutaneousFatMass
        case .muscle: return .muscleMass
        case .skeletalMuscle: return .skeletalMuscleMass
        case .bodyWater: return .waterMass
        case .protein: return .proteinMass
        default: return nil
        }
    }
}

public enum MeasurementSource: String, Codable, CaseIterable, Sendable {
    case manual
    case bluetooth
    case healthKit
    case imported

    public var displayName: String {
        switch self {
        case .manual: return "手动录入"
        case .bluetooth: return "蓝牙秤"
        case .healthKit: return "HealthKit"
        case .imported: return "导入"
        }
    }
}

/// A single measurement, independent of persistence. All values are metric.
public struct MeasurementSample: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date

    // 基本指标
    public var weightKg: Double?
    public var bmi: Double?
    public var bodyAge: Double?

    // 脂肪相关
    public var bodyFatPercent: Double?
    public var fatMassKg: Double?
    public var subcutaneousFatPercent: Double?
    public var subcutaneousFatMassKg: Double?
    public var visceralFat: Double?

    // 肌肉与骨骼
    public var musclePercent: Double?
    public var muscleMassKg: Double?
    public var skeletalMusclePercent: Double?
    public var skeletalMuscleMassKg: Double?
    public var bonePercent: Double?
    public var boneKg: Double?

    // 水分与蛋白质
    public var bodyWaterPercent: Double?
    public var waterMassKg: Double?
    public var proteinPercent: Double?
    public var proteinMassKg: Double?

    // 其他
    public var leanBodyMassKg: Double?
    public var bmrKcal: Double?

    // 围度
    public var waistCm: Double?
    public var hipCm: Double?
    public var chestCm: Double?
    public var waistToHeightRatio: Double?
    public var waistToHipRatio: Double?

    public var note: String
    public var source: MeasurementSource

    public init(
        id: UUID = UUID(),
        date: Date = .now,
        weightKg: Double? = nil,
        bmi: Double? = nil,
        bodyAge: Double? = nil,
        bodyFatPercent: Double? = nil,
        fatMassKg: Double? = nil,
        subcutaneousFatPercent: Double? = nil,
        subcutaneousFatMassKg: Double? = nil,
        visceralFat: Double? = nil,
        musclePercent: Double? = nil,
        muscleMassKg: Double? = nil,
        skeletalMusclePercent: Double? = nil,
        skeletalMuscleMassKg: Double? = nil,
        bonePercent: Double? = nil,
        boneKg: Double? = nil,
        bodyWaterPercent: Double? = nil,
        waterMassKg: Double? = nil,
        proteinPercent: Double? = nil,
        proteinMassKg: Double? = nil,
        leanBodyMassKg: Double? = nil,
        bmrKcal: Double? = nil,
        waistCm: Double? = nil,
        hipCm: Double? = nil,
        chestCm: Double? = nil,
        waistToHeightRatio: Double? = nil,
        waistToHipRatio: Double? = nil,
        note: String = "",
        source: MeasurementSource = .manual
    ) {
        self.id = id
        self.date = date
        self.weightKg = weightKg
        self.bmi = bmi
        self.bodyAge = bodyAge
        self.bodyFatPercent = bodyFatPercent
        self.fatMassKg = fatMassKg
        self.subcutaneousFatPercent = subcutaneousFatPercent
        self.subcutaneousFatMassKg = subcutaneousFatMassKg
        self.visceralFat = visceralFat
        self.musclePercent = musclePercent
        self.muscleMassKg = muscleMassKg
        self.skeletalMusclePercent = skeletalMusclePercent
        self.skeletalMuscleMassKg = skeletalMuscleMassKg
        self.bonePercent = bonePercent
        self.boneKg = boneKg
        self.bodyWaterPercent = bodyWaterPercent
        self.waterMassKg = waterMassKg
        self.proteinPercent = proteinPercent
        self.proteinMassKg = proteinMassKg
        self.leanBodyMassKg = leanBodyMassKg
        self.bmrKcal = bmrKcal
        self.waistCm = waistCm
        self.hipCm = hipCm
        self.chestCm = chestCm
        self.waistToHeightRatio = waistToHeightRatio
        self.waistToHipRatio = waistToHipRatio
        self.note = note
        self.source = source
    }

    public subscript(type: MeasurementType) -> Double? {
        get {
            switch type {
            case .weight: return weightKg
            case .bmi: return bmi
            case .bodyAge: return bodyAge
            case .bodyFat: return bodyFatPercent
            case .fatMass: return fatMassKg
            case .subcutaneousFat: return subcutaneousFatPercent
            case .subcutaneousFatMass: return subcutaneousFatMassKg
            case .visceralFat: return visceralFat
            case .muscle: return musclePercent
            case .muscleMass: return muscleMassKg
            case .skeletalMuscle: return skeletalMusclePercent
            case .skeletalMuscleMass: return skeletalMuscleMassKg
            case .bonePercent: return bonePercent
            case .bone: return boneKg
            case .bodyWater: return bodyWaterPercent
            case .waterMass: return waterMassKg
            case .protein: return proteinPercent
            case .proteinMass: return proteinMassKg
            case .leanBodyMass: return leanBodyMassKg
            case .bmr: return bmrKcal
            case .waist: return waistCm
            case .hip: return hipCm
            case .chest: return chestCm
            case .waistToHeight: return waistToHeightRatio
            case .waistToHip: return waistToHipRatio
            }
        }
        set {
            switch type {
            case .weight: weightKg = newValue
            case .bmi: bmi = newValue
            case .bodyAge: bodyAge = newValue
            case .bodyFat: bodyFatPercent = newValue
            case .fatMass: fatMassKg = newValue
            case .subcutaneousFat: subcutaneousFatPercent = newValue
            case .subcutaneousFatMass: subcutaneousFatMassKg = newValue
            case .visceralFat: visceralFat = newValue
            case .muscle: musclePercent = newValue
            case .muscleMass: muscleMassKg = newValue
            case .skeletalMuscle: skeletalMusclePercent = newValue
            case .skeletalMuscleMass: skeletalMuscleMassKg = newValue
            case .bonePercent: bonePercent = newValue
            case .bone: boneKg = newValue
            case .bodyWater: bodyWaterPercent = newValue
            case .waterMass: waterMassKg = newValue
            case .protein: proteinPercent = newValue
            case .proteinMass: proteinMassKg = newValue
            case .leanBodyMass: leanBodyMassKg = newValue
            case .bmr: bmrKcal = newValue
            case .waist: waistCm = newValue
            case .hip: hipCm = newValue
            case .chest: chestCm = newValue
            case .waistToHeight: waistToHeightRatio = newValue
            case .waistToHip: waistToHipRatio = newValue
            }
        }
    }

    /// True when no metric has a value.
    public var isEmpty: Bool {
        MeasurementType.allCases.allSatisfy { self[$0] == nil }
    }

    /// Fills the values the app can compute from what was reported.
    ///
    /// A value the scale sent (or the user typed) always wins, so only missing
    /// values are filled. BMI is the exception: with a known height it is always
    /// recomputed, so it can never drift from the current weight.
    public mutating func fillDerivedValues(heightCm: Double?) {
        fillCircumferences(heightCm: heightCm)

        guard let weight = weightKg, weight > 0 else { return }

        if let heightCm, let computed = Metrics.bmi(weightKg: weight, heightCm: heightCm) {
            bmi = computed
        }

        // Percentage ↔ mass pairs.
        let pairs: [(percent: MeasurementType, mass: MeasurementType)] = [
            (.bodyFat, .fatMass),
            (.subcutaneousFat, .subcutaneousFatMass),
            (.muscle, .muscleMass),
            (.skeletalMuscle, .skeletalMuscleMass),
            (.bodyWater, .waterMass),
            (.protein, .proteinMass)
        ]
        for pair in pairs {
            if let percent = self[pair.percent], self[pair.mass] == nil,
               let mass = Metrics.massKg(weightKg: weight, percent: percent) {
                self[pair.mass] = mass
            } else if let mass = self[pair.mass], self[pair.percent] == nil,
                      let percent = Metrics.percent(weightKg: weight, massKg: mass) {
                self[pair.percent] = percent
            }
        }

        if let bone = boneKg, bonePercent == nil,
           let percent = Metrics.percent(weightKg: weight, massKg: bone) {
            bonePercent = percent
        }

        if let fat = bodyFatPercent, leanBodyMassKg == nil,
           let lean = Metrics.leanBodyMassKg(weightKg: weight, bodyFatPercent: fat) {
            leanBodyMassKg = lean
        }

        // Scales that only report skeletal muscle leave total muscle open; the
        // standard estimate is lean mass minus bone.
        if muscleMassKg == nil, let lean = leanBodyMassKg, let bone = boneKg, lean > bone {
            muscleMassKg = lean - bone
        }
        if musclePercent == nil, let mass = muscleMassKg,
           let percent = Metrics.percent(weightKg: weight, massKg: mass) {
            musclePercent = percent
        }
    }

    /// Recomputes 腰高比 and 腰臀比 from the circumferences on record.
    ///
    /// Unlike the other derived values these are always recomputed, so editing a waist
    /// or hip measurement cannot leave a stale ratio behind. Both are cleared when the
    /// inputs they need are missing.
    public mutating func fillCircumferences(heightCm: Double?) {
        if let waistCm, let heightCm {
            waistToHeightRatio = Metrics.waistToHeightRatio(waistCm: waistCm, heightCm: heightCm)
        } else {
            waistToHeightRatio = nil
        }
        if let waistCm, let hipCm {
            waistToHipRatio = Metrics.waistToHipRatio(waistCm: waistCm, hipCm: hipCm)
        } else {
            waistToHipRatio = nil
        }
    }

    /// Fills BMI, body age, BMR and lean mass for the given profile.
    public mutating func fillProfileDerivedValues(
        heightCm: Double?,
        ageYears: Int?,
        gender: Gender
    ) {
        fillCircumferences(heightCm: heightCm)

        guard let weight = weightKg, weight > 0 else { return }

        if let heightCm, let computed = Metrics.bmi(weightKg: weight, heightCm: heightCm) {
            bmi = computed
        }

        if bmrKcal == nil, let heightCm, let ageYears,
           let bmr = Metrics.bmrKcal(
               weightKg: weight, heightCm: heightCm, ageYears: ageYears, gender: gender
           ) {
            bmrKcal = bmr
        }

        if bodyAge == nil, let heightCm, let bmr = bmrKcal,
           let age = Metrics.bodyAge(
               weightKg: weight, heightCm: heightCm, bmrKcal: bmr, gender: gender
           ) {
            bodyAge = age
        }
    }
}

/// A user profile, independent of persistence.
public struct UserSample: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var gender: Gender
    public var birthDate: Date
    public var heightCm: Double
    public var goalWeightKg: Double?
    public var unitSystem: UnitSystem
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        gender: Gender = .male,
        birthDate: Date = Calendar(identifier: .gregorian).date(byAdding: .year, value: -30, to: .now) ?? .now,
        heightCm: Double = 170,
        goalWeightKg: Double? = nil,
        unitSystem: UnitSystem = .metric,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.gender = gender
        self.birthDate = birthDate
        self.heightCm = heightCm
        self.goalWeightKg = goalWeightKg
        self.unitSystem = unitSystem
        self.createdAt = createdAt
    }

    public var ageYears: Int {
        Metrics.ageYears(birthDate: birthDate)
    }
}
