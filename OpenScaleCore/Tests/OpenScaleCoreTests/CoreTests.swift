import XCTest
@testable import OpenScaleCore

final class UnitConversionTests: XCTestCase {
    func testWeightRoundTrip() {
        let pounds = UnitConverter.pounds(fromKilograms: 75)
        XCTAssertEqual(pounds, 165.346_7, accuracy: 0.001)
        XCTAssertEqual(UnitConverter.kilograms(fromPounds: pounds), 75, accuracy: 0.0001)
    }

    func testDisplayWeight() {
        XCTAssertEqual(UnitConverter.displayWeight(kilograms: 70, unit: .kilogram), 70, accuracy: 0.0001)
        XCTAssertEqual(UnitConverter.displayWeight(kilograms: 70, unit: .pound), 154.3236, accuracy: 0.001)
        XCTAssertEqual(UnitConverter.kilograms(fromDisplayWeight: 154.3236, unit: .pound), 70, accuracy: 0.01)
    }

    func testLengthRoundTrip() {
        let inches = UnitConverter.inches(fromCentimeters: 180)
        XCTAssertEqual(inches, 70.866, accuracy: 0.001)
        XCTAssertEqual(UnitConverter.centimeters(fromInches: inches), 180, accuracy: 0.0001)
    }
}

final class MetricsTests: XCTestCase {
    func testBMI() {
        let bmi = try? XCTUnwrap(Metrics.bmi(weightKg: 70, heightCm: 175))
        XCTAssertEqual(bmi ?? 0, 22.857, accuracy: 0.001)
        XCTAssertNil(Metrics.bmi(weightKg: 0, heightCm: 175))
        XCTAssertNil(Metrics.bmi(weightKg: 70, heightCm: 0))
    }

    func testBMICategory() {
        XCTAssertEqual(Metrics.bmiCategory(17), "偏瘦")
        XCTAssertEqual(Metrics.bmiCategory(22), "正常")
        XCTAssertEqual(Metrics.bmiCategory(25), "超重")
        XCTAssertEqual(Metrics.bmiCategory(30), "肥胖")
    }

    func testBMR() {
        let male = Metrics.bmrKcal(weightKg: 70, heightCm: 175, ageYears: 30, gender: .male)
        XCTAssertEqual(male ?? 0, 1648.75, accuracy: 0.01)
        let female = Metrics.bmrKcal(weightKg: 60, heightCm: 165, ageYears: 28, gender: .female)
        XCTAssertEqual(female ?? 0, 1330.25, accuracy: 0.01)
    }

    func testLeanMass() {
        XCTAssertEqual(Metrics.leanBodyMassKg(weightKg: 80, bodyFatPercent: 25) ?? 0, 60, accuracy: 0.0001)
        XCTAssertNil(Metrics.leanBodyMassKg(weightKg: 80, bodyFatPercent: 120))
    }

    func testMassPercentConversion() {
        XCTAssertEqual(Metrics.massKg(weightKg: 80, percent: 25) ?? 0, 20, accuracy: 0.0001)
        XCTAssertEqual(Metrics.percent(weightKg: 80, massKg: 20) ?? 0, 25, accuracy: 0.0001)
        XCTAssertNil(Metrics.massKg(weightKg: 0, percent: 25))
        XCTAssertNil(Metrics.percent(weightKg: 80, massKg: 0))
    }

    func testBodyAge() {
        // BMI 22.86, 30-year-old male: BMR from Mifflin, so body age lands back at 30.
        let bmr = try? XCTUnwrap(
            Metrics.bmrKcal(weightKg: 70, heightCm: 175, ageYears: 30, gender: .male)
        )
        let age = Metrics.bodyAge(weightKg: 70, heightCm: 175, bmrKcal: bmr ?? 0, gender: .male)
        XCTAssertEqual(age ?? 0, 30, accuracy: 0.6)
        XCTAssertNil(Metrics.bodyAge(weightKg: 0, heightCm: 175, bmrKcal: 1600, gender: .male))
        XCTAssertNil(Metrics.bodyAge(weightKg: 70, heightCm: 175, bmrKcal: 0, gender: .male))
    }
}

