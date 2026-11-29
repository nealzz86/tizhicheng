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

    /// Bands follow 肥胖症基层诊疗指南（2019年）: normal is 10–20 % for men and
    /// 15–25 % for women, obesity starts above 25 % / 30 %.
    func testBodyFatUsesChineseGuidelineBands() {
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 15, profile: male40), .normal)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 8, profile: male40), .low)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 22, profile: male40), .elevated)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 30, profile: male40), .high)

        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 12, profile: female40), .low)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 20, profile: female40), .normal)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 28, profile: female40), .elevated)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 32, profile: female40), .high)

        // The Chinese bands do not change with age: 20 % is the upper edge for a man.
        let male60 = MetricReferenceProfile(gender: .male, ageYears: 65)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 20, profile: male60), .normal)
        XCTAssertEqual(Metrics.status(for: .bodyFat, value: 24, profile: male60), .elevated)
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

    /// Every advertisement that produced a fake record on 2026-11-29 11:06–11:07.
    /// The old decoder accepted any payload whose bytes 12–13 read 1…400 kg and called
    /// byte 16 "stable" whenever it was not 0x01, so a TV remote and a nearby appliance
    /// became 2.77 / 123.55 / 5.11 kg weigh-ins.
    func testRejectsEveryCapturedFalsePositive() {
        let payloads = [
            "8f 03 2d 11 34 64 6f 64 10 30 41 a2 01 15 26 29 66 73 57 01 03 02",
            "a8 06 01 33 31 30 41 31 32 38 30 43 41 30 33 32 39",
            "2d 01 13 00 01 27 82 00 00 00 00 40 01 ff fd d3 85 00 00"
        ]
        for payload in payloads {
            XCTAssertNil(
                SenssunBroadcast.decode(manufacturerData: hex(payload)),
                "should not decode \(payload)"
            )
        }
    }

    /// A named device is never claimed by its data, even when the bytes happen to line up.
    /// "midea" is an appliance near the phone, not a scale.
    func testNamedNonScaleDeviceIsNeverClaimed() {
        let advertisement = ScaleAdvertisement(
            name: "midea",
            serviceUUIDs: [],
            manufacturerData: hex("a8 06 01 33 31 30 41 31 32 38 30 43 41 30 33 32 39"),
            rssi: -55
        )
        XCTAssertNil(SenssunDriver().support(for: advertisement))
    }

    func testRealIF_B7FrameStillDecodes() {
        // Captured on the phone at 11:11 while standing on the scale: company ID 00 01,
        // 0x19E1 = 6625 hundredths = 66.25 kg, status 0x01 (settling).
        let captured = hex("00 01 02 03 11 18 7a 93 d3 4d 86 02 19 e1 00 00 01 17 14")
        let reading = SenssunBroadcast.decode(manufacturerData: captured)
        XCTAssertEqual(reading?.weightKg, 66.25)
        XCTAssertEqual(reading?.isStable, false)
        XCTAssertEqual(reading?.impedanceCode, nil)
    }

    func testDriverKeepsGATTModeForSenssunFat() {
        let advertisement = ScaleAdvertisement(name: "SENSSUN FAT", serviceUUIDs: [], manufacturerData: nil, rssi: -60)
        XCTAssertEqual(SenssunDriver().support(for: advertisement)?.linkMode, .gatt)
    }

    // MARK: - 香山广播的体成分估算

    func testEstimatesCompositionFromWeightAndProfile() {
        let estimate = SenssunBroadcast.estimateComposition(
            weightKg: 68.9,
            heightCm: 175,
            ageYears: 40,
            isMale: true
        )
        // 1.20 * 22.50 + 0.23 * 40 - 10.8 - 5.4 = 20.0, plus the 1.7 pp Han offset.
        XCTAssertEqual(estimate?.bodyFatPercent ?? 0, 21.7, accuracy: 0.15)
        XCTAssertEqual(estimate?.bodyWaterPercent ?? 0, 57.3, accuracy: 0.15)
        XCTAssertEqual(estimate?.boneKg ?? 0, 2.8, accuracy: 0.1)
        XCTAssertEqual(estimate?.musclePercent ?? 0, 74.2, accuracy: 0.2)
        XCTAssertEqual(estimate?.visceralFat ?? 0, 6.7, accuracy: 0.2)
    }

    func testCompositionEstimateUsesFemaleEquation() {
        let estimate = SenssunBroadcast.estimateComposition(
            weightKg: 60,
            heightCm: 165,
            ageYears: 30,
            isMale: false
        )
        // 1.20 * 22.04 + 0.23 * 30 - 5.4 = 27.95, plus the 0.8 pp Han offset.
        XCTAssertEqual(estimate?.bodyFatPercent ?? 0, 28.7, accuracy: 0.15)
    }

    func testCompositionEstimateKeepsChildEquationUncorrected() {
        // The Beijing offset was measured in adults, so under 16 keeps the published
        // child equation: 1.51 * 17.78 - 0.70 * 12 - 3.6 + 1.4 = 16.2.
        let estimate = SenssunBroadcast.estimateComposition(
            weightKg: 40,
            heightCm: 150,
            ageYears: 12,
            isMale: true
        )
        XCTAssertEqual(estimate?.bodyFatPercent ?? 0, 16.2, accuracy: 0.15)
    }

    func testCompositionEstimateRejectsMissingProfile() {
        XCTAssertNil(SenssunBroadcast.estimateComposition(weightKg: 68, heightCm: 0, ageYears: 40, isMale: true))
        XCTAssertNil(SenssunBroadcast.estimateComposition(weightKg: 0, heightCm: 175, ageYears: 40, isMale: true))
        XCTAssertNil(SenssunBroadcast.estimateComposition(weightKg: 68, heightCm: 175, ageYears: 0, isMale: true))
    }

    func testCompositionEstimateClampsExtremes() {
        let estimate = SenssunBroadcast.estimateComposition(
            weightKg: 200,
            heightCm: 150,
            ageYears: 70,
            isMale: false
        )
        XCTAssertNotNil(estimate)
        XCTAssertLessThanOrEqual(estimate?.bodyFatPercent ?? 0, 60)
        XCTAssertGreaterThanOrEqual(estimate?.visceralFat ?? 0, 1)
        XCTAssertLessThanOrEqual(estimate?.visceralFat ?? 0, 30)
    }
}
