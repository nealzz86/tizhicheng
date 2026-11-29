import XCTest
@testable import OpenScaleCore

/// Tests for the P0 batch: circumference ratios, the reference-range evaluation and
/// the 香山 (SENSSUN) frame codec.
final class ReferenceAndRatioTests: XCTestCase {

    // MARK: - Circumference ratios

    func testWaistToHeightRatio() {
        XCTAssertEqual(Metrics.waistToHeightRatio(waistCm: 80, heightCm: 160)!, 0.5, accuracy: 0.0001)
        XCTAssertEqual(Metrics.waistToHeightRatio(waistCm: 76.5, heightCm: 170)!, 0.45, accuracy: 0.0001)
        XCTAssertNil(Metrics.waistToHeightRatio(waistCm: 0, heightCm: 170))
        XCTAssertNil(Metrics.waistToHeightRatio(waistCm: 80, heightCm: 0))
    }

    func testWaistToHipRatio() {
        XCTAssertEqual(Metrics.waistToHipRatio(waistCm: 80, hipCm: 100)!, 0.8, accuracy: 0.0001)
        XCTAssertNil(Metrics.waistToHipRatio(waistCm: -1, hipCm: 100))
        XCTAssertNil(Metrics.waistToHipRatio(waistCm: 80, hipCm: 0))
    }

    func testFillCircumferencesWithoutWeight() {
        var sample = MeasurementSample(waistCm: 82, hipCm: 98)
        sample.fillCircumferences(heightCm: 172)
        XCTAssertEqual(sample.waistToHeightRatio!, 82.0 / 172.0, accuracy: 0.0001)
        XCTAssertEqual(sample.waistToHipRatio!, 82.0 / 98.0, accuracy: 0.0001)
    }

    func testFillCircumferencesClearsWhenInputsMissing() {
        var sample = MeasurementSample(waistCm: 82, hipCm: 98, waistToHeightRatio: 0.4, waistToHipRatio: 0.8)
        sample.fillCircumferences(heightCm: nil)
        XCTAssertNil(sample.waistToHeightRatio)
        // The hip ratio only needs the two circumferences, so it is recomputed.
        XCTAssertEqual(sample.waistToHipRatio!, 82.0 / 98.0, accuracy: 0.0001)
    }

    func testFillDerivedValuesIncludesRatios() {
        var sample = MeasurementSample(weightKg: 70, waistCm: 84, hipCm: 96)
        sample.fillDerivedValues(heightCm: 175)
        XCTAssertNotNil(sample.bmi)
        XCTAssertEqual(sample.waistToHeightRatio!, 84.0 / 175.0, accuracy: 0.0001)
        XCTAssertEqual(sample.waistToHipRatio!, 84.0 / 96.0, accuracy: 0.0001)
    }

    func testRatiosRoundTripThroughSubscript() {
        var sample = MeasurementSample()
        sample[.waistToHeight] = 0.52
        sample[.waistToHip] = 0.91
        XCTAssertEqual(sample[.waistToHeight], 0.52)
        XCTAssertEqual(sample[.waistToHip], 0.91)
        XCTAssertTrue(sample[.waistToHeight] == sample.waistToHeightRatio)
    }