final class DerivedValuesTests: XCTestCase {
    func testFillsMassFromPercent() {
        var sample = MeasurementSample(
            weightKg: 80,
            bodyFatPercent: 25,
            skeletalMusclePercent: 35,
            boneKg: 3.2,
            bodyWaterPercent: 55,
            proteinPercent: 17
        )
        sample.fillDerivedValues(heightCm: 180)
        XCTAssertEqual(sample.bmi ?? 0, 24.69, accuracy: 0.01)
        XCTAssertEqual(sample.fatMassKg ?? 0, 20, accuracy: 0.0001)
        XCTAssertEqual(sample.skeletalMuscleMassKg ?? 0, 28, accuracy: 0.0001)
        XCTAssertEqual(sample.waterMassKg ?? 0, 44, accuracy: 0.0001)
        XCTAssertEqual(sample.proteinMassKg ?? 0, 13.6, accuracy: 0.0001)
        XCTAssertEqual(sample.leanBodyMassKg ?? 0, 60, accuracy: 0.0001)
        XCTAssertEqual(sample.bonePercent ?? 0, 4, accuracy: 0.0001)
    }

    func testFillsPercentFromMass() {
        var sample = MeasurementSample(weightKg: 100, fatMassKg: 20, boneKg: 4)
        sample.fillDerivedValues(heightCm: nil)
        XCTAssertEqual(sample.bodyFatPercent ?? 0, 20, accuracy: 0.0001)
        XCTAssertEqual(sample.bonePercent ?? 0, 4, accuracy: 0.0001)
        XCTAssertNil(sample.bmi)
    }

    func testKeepsReportedValues() {
        var sample = MeasurementSample(weightKg: 80, bodyFatPercent: 30, fatMassKg: 18)
        sample.fillDerivedValues(heightCm: nil)
        XCTAssertEqual(sample.fatMassKg ?? 0, 18, accuracy: 0.0001)
    }

    func testProfileDerivedValues() {
        var sample = MeasurementSample(weightKg: 70)
        sample.fillProfileDerivedValues(heightCm: 175, ageYears: 30, gender: .male)
        XCTAssertEqual(sample.bmi ?? 0, 22.857, accuracy: 0.001)
        XCTAssertEqual(sample.bmrKcal ?? 0, 1648.75, accuracy: 0.01)
        XCTAssertEqual(sample.bodyAge ?? 0, 30, accuracy: 0.6)
    }

    func testKeepsReportedBMR() {
        var sample = MeasurementSample(weightKg: 70, bmrKcal: 1500)
        sample.fillProfileDerivedValues(heightCm: 175, ageYears: 30, gender: .male)
        XCTAssertEqual(sample.bmrKcal ?? 0, 1500, accuracy: 0.0001)
        // Body age follows the scale's BMR, so it should not read as 30.
        XCTAssertGreaterThan(sample.bodyAge ?? 0, 30)
    }

    func testMeasurementTypesCoverEveryCategory() {
        XCTAssertEqual(MeasurementType.allCases.count, 23)
        XCTAssertEqual(MeasurementType.types(in: .basic).count, 3)
        XCTAssertEqual(MeasurementType.types(in: .fat).count, 5)
        XCTAssertEqual(MeasurementType.types(in: .muscle).count, 6)
        XCTAssertEqual(MeasurementType.types(in: .water).count, 4)
        XCTAssertEqual(MeasurementType.types(in: .other).count, 2)
        XCTAssertEqual(MeasurementType.types(in: .circumference).count, 3)
        for type in MeasurementType.allCases {
            XCTAssertFalse(type.displayName.isEmpty)
            if let massPair = type.massPair {
                XCTAssertEqual(massPair.percentPair, type)
            }
        }
    }

