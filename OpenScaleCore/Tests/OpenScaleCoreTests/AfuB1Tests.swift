import XCTest
@testable import OpenScaleCore

/// Tests for the AFU-BH-TZ-B1 (薄荷 B1) protocol, using frames captured from the
/// official app so the port stays byte-identical to the Android reference driver.
final class AfuB1Tests: XCTestCase {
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

    private func crc(_ frame: Data) -> UInt8 {
        let raw = [UInt8](frame)
        return UInt8(raw[2..<19].reduce(0) { $0 + Int($1) } & 0x1F)
    }

    // MARK: - Builders

    func testTimeSyncMatchesCapture() {
        let date = Date(timeIntervalSince1970: 1_786_810_554)
        XCTAssertEqual(AfuB1.timeSync(now: date), hex("af4516ba90806a20000000000000000000005f09"))
    }

    func testSyncRequestMatchesCapture() {
        XCTAssertEqual(AfuB1.syncRequest(.first), hex("af45040001afb6171d010002b4c61b560100620f"))
        XCTAssertEqual(AfuB1.syncRequest(.second), hex("af45040103a5f8111d020004b4c61b1d0100620e"))
    }

    func testUserProfileMatchesCapture() {
        let date = Date(timeIntervalSince1970: 1_786_810_580)
        let frame = AfuB1.userProfile(
            variant: .initial,
            now: date,
            user: 1,
            age: 29,
            sex: 1,
            targetKg: 50
        )
        XCTAssertEqual(frame, hex("af453fd490806a0001afb6171d01881303006107"))
    }

    func testProfileVariantsMatchCapturesIgnoringTime() {
        let cases: [(AfuB1.ProfileVariant, String)] = [
            (.getWeighAgain1, "af454ba4826a200001afb6171d01881303006115"),
            (.getWeighAgain2, "af455ba4826a200001afd9171d01881303006108"),
            (.final, "af4568a4826a200001afd9171d01881303006115")
        ]
        for (variant, captured) in cases {
            var built = [UInt8](AfuB1.userProfile(
                variant: variant,
                now: Date(timeIntervalSince1970: 0),
                user: 1,
                age: 29,
                sex: 1,
                targetKg: 50
            ))
            var expected = [UInt8](hex(captured))
            for index in 3...6 {
                built[index] = 0
                expected[index] = 0
            }
            built[19] = 0
            expected[19] = 0
            XCTAssertEqual(built, expected, "variant \(variant)")
        }
    }

    func testHistoryDumpMatchesCapture() {
        let date = Date(timeIntervalSince1970: 1_786_810_432)
        let frame = AfuB1.historyDumpRequest(now: date, user: 1, age: 29, sex: 1, targetKg: 50)
        XCTAssertEqual(frame, hex("af458e4090806a0001afde171d0188130300610a"))
    }

    func testChunkRequestMatchesCapture() {
        XCTAssertEqual(AfuB1.chunkRequest(), hex("af45140000000000000000000000000000005f13"))
    }

    func testAckMatchesCaptures() {
        XCTAssertEqual(
            AfuB1.ack(replyWireType: AfuB1.wireStoredRecord, correlationIndex: 5),
            hex("af45125400050000000000000000000000005f0a")
        )
        XCTAssertEqual(
            AfuB1.ack(replyWireType: AfuB1.wireLiveWeight),
            hex("af45125100000000000000000000000000005f02")
        )
        XCTAssertEqual(
            AfuB1.ack(replyWireType: AfuB1.wireImpedanceResult),
            hex("af45125200000000000000000000000000005f03")
        )
    }

    func testEveryBuiltFrameHasValidCrc() {
        let frames = [
            AfuB1.timeSync(),
            AfuB1.syncRequest(.first),
            AfuB1.syncRequest(.second),
            AfuB1.chunkRequest(),
            AfuB1.ack(replyWireType: AfuB1.wireStoredRecord, correlationIndex: 7),
            AfuB1.historyDumpRequest(age: 30, sex: 0, targetKg: 60),
            AfuB1.userProfile(variant: .final, age: 30, sex: 0, targetKg: 60)
        ]
        for frame in frames {
            XCTAssertEqual(frame.count, AfuB1.frameSize)
            XCTAssertEqual([UInt8](frame)[19] & 0x1F, crc(frame))
        }
    }

    // MARK: - Decoder

    func testDecodeLiveWeight() {
        guard case .liveWeight(let live)? = AfuB1.decode(hex("af45b2ed080002800188384b0000000000005106")) else {
            return XCTFail("expected live weight")
        }
        XCTAssertEqual(live.weightGrams, 60_850)
        XCTAssertEqual(live.mode, 0x02)
        XCTAssertFalse(live.locked)
    }

