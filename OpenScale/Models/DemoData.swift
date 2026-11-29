import Foundation
import SwiftData
import OpenScaleCore

#if DEBUG
/// Seeds an in-memory demo dataset when the app is launched with `-demo`.
/// Used for screenshots and UI verification; never touches the real database.
enum DemoData {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-demo")
    }

    static func seed(in context: ModelContext) {
        let calendar = Calendar(identifier: .gregorian)
        let birth = calendar.date(byAdding: .year, value: -31, to: .now) ?? .now
        let user = UserProfile(
            name: "我",
            gender: .male,
            birthDate: birth,
            heightCm: 172,
            goalWeightKg: 68,
            unitSystem: .metric
        )
        context.insert(user)

        let days = 120
        for offset in stride(from: days, through: 0, by: -2) {
            guard let date = calendar.date(
                byAdding: .day,
                value: -offset,
                to: .now
            ) else { continue }
            let progress = Double(days - offset) / Double(days)
            let weight = 78.6 - 6.4 * progress + Double.random(in: -0.35...0.35)
            let bodyFat = 24.8 - 4.6 * progress + Double.random(in: -0.5...0.5)
            let water = 53.2 + 2.4 * progress + Double.random(in: -0.6...0.6)
            let skeletalMuscle = 31.5 + 2.2 * progress + Double.random(in: -0.4...0.4)
            let muscle = skeletalMuscle + 6.5 + Double.random(in: -0.3...0.3)
            let bone = 3.15 + Double.random(in: -0.05...0.05)
            let protein = 15.8 + 0.9 * progress + Double.random(in: -0.2...0.2)
            let subcutaneousFat = bodyFat * 0.84 + Double.random(in: -0.3...0.3)
            let visceral = 9.2 - 2.4 * progress + Double.random(in: -0.3...0.3)
            let waist = 89.5 - 6.2 * progress + Double.random(in: -0.4...0.4)
            let measurementDate = calendar.date(
                bySettingHour: 7,
                minute: Int.random(in: 5...40),
                second: 0,
                of: date
            ) ?? date

            var sample = MeasurementSample(
                date: measurementDate,
                weightKg: weight,
                bodyFatPercent: bodyFat,
                subcutaneousFatPercent: subcutaneousFat,
                visceralFat: (visceral).rounded(),
                musclePercent: muscle,
                skeletalMusclePercent: skeletalMuscle,
                boneKg: bone,
                bodyWaterPercent: water,
                proteinPercent: protein,
                waistCm: waist,
                hipCm: 96 - 1.6 * progress,
                chestCm: 102 - 2.4 * progress,
                note: offset == 0 ? "早晨空腹" : "",
                source: offset % 6 == 0 ? .bluetooth : .manual
            )
            sample.fillDerivedValues(heightCm: user.heightCm)
            sample.fillProfileDerivedValues(
                heightCm: user.heightCm,
                ageYears: user.ageYears,
                gender: user.gender
            )
            context.insert(MeasurementRecord(sample: sample, userID: user.id))
        }
        try? context.save()

        let b1 = UUID()
        let senssun = UUID()
        SavedDeviceStore.shared.seedForPreview([
            SavedDevice(
                id: senssun,
                name: "SENSSUN FAT",
                customName: "香山体脂秤",
                driverID: SenssunDriver.identifier,
                driverName: "香山 SENSSUN 体脂秤",
                lastConnectedAt: .now.addingTimeInterval(-3600),
                connectCount: 12
            ),
            SavedDevice(
                id: b1,
                name: "AFU-BH-TZ-B1",
                customName: nil,
                driverID: AfuB1Driver.identifier,
                driverName: "薄荷 B1（AFU-BH-TZ-B1）",
                lastConnectedAt: .now.addingTimeInterval(-86_400),
                connectCount: 37
            )
        ], defaultID: senssun)
    }
}
#endif