    func testEveryMetricRoundTripsThroughSubscript() {
        var sample = MeasurementSample()
        for (offset, type) in MeasurementType.allCases.enumerated() {
            sample[type] = Double(offset + 1)
        }
        for (offset, type) in MeasurementType.allCases.enumerated() {
            XCTAssertEqual(sample[type] ?? 0, Double(offset + 1), accuracy: 0.0001)
        }
        XCTAssertFalse(sample.isEmpty)
        XCTAssertTrue(MeasurementSample().isEmpty)
    }
}

final class StandardWeightScaleTests: XCTestCase {
    func testParseWeightKilograms() {
        // flags 0x00, 15000 * 0.005 kg = 75 kg
        let data = Data([0x00, 0x98, 0x3A])
        let reading = StandardWeightScaleParser.parseWeightMeasurement(data)
        XCTAssertEqual(reading?.weightKg ?? 0, 75, accuracy: 0.0001)
        XCTAssertNil(reading?.timestamp)
    }

    func testParseWeightWithTimestampAndUser() {
        // flags: timestamp + user id
        var bytes: [UInt8] = [0x06, 0x98, 0x3A]
        bytes += [0xE8, 0x07] // 2024
        bytes += [5, 1, 10, 30, 0]
        bytes += [3] // user id
        let reading = StandardWeightScaleParser.parseWeightMeasurement(Data(bytes))
        XCTAssertEqual(reading?.weightKg ?? 0, 75, accuracy: 0.0001)
        XCTAssertEqual(reading?.userIndex, 3)
        let components = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: try! XCTUnwrap(reading?.timestamp)
        )
        XCTAssertEqual(components.year, 2024)
        XCTAssertEqual(components.month, 5)
        XCTAssertEqual(components.day, 1)
        XCTAssertEqual(components.hour, 10)
        XCTAssertEqual(components.minute, 30)
    }

    func testParseImperialWeight() {
        // flags 0x01 = imperial, raw 16535 * 0.01 lb = 165.35 lb ≈ 75 kg
        let raw = UInt16(16535)
        let data = Data([0x01, UInt8(raw & 0xFF), UInt8(raw >> 8)])
        let reading = StandardWeightScaleParser.parseWeightMeasurement(data)
        XCTAssertEqual(reading?.weightKg ?? 0, 75.0, accuracy: 0.01)
    }

    func testParseBodyComposition() {
        var bytes: [UInt8] = []
        let flags: UInt16 = (1 << 0) | (1 << 1) | (1 << 10) // body fat, timestamp, weight
        bytes += [UInt8(flags & 0xFF), UInt8(flags >> 8)]
        bytes += [0xFA, 0x00] // body fat 250 -> 25.0 %
        bytes += [0xE8, 0x07, 5, 1, 10, 30, 0] // timestamp
        bytes += [0x98, 0x3A] // weight 15000 -> 75 kg
        let reading = StandardWeightScaleParser.parseBodyComposition(Data(bytes))
        XCTAssertEqual(reading?.bodyFatPercent ?? 0, 25, accuracy: 0.0001)
        XCTAssertEqual(reading?.weightKg ?? 0, 75, accuracy: 0.0001)
        XCTAssertNotNil(reading?.timestamp)
    }

    func testBodyCompositionDerivesWaterFromMass() {
        var bytes: [UInt8] = []
        let flags: UInt16 = (1 << 8) | (1 << 10) // water mass, weight
        bytes += [UInt8(flags & 0xFF), UInt8(flags >> 8)]
        bytes += [0x88, 0x13] // water mass 5000 -> 25 kg
        bytes += [0x98, 0x3A] // weight 75 kg
        let reading = StandardWeightScaleParser.parseBodyComposition(Data(bytes))
        XCTAssertEqual(reading?.bodyWaterPercent ?? 0, 33.333, accuracy: 0.01)
    }

    func testRejectsTruncatedData() {
        XCTAssertNil(StandardWeightScaleParser.parseWeightMeasurement(Data([0x00])))
        XCTAssertNil(StandardWeightScaleParser.parseBodyComposition(Data([])))
    }

    func testCurrentTimePayload() {
        var components = DateComponents()
        components.year = 2026
        components.month = 3
        components.day = 9
        components.hour = 14
        components.minute = 5
        components.second = 7
        let date = Calendar(identifier: .gregorian).date(from: components)!
        let payload = StandardWeightScaleParser.currentTimePayload(date: date)
        XCTAssertEqual(payload.count, 10)
        XCTAssertEqual(payload[0], UInt8(2026 & 0xFF))
        XCTAssertEqual(payload[1], UInt8(2026 >> 8))
        XCTAssertEqual(payload[2], 3)
        XCTAssertEqual(payload[3], 9)
        XCTAssertEqual(payload[4], 14)
        XCTAssertEqual(payload[5], 5)
        XCTAssertEqual(payload[6], 7)
    }
}