    func testDecodeLockedLiveWeight() {
        var raw = [UInt8](AfuB1.frame(command: 0, wireType: AfuB1.wireLiveWeight, body: [UInt8](repeating: 0, count: 15)))
        // weight 60850 g + locked bit, endian-swapped like the reference driver.
        let flags = AfuB1.convertIntEndian(0x8000_EDB2)
        raw[2] = UInt8((flags >> 24) & 0xFF)
        raw[3] = UInt8((flags >> 16) & 0xFF)
        raw[4] = UInt8((flags >> 8) & 0xFF)
        raw[5] = UInt8(flags & 0xFF)
        raw[6] = 0x02
        raw[19] = crc(Data(raw))

        guard case .liveWeight(let live)? = AfuB1.decode(Data(raw)) else {
            return XCTFail("expected live weight")
        }
        XCTAssertEqual(live.weightGrams, 60_850)
        XCTAssertTrue(live.locked)
    }

    func testDecodeStoredRecord() {
        guard case .storedRecord(let record)? = AfuB1.decode(hex("af450046a4826a7aee0880000127020000005404")) else {
            return XCTFail("expected stored record")
        }
        XCTAssertEqual(record.historyType, 0)
        XCTAssertEqual(record.sequence, 0)
        XCTAssertEqual(record.timestampEpochSeconds, 1_786_946_630)
        XCTAssertEqual(record.weightGrams, 61_050)
        XCTAssertEqual(record.resistanceOhms, 551)
        XCTAssertTrue(record.locked)
    }

    func testDecodeStoredRecordEncodesSequenceInHeader() {
        let frame = AfuB1.frame(
            command: 0x14,
            wireType: AfuB1.wireStoredRecord,
            body: [UInt8](repeating: 0, count: 15)
        )
        guard case .storedRecord(let record)? = AfuB1.decode(frame) else {
            return XCTFail("expected stored record")
        }
        XCTAssertEqual(record.historyType, 0)
        XCTAssertEqual(record.sequence, 5)
    }

    func testDecodeImpedanceResult() {
        guard case .impedanceResult(let result)? = AfuB1.decode(hex("af4501002702000000000000000000000000521c")) else {
            return XCTFail("expected impedance result")
        }
        XCTAssertTrue(result.valid)
        XCTAssertEqual(result.adcOhms, 551)
    }

    func testDecodeBodyCompositionChunk() {
        guard case .bodyCompositionChunk(let index, let payload)? =
            AfuB1.decode(hex("af4514001058a2e6e8296fe2d7799037224c5f0a")) else {
            return XCTFail("expected chunk")
        }
        XCTAssertEqual(index, 0)
        XCTAssertEqual(payload.count, 14)
    }

    func testDecodeAcknowledgement() {
        guard case .acknowledgement(let command, let operation)? =
            AfuB1.decode(hex("af45125f16000000000000000000000000005f06")) else {
            return XCTFail("expected ack")
        }
        XCTAssertEqual(command, 0x5F)
        XCTAssertEqual(operation, 0x16)
    }

    func testDecodeRejectsPhoneToScaleFrames() {
        XCTAssertNil(AfuB1.decode(AfuB1.userProfile(variant: .initial, age: 29, sex: 1, targetKg: 50)))
        XCTAssertNil(AfuB1.decode(AfuB1.syncRequest(.first)))
    }

    func testDecodeRejectsMalformedFrames() {
        XCTAssertNil(AfuB1.decode(Data([0xAF])))
        XCTAssertNil(AfuB1.decode(Data(repeating: 0, count: 19)))
        XCTAssertNil(AfuB1.decode(Data(repeating: 0, count: 21)))

        var badHeader = [UInt8](AfuB1.timeSync())
        badHeader[0] = 0x00
        XCTAssertNil(AfuB1.decode(Data(badHeader)))

        var badCrc = [UInt8](AfuB1.timeSync())
        badCrc[19] = (badCrc[19] + 1) & 0xFF
        XCTAssertNil(AfuB1.decode(Data(badCrc)))
    }

    // MARK: - Body composition

    func testBodyFatPercentReferenceValues() {
        XCTAssertEqual(
            AfuB1.bodyFatPercent(weightKg: 61.0, heightCm: 175, age: 29, sex: 1, impedanceOhm: 550),
            16.7
        )
        XCTAssertEqual(
            AfuB1.bodyFatPercent(weightKg: 61.1, heightCm: 175, age: 29, sex: 1, impedanceOhm: 545),
            16.6
        )
        XCTAssertNil(AfuB1.bodyFatPercent(weightKg: 61, heightCm: 175, age: 29, sex: 1, impedanceOhm: 0))
    }