    func testRatiosSurviveCSV() {
        let sample = MeasurementSample(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            weightKg: 70,
            waistCm: 84,
            hipCm: 96,
            waistToHeightRatio: 0.48,
            waistToHipRatio: 0.88
        )
        let text = CSVCodec.encode([sample])
        XCTAssertTrue(text.contains("waist_to_height"))
        XCTAssertTrue(text.contains("waist_to_hip"))
        let decoded = CSVCodec.decode(text)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].waistToHeightRatio!, 0.48, accuracy: 0.0001)
        XCTAssertEqual(decoded[0].waistToHipRatio!, 0.88, accuracy: 0.0001)
    }

    func testOldCSVWithoutRatioColumnsStillDecodes() {
        let text = "date,weight_kg,waist_cm\r\n2024-01-02T03:04:05Z,70,84\r\n"
        let decoded = CSVCodec.decode(text)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].waistCm, 84)
        XCTAssertNil(decoded[0].waistToHeightRatio)
    }

    // MARK: - Reference ranges

    private let male40 = MetricReferenceProfile(gender: .male, ageYears: 35, heightCm: 175)
    private let female40 = MetricReferenceProfile(gender: .female, ageYears: 35, heightCm: 162)

    func testBMIStatus() {
        XCTAssertEqual(Metrics.status(for: .bmi, value: 17, profile: male40)?.label, "偏瘦")
        XCTAssertEqual(Metrics.status(for: .bmi, value: 21, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .bmi, value: 25, profile: male40)?.label, "超重")
        XCTAssertEqual(Metrics.status(for: .bmi, value: 25, profile: male40)?.level, .elevated)
        XCTAssertEqual(Metrics.status(for: .bmi, value: 30, profile: male40)?.label, "肥胖")
        XCTAssertEqual(Metrics.status(for: .bmi, value: 30, profile: male40)?.level, .high)
    }

    func testBodyFatBySexAndAge() {
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 15, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 22, profile: male40), .elevated)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 30, profile: male40), .high)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 15, profile: female40), .low)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 28, profile: female40), .normal)

        let male60 = MetricReferenceProfile(gender: .male, ageYears: 65)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 20, profile: male60), .normal)
    }

    func testOneSidedMetricsDoNotFlagTheHealthySide() {
        // A high muscle percentage and a small waist are not problems.
        XCTAssertEqual(Metrics.status(for: .muscle, value: 65, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .waist, value: 60, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .bodyWater, value: 70, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .waist, value: 88, profile: male40), .elevated)
        XCTAssertEqual(Metrics.status(for: .waist, value: 100, profile: male40), .high)
    }

    func testBodyAgeComparesWithProfileAge() {
        XCTAssertEqual(Metrics.status(for: .bodyAge, value: 35, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .bodyAge, value: 39, profile: male40), .elevated)
        XCTAssertEqual(Metrics.status(for: .bodyAge, value: 45, profile: male40), .high)
    }

    func testMassMetricsAreJudgedAsPercent() {
        // 12 kg of fat at 80 kg is 15 %, inside the normal band for a 35-year-old man.
        XCTAssertEqual(Metrics.status(for: .fatMass, value: 12, weightKg: 80, profile: male40), .normal)
        // 28 kg at 80 kg is 35 %, far above.
        XCTAssertEqual(Metrics.status(for: .fatMass, value: 28, weightKg: 80, profile: male40), .high)
        // Without a weight the percentage cannot be known.
        XCTAssertNil(Metrics.status(for: .fatMass, value: 12, weightKg: nil, profile: male40))
    }

    func testWaistRatios() {
        XCTAssertEqual(Metrics.status(for: .waistToHeight, value: 0.45, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .waistToHeight, value: 0.55, profile: male40), .elevated)
        XCTAssertEqual(Metrics.status(for: .waistToHeight, value: 0.7, profile: male40), .high)
        XCTAssertEqual(Metrics.status(for: .waistToHip, value: 0.88, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .waistToHip, value: 0.93, profile: male40), .elevated)
        XCTAssertEqual(Metrics.status(for: .waistToHip, value: 0.88, profile: female40), .elevated)
    }

    func testMetricsWithoutRanges() {
        for type in [MeasurementType.weight, .leanBodyMass, .hip, .chest] {
            XCTAssertNil(Metrics.status(for: type, value: 10, weightKg: 70, profile: male40), type.displayName)
        }
    }

    func testBMRUsesMifflinStJeor() {
        // 35 岁男性 175 cm 70 kg: 10*70 + 6.25*175 - 5*35 + 5 = 1623.75
        XCTAssertEqual(Metrics.status(for: .bmr, value: 1624, weightKg: 70, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .bmr, value: 1200, weightKg: 70, profile: male40), .low)
        // Without a height the predicted BMR is unknown, so nothing is shown.
        XCTAssertNil(Metrics.status(for: .bmr, value: 1600, weightKg: 70, profile: MetricReferenceProfile(gender: .male, ageYears: 35)))
    }

    // MARK: - 香山 SENSSUN

    private func hex(_ string: String) -> Data {
        let cleaned = string.replacingOccurrences(of: " ", with: "")
        var bytes: [UInt8] = []
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2)
            bytes.append(UInt8(cleaned[index..<next], radix: 16) ?? 0)
            index = next
        }
        return Data(bytes)
    }

    func testDecodesLiveWeight() {
        // 0xFF padding, 0xA5 header, 0x0294 = 660 -> 66.0 kg, frame[5] = 0xA0 live.
        let frame = Senssun.decode(hex("ff a5 02 94 00 00 a0 00"))
        XCTAssertEqual(frame, .measurement(.init(weightKg: 66.0, isStable: false)))
    }

    func testDecodesStableWeight() {
        let frame = Senssun.decode(hex("ff a5 02 94 00 00 aa 00"))
        XCTAssertEqual(frame, .measurement(.init(weightKg: 66.0, isStable: true)))
    }

    func testDecodesFatWater() {
        let frame = Senssun.decode(hex("ff b0 00 d2 02 3a"))
        XCTAssertEqual(frame, .fatWater(.init(bodyFatPercent: 21.0, bodyWaterPercent: 57.0)))
    }

    func testDecodesMuscleBoneWithSwappedBytes() {
        // muscle 0x0190 = 400 -> 40.0 %. The firmware swaps the bone bytes, so a
        // bone mass of 3.2 kg (32 tenths = 0x0020) arrives as [4] = 0x00, [3] = 0x20.
        let frame = Senssun.decode(hex("ff c0 01 90 20 00"))
        XCTAssertEqual(frame, .muscleBone(.init(musclePercent: 40.0, boneKg: 3.2)))
    }

    func testDecodesKcal() {
        let frame = Senssun.decode(hex("ff d0 06 5e"))
        XCTAssertEqual(frame, .kcal(.init(kcal: 1630)))
    }

    func testDecodesFailureAndIgnoresPadding() {
        XCTAssertEqual(Senssun.decode(hex("ff be")), .measurementFailed)
        XCTAssertNil(Senssun.decode(hex("ff")))
        XCTAssertNil(Senssun.decode(hex("ff 12 34")))
        XCTAssertNil(Senssun.decode(hex("00 a5 02 94 00 aa")))
    }

    func testDateCommandChecksum() {
        let calendar = Calendar(identifier: .gregorian)
        let date = DateComponents(calendar: calendar, year: 2026, month: 3, day: 1, hour: 9, minute: 30, second: 15).date!
        let command = [UInt8](Senssun.dateCommand(date, calendar: calendar))
        XCTAssertEqual(command.count, 9)
        XCTAssertEqual(command[0], 0xA5)
        XCTAssertEqual(command[1], 0x30)
        XCTAssertEqual(command[2], 26) // 2026 -> 26
        XCTAssertEqual(Int(command[3]) << 8 | Int(command[4]), 60) // 1 March in a non-leap year
        XCTAssertEqual(command[7], UInt8((Int(command[1]) + Int(command[2]) + Int(command[3]) + Int(command[4])) & 0xFF))
        XCTAssertEqual(command[8], 0)
    }

    func testTimeCommand() {
        let calendar = Calendar(identifier: .gregorian)
        let date = DateComponents(calendar: calendar, year: 2026, month: 3, day: 1, hour: 9, minute: 30, second: 15).date!
        let command = [UInt8](Senssun.timeCommand(date, calendar: calendar))
        XCTAssertEqual(command[2], 9)
        XCTAssertEqual(command[3], 30)
        XCTAssertEqual(command[4], 15)
        XCTAssertEqual(command[7], UInt8((0x31 + 9 + 30 + 15) & 0xFF))
    }

    func testUserCommandEncodesSexAndSlot() {
        let male = [UInt8](Senssun.userCommand(ageYears: 35, isMale: true, heightCm: 175))
        XCTAssertEqual(male[2], 15 * 16 + 1)
        XCTAssertEqual(male[3], 35)
        XCTAssertEqual(male[4], 175)

        let female = [UInt8](Senssun.userCommand(ageYears: 28, isMale: false, heightCm: 162, slot: 2))
        XCTAssertEqual(female[2], 2)
        XCTAssertEqual(female[3], 28)
        XCTAssertEqual(female[4], 162)
    }

    func testDriverMatchesByNameAndService() {
        let driver = SenssunDriver()
        let byName = ScaleAdvertisement(name: "SENSSUN FAT", serviceUUIDs: [], manufacturerData: nil, rssi: -50)
        XCTAssertEqual(driver.support(for: byName)?.driverID, SenssunDriver.identifier)

        let byService = ScaleAdvertisement(name: "Scale", serviceUUIDs: ["FFF0"], manufacturerData: nil, rssi: -50)
        XCTAssertNotNil(driver.support(for: byService))

        let other = ScaleAdvertisement(name: "Mi Scale", serviceUUIDs: ["181D"], manufacturerData: nil, rssi: -50)
        XCTAssertNil(driver.support(for: other))
    }

    func testRegistryPrefersSenssunOverStandardProfile() {
        let advertisement = ScaleAdvertisement(
            name: "SENSSUN FAT",
            serviceUUIDs: ["FFF0", "181D"],
            manufacturerData: nil,
            rssi: -50
        )
        XCTAssertEqual(ScaleDriverRegistry.default.match(advertisement)?.support.driverID, SenssunDriver.identifier)
    }

    // MARK: - 香山 IF_B7 广播

    /// `weightHundredths` follows the captured layout: 8120 means 81.20 kg.
    private func broadcastPayload(
        weightHundredths: Int,
        impedance: UInt8,
        status: UInt8,
        includeCompanyID: Bool
    ) -> Data {
        var bytes = [UInt8](repeating: 0, count: 17)
        bytes[10] = UInt8((weightHundredths >> 8) & 0xFF)
        bytes[11] = UInt8(weightHundredths & 0xFF)
        bytes[13] = impedance
        bytes[14] = status
        bytes[15] = 0x00
        bytes[16] = 0x01
        if includeCompanyID {
            bytes = [0x53, 0x53] + bytes
        }
        return Data(bytes)
    }

    func testDecodesBroadcastWeightFromManufacturerData() {
        let data = broadcastPayload(weightHundredths: 8120, impedance: 117, status: 0xA1, includeCompanyID: true)
        XCTAssertEqual(
            SenssunBroadcast.decode(manufacturerData: data),
            .init(weightKg: 81.2, impedanceCode: 117, isStable: true)
        )
    }

    func testDecodesBroadcastLiveFrameWithoutImpedance() {
        let data = broadcastPayload(weightHundredths: 6150, impedance: 0, status: 0x01, includeCompanyID: true)
        XCTAssertEqual(
            SenssunBroadcast.decode(manufacturerData: data),
            .init(weightKg: 61.5, impedanceCode: nil, isStable: false)
        )
    }

    func testDecodesBroadcastWithoutCompanyID() {
        let data = broadcastPayload(weightHundredths: 7165, impedance: 165, status: 0xA1, includeCompanyID: false)
        XCTAssertEqual(SenssunBroadcast.decode(manufacturerData: data)?.weightKg, 71.65)
        XCTAssertEqual(SenssunBroadcast.decode(manufacturerData: data)?.impedanceCode, 165)
    }

    func testIgnoresShortOrImplausibleBroadcasts() {
        XCTAssertNil(SenssunBroadcast.decode(manufacturerData: nil))
        XCTAssertNil(SenssunBroadcast.decode(manufacturerData: Data([0x00, 0x01, 0x02])))
        let zero = broadcastPayload(weightHundredths: 0, impedance: 0, status: 0xA1, includeCompanyID: true)
        XCTAssertNil(SenssunBroadcast.decode(manufacturerData: zero))
    }

    func testDriverClaimsAdvertisementOnlyScaleByName() {
        let advertisement = ScaleAdvertisement(name: "IF_B7", serviceUUIDs: [], manufacturerData: nil, rssi: -60)
        let support = SenssunDriver().support(for: advertisement)
        XCTAssertEqual(support?.driverID, SenssunDriver.identifier)
        XCTAssertEqual(support?.linkMode, .advertisement)
        XCTAssertFalse(support?.capabilities.contains(.bodyComposition) ?? true)
    }

    func testRejectsUnrelatedManufacturerData() {
        // Captured from an unnamed BLE device near the phone: at the IF_B7 offsets it
        // looks like 2.77 kg, which used to be published as a real weigh-in.
        let unrelated = hex("8f 03 2d 11 34 64 6f 64 10 30 41 a2 01 15 26 29 66 73 57 01 03 02")
        XCTAssertNil(SenssunBroadcast.decode(manufacturerData: unrelated))

        let advertisement = ScaleAdvertisement(
            name: "",
            serviceUUIDs: [],
            manufacturerData: unrelated,
            rssi: -60
        )
        XCTAssertNil(SenssunDriver().support(for: advertisement))
    }

    func testDriverKeepsGATTModeForSenssunFat() {
        let advertisement = ScaleAdvertisement(name: "SENSSUN FAT", serviceUUIDs: [], manufacturerData: nil, rssi: -60)
        XCTAssertEqual(SenssunDriver().support(for: advertisement)?.linkMode, .gatt)
    }
}
