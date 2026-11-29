import Foundation
import SwiftData
import OpenScaleCore

@Model
final class UserProfile {
    @Attribute(.unique) var id: UUID
    var name: String
    var genderRaw: String
    var birthDate: Date
    var heightCm: Double
    var goalWeightKg: Double?
    var unitSystemRaw: String
    var createdAt: Date

    init(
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
        self.genderRaw = gender.rawValue
        self.birthDate = birthDate
        self.heightCm = heightCm
        self.goalWeightKg = goalWeightKg
        self.unitSystemRaw = unitSystem.rawValue
        self.createdAt = createdAt
    }

    var gender: Gender {
        get { Gender.stored(genderRaw) }
        set { genderRaw = newValue.rawValue }
    }

    var unitSystem: UnitSystem {
        get { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
        set { unitSystemRaw = newValue.rawValue }
    }

    var weightUnit: WeightUnit { unitSystem.weightUnit }
    var lengthUnit: LengthUnit { unitSystem.lengthUnit }
    var ageYears: Int { Metrics.ageYears(birthDate: birthDate) }

    var sample: UserSample {
        UserSample(
            id: id,
            name: name,
            gender: gender,
            birthDate: birthDate,
            heightCm: heightCm,
            goalWeightKg: goalWeightKg,
            unitSystem: unitSystem,
            createdAt: createdAt
        )
    }
}

@Model
final class MeasurementRecord {
    @Attribute(.unique) var id: UUID
    var userID: UUID
    var date: Date

    // 基本指标
    var weightKg: Double?
    var bmi: Double?
    var bodyAge: Double?

    // 脂肪相关
    var bodyFatPercent: Double?
    var fatMassKg: Double?
    var subcutaneousFatPercent: Double?
    var subcutaneousFatMassKg: Double?
    var visceralFat: Double?

    // 肌肉与骨骼
    var musclePercent: Double?
    var muscleMassKg: Double?
    var skeletalMusclePercent: Double?
    var skeletalMuscleMassKg: Double?
    var bonePercent: Double?
    var boneKg: Double?

    // 水分与蛋白质
    var bodyWaterPercent: Double?
    var waterMassKg: Double?
    var proteinPercent: Double?
    var proteinMassKg: Double?

    // 其他
    var leanBodyMassKg: Double?
    var bmrKcal: Double?

    // 围度
    var waistCm: Double?
    var hipCm: Double?
    var chestCm: Double?
    var waistToHeightRatio: Double?
    var waistToHipRatio: Double?

    var note: String
    var sourceRaw: String

    init(
        id: UUID = UUID(),
        userID: UUID,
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
        self.userID = userID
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
        self.sourceRaw = source.rawValue
    }

    convenience init(sample: MeasurementSample, userID: UUID) {
        self.init(
            id: sample.id,
            userID: userID,
            date: sample.date,
            weightKg: sample.weightKg,
            bmi: sample.bmi,
            bodyAge: sample.bodyAge,
            bodyFatPercent: sample.bodyFatPercent,
            fatMassKg: sample.fatMassKg,
            subcutaneousFatPercent: sample.subcutaneousFatPercent,
            subcutaneousFatMassKg: sample.subcutaneousFatMassKg,
            visceralFat: sample.visceralFat,
            musclePercent: sample.musclePercent,
            muscleMassKg: sample.muscleMassKg,
            skeletalMusclePercent: sample.skeletalMusclePercent,
            skeletalMuscleMassKg: sample.skeletalMuscleMassKg,
            bonePercent: sample.bonePercent,
            boneKg: sample.boneKg,
            bodyWaterPercent: sample.bodyWaterPercent,
            waterMassKg: sample.waterMassKg,
            proteinPercent: sample.proteinPercent,
            proteinMassKg: sample.proteinMassKg,
            leanBodyMassKg: sample.leanBodyMassKg,
            bmrKcal: sample.bmrKcal,
            waistCm: sample.waistCm,
            hipCm: sample.hipCm,
            chestCm: sample.chestCm,
            waistToHeightRatio: sample.waistToHeightRatio,
            waistToHipRatio: sample.waistToHipRatio,
            note: sample.note,
            source: sample.source
        )
    }

    var source: MeasurementSource {
        get { MeasurementSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    subscript(type: MeasurementType) -> Double? {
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

    var sample: MeasurementSample {
        MeasurementSample(
            id: id,
            date: date,
            weightKg: weightKg,
            bmi: bmi,
            bodyAge: bodyAge,
            bodyFatPercent: bodyFatPercent,
            fatMassKg: fatMassKg,
            subcutaneousFatPercent: subcutaneousFatPercent,
            subcutaneousFatMassKg: subcutaneousFatMassKg,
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
            waistCm: waistCm,
            hipCm: hipCm,
            chestCm: chestCm,
            waistToHeightRatio: waistToHeightRatio,
            waistToHipRatio: waistToHipRatio,
            note: note,
            source: source
        )
    }

    /// Copies every metric value from a sample onto this record.
    func apply(_ sample: MeasurementSample) {
        date = sample.date
        for type in MeasurementType.allCases {
            self[type] = sample[type]
        }
        note = sample.note
    }

    var isEmpty: Bool {
        MeasurementType.allCases.allSatisfy { self[$0] == nil }
    }
}

enum UserBootstrap {
    /// Creates the first profile on a fresh install.
    @discardableResult
    static func ensureDefaultUser(in context: ModelContext) -> UserProfile? {
        let descriptor = FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])
        if let existing = try? context.fetch(descriptor), let first = existing.first {
            return first
        }
        let user = UserProfile(name: "我")
        context.insert(user)
        try? context.save()
        return user
    }
}