    func testBodyCompositionReferenceValues() {
        guard let composition = AfuB1.bodyComposition(
            sex: 1, age: 29, heightCm: 175, weightKg: 61, bodyFatPercent: 16.7
        ) else {
            return XCTFail("expected composition")
        }
        XCTAssertEqual(composition.waterPercent, 56.154_396_166_566_94, accuracy: 1e-9)
        XCTAssertEqual(composition.skeletalMusclePercent, 50.258_186_215_259_99, accuracy: 1e-9)
        XCTAssertEqual(composition.boneMassKg, 2.642_276_048_660_278_3, accuracy: 1e-9)
        XCTAssertEqual(composition.visceralFatIndex, 6)
        XCTAssertEqual(composition.proteinPercent, 22.814_002_990_722_656, accuracy: 1e-9)
        XCTAssertEqual(composition.fatFreeMassKg, 50.812_999_725_341_8, accuracy: 1e-9)

        guard let second = AfuB1.bodyComposition(
            sex: 1, age: 29, heightCm: 175, weightKg: 61.1, bodyFatPercent: 16.6
        ) else {
            return XCTFail("expected composition")
        }
        XCTAssertEqual(second.waterPercent, 56.274_541_362_586_39, accuracy: 1e-9)
        XCTAssertEqual(second.skeletalMusclePercent, 50.365_720_842_320_14, accuracy: 1e-9)
        XCTAssertEqual(second.boneMassKg, 2.649_784_803_390_503, accuracy: 1e-9)
        XCTAssertEqual(second.visceralFatIndex, 5)
        XCTAssertEqual(second.proteinPercent, 22.788_658_142_089_844, accuracy: 1e-9)
        XCTAssertEqual(second.fatFreeMassKg, 50.957_397_460_937_5, accuracy: 1e-9)
    }

    func testBodyCompositionRejectsOutOfRange() {
        XCTAssertNil(AfuB1.bodyComposition(sex: 1, age: 29, heightCm: 175, weightKg: 61, bodyFatPercent: 3.9))
        XCTAssertNil(AfuB1.bodyComposition(sex: 1, age: 29, heightCm: 175, weightKg: 61, bodyFatPercent: 75.5))
        XCTAssertNil(AfuB1.bodyComposition(sex: 1, age: 9, heightCm: 175, weightKg: 61, bodyFatPercent: 20))
        XCTAssertNil(AfuB1.bodyComposition(sex: 1, age: 29, heightCm: 80, weightKg: 61, bodyFatPercent: 20))
        XCTAssertNil(AfuB1.bodyComposition(sex: 1, age: 29, heightCm: 175, weightKg: 250, bodyFatPercent: 20))
    }

    // MARK: - Driver matching

    func testDriverClaimsAFUByServiceAndName() {
        let driver = AfuB1Driver()
        let advertisement = ScaleAdvertisement(name: "AFU-BH-TZ-B1", serviceUUIDs: ["FC50"])
        let support = driver.support(for: advertisement)
        XCTAssertEqual(support?.driverID, AfuB1Driver.identifier)
        XCTAssertTrue(support?.capabilities.contains(.bodyComposition) ?? false)
        XCTAssertTrue(support?.capabilities.contains(.liveWeight) ?? false)
    }

    func testDriverIgnoresStandardScales() {
        let driver = AfuB1Driver()
        XCTAssertNil(driver.support(for: ScaleAdvertisement(name: "QN-Scale", serviceUUIDs: ["181D"])))
        // iOS often reports an advertisement without its service list, so the name alone
        // has to be enough for an AFU scale.
        XCTAssertEqual(
            driver.support(for: ScaleAdvertisement(name: "AFU-BH-TZ-B1", serviceUUIDs: ["181D"]))?.driverID,
            AfuB1Driver.identifier
        )
    }

    func testDriverClaimsByVendorServiceWithoutName() {
        let driver = AfuB1Driver()
        XCTAssertEqual(
            driver.support(for: ScaleAdvertisement(name: "", serviceUUIDs: [AfuB1.writeServiceUUID]))?.driverID,
            AfuB1Driver.identifier
        )
    }

    func testRegistryPrefersAFUDriver() {
        let match = ScaleDriverRegistry.default.match(
            ScaleAdvertisement(name: "AFU-BH-TZ-B1", serviceUUIDs: ["FC50"])
        )
        XCTAssertEqual(match?.driver.id, AfuB1Driver.identifier)

        let standard = ScaleDriverRegistry.default.match(
            ScaleAdvertisement(name: "Scale", serviceUUIDs: ["181D"])
        )
        XCTAssertEqual(standard?.driver.id, StandardWeightScaleDriver().id)
    }
}