final class ScaleDriverTests: XCTestCase {
    func testStandardDriverMatchesWeightService() {
        let advertisement = ScaleAdvertisement(name: "AnyScale", serviceUUIDs: ["181D"])
        let match = ScaleDriverRegistry.default.match(advertisement)
        XCTAssertEqual(match?.support.driverID, "standard-weight-profile")
        XCTAssertTrue(match?.support.capabilities.contains(.bodyComposition) ?? false)
    }

    func testStandardDriverMatchesFull128BitUUID() {
        let advertisement = ScaleAdvertisement(
            name: "AnyScale",
            serviceUUIDs: ["0000181D-0000-1000-8000-00805F9B34FB"]
        )
        XCTAssertNotNil(ScaleDriverRegistry.default.match(advertisement))
    }

    func testStandardDriverRejectsOtherDevices() {
        let advertisement = ScaleAdvertisement(name: "Boohee B1", serviceUUIDs: ["FFF0"])
        XCTAssertNil(ScaleDriverRegistry.default.match(advertisement))
    }

    func testUUIDNormalization() {
        XCTAssertEqual(ScaleAdvertisement.normalize("0x181d"), "181D")
        XCTAssertEqual(ScaleAdvertisement.normalize("0000181D-0000-1000-8000-00805F9B34FB"), "181D")
        XCTAssertEqual(ScaleAdvertisement.normalize("FFE0"), "FFE0")
    }
}

final class CSVTests: XCTestCase {
    func testRoundTrip() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let sample = MeasurementSample(
            date: date,
            weightKg: 72.5,
            bmi: 23.4,
            bodyAge: 31,
            bodyFatPercent: 21.3,
            fatMassKg: 15.4,
            subcutaneousFatPercent: 18.2,
            subcutaneousFatMassKg: 13.2,
            visceralFat: 8,
            musclePercent: 40.2,
            muscleMassKg: 29.1,
            skeletalMusclePercent: 33.5,
            skeletalMuscleMassKg: 24.3,
            bonePercent: 4.3,
            boneKg: 3.1,
            bodyWaterPercent: 55.1,
            waterMassKg: 39.9,
            proteinPercent: 16.4,
            proteinMassKg: 11.9,
            leanBodyMassKg: 57.1,
            bmrKcal: 1600,
            waistCm: 82.5,
            hipCm: 94,
            chestCm: 96.5,
            note: "早上, 空腹 \"测试\""
        )
        let csv = CSVCodec.encode([sample])
        let decoded = CSVCodec.decode(csv)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].weightKg ?? 0, 72.5, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].bodyFatPercent ?? 0, 21.3, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].subcutaneousFatMassKg ?? 0, 13.2, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].skeletalMusclePercent ?? 0, 33.5, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].bonePercent ?? 0, 4.3, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].proteinMassKg ?? 0, 11.9, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].waterMassKg ?? 0, 39.9, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].bodyAge ?? 0, 31, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].hipCm ?? 0, 94, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].visceralFat ?? 0, 8, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].note, "早上, 空腹 \"测试\"")
        XCTAssertEqual(decoded[0].date.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 1)
    }

    func testDecodesLegacyChineseHeader() {
        let text = "日期,体重,体脂率,肌肉率,骨量,体水分,内脏脂肪,基础代谢\r\n"
            + "2026-01-02T03:04:05Z,70,21,40,3.1,55,8,1600\r\n"
        let decoded = CSVCodec.decode(text)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.weightKg ?? 0, 70, accuracy: 0.0001)
        XCTAssertEqual(decoded.first?.bodyFatPercent ?? 0, 21, accuracy: 0.0001)
        XCTAssertEqual(decoded.first?.bodyWaterPercent ?? 0, 55, accuracy: 0.0001)
        XCTAssertEqual(decoded.first?.bmrKcal ?? 0, 1600, accuracy: 0.0001)
    }

    func testParsesQuotedRows() {
        let text = "date,weight_kg,note\r\n2026-01-02T03:04:05Z,70,\"a,b\"\r\n"
        let rows = CSVCodec.parseRows(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1], ["2026-01-02T03:04:05Z", "70", "a,b"])
        let decoded = CSVCodec.decode(text)
        XCTAssertEqual(decoded.first?.note, "a,b")
    }

    func testSkipsInvalidRows() {
        let text = "date,weight_kg\nnot-a-date,70\n2026-01-02,71\n"
        let decoded = CSVCodec.decode(text)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.weightKg ?? 0, 71, accuracy: 0.0001)
    }
}

final class BackupTests: XCTestCase {
    func testRoundTrip() throws {
        let user = UserSample(name: "测试用户", gender: .female, heightCm: 165)
        let samples = [
            MeasurementSample(date: Date(timeIntervalSince1970: 1_700_000_000), weightKg: 60),
            MeasurementSample(date: Date(timeIntervalSince1970: 1_700_100_000), weightKg: 59.5, bodyFatPercent: 24)
        ]
        let backup = BackupFile(users: [UserBackup(user: user, measurements: samples)])
        let data = try BackupCodec.encode(backup)
        let decoded = try BackupCodec.decode(data)
        XCTAssertEqual(decoded.users.count, 1)
        XCTAssertEqual(decoded.users[0].user.name, "测试用户")
        XCTAssertEqual(decoded.users[0].measurements.count, 2)
        XCTAssertEqual(decoded.users[0].measurements[1].bodyFatPercent ?? 0, 24, accuracy: 0.0001)
        XCTAssertEqual(decoded.totalMeasurements, 2)
    }

    func testLegacyOtherGenderDecodesAsMale() throws {
        let json = #"{"schemaVersion": 1, "app": "x", "exportedAt": "2026-01-01T00:00:00Z", "users": [{"user": {"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "name": "旧用户", "gender": "other", "birthDate": "2000-01-01T00:00:00Z", "heightCm": 170, "unitSystem": "metric", "createdAt": "2026-01-01T00:00:00Z"}, "measurements": []}]}"#
        let backup = try BackupCodec.decode(Data(json.utf8))
        XCTAssertEqual(backup.users.first?.user.gender, .male)
        XCTAssertEqual(Gender.allCases, [.male, .female])
    }

    func testRejectsFutureSchema() throws {
        let json = #"{"schemaVersion": 99, "app": "x", "exportedAt": "2026-01-01T00:00:00Z", "users": []}"#
        XCTAssertThrowsError(try BackupCodec.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? BackupError, .unsupportedSchema(99))
        }
    }

    func testRejectsGarbage() {
        XCTAssertThrowsError(try BackupCodec.decode(Data("not json".utf8)))
    }
}
