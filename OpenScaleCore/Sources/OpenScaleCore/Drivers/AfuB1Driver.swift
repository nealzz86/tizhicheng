import Foundation

/// Wire protocol of the AFU-BH-TZ-B1 body-fat scale (薄荷 B1 / AFU 联名款),
/// ported from the Android openScale driver (`AfuB1Lib.kt`).
///
/// Every frame is 20 bytes in both directions:
///
///     [0xAF][0x45][sub-command @2][body @3...17][wire type @18][crc @19]
///
/// `crc = sum(raw[2...18]) & 0x1F`.
public enum AfuB1 {
    public static let frameSize = 20
    /// Service advertised by the scale during scanning.
    public static let advertisedService = "FC50"
    /// GATT service / characteristic used to write commands.
    public static let vendorServicePrefix = "AF000000"
    public static let writeServiceUUID = "AF000000-9F2D-4C8A-8D6F-6A7B45F90000"
    public static let writeCharacteristicUUID = "AF000002-9F2D-4C8A-8D6F-6A7B45F90000"

    public static let wireStoredRecord: UInt8 = 0x54
    public static let wireImpedanceResult: UInt8 = 0x52
    public static let wireLiveWeight: UInt8 = 0x51
    public static let wireControl: UInt8 = 0x5F
    public static let wireSyncRequest: UInt8 = 0x62
    public static let wireUserProfile: UInt8 = 0x61

    public static let cmdTimeSync: UInt8 = 0x16
    public static let cmdSyncRequest: UInt8 = 0x04
    public static let cmdAck: UInt8 = 0x12
    public static let cmdBodyCompositionChunk: UInt8 = 0x14
    public static let cmdHistoryDump: UInt8 = 0x8E

    /// Purpose of a user-profile frame (sub-command of wire type 0x61).
    public enum ProfileVariant: UInt8 {
        case initial = 0x3F
        case getWeighAgain1 = 0x4B
        case getWeighAgain2 = 0x5B
        case final = 0x68

        var openByte: UInt8 {
            switch self {
            case .initial, .getWeighAgain1: return 0xB6
            case .getWeighAgain2, .final: return 0xD9
            }
        }
    }

    public enum SyncRequestVariant {
        case first
        case second
    }

    // MARK: - Decoded frames

    public struct StoredRecord: Equatable, Sendable {
        public var historyType: Int
        public var sequence: Int
        public var timestampEpochSeconds: Int
        public var weightGrams: Int
        public var hasElectrode: Bool
        public var hasHeartRate: Bool
        public var hasPhaseAngle: Bool
        public var hasZx: Bool
        public var hasTemperature: Bool
        public var locked: Bool
        public var resistanceOhms: Int
    }

    public struct LiveWeight: Equatable, Sendable {
        public var weightGrams: Int
        public var mode: Int
        public var locked: Bool
    }

    public struct ImpedanceResult: Equatable, Sendable {
        public var valid: Bool
        public var adcOhms: Int
    }

    public enum DecodedFrame: Equatable, Sendable {
        case storedRecord(StoredRecord)
        case liveWeight(LiveWeight)
        case impedanceResult(ImpedanceResult)
        case bodyCompositionChunk(index: UInt8, payload: [UInt8])
        case acknowledgement(replyCommand: UInt8, replyOperation: UInt8)
        case control(command: UInt8)
    }

    // MARK: - Decoding

    public static func decode(_ data: Data) -> DecodedFrame? {
        let raw = [UInt8](data)
        guard raw.count == frameSize, raw[0] == 0xAF, raw[1] == 0x45 else { return nil }
        guard crc(raw) == (raw[19] & 0x1F) else { return nil }

        let command = raw[2]
        switch raw[18] {
        case wireStoredRecord:
            return .storedRecord(parseStoredRecord(command: command, raw: raw))
        case wireImpedanceResult:
            return .impedanceResult(ImpedanceResult(
                valid: command == 0x01,
                adcOhms: le16(raw, 4)
            ))
        case wireLiveWeight:
            return .liveWeight(parseLiveWeight(raw))
        case wireControl:
            switch command {
            case cmdBodyCompositionChunk:
                return .bodyCompositionChunk(
                    index: raw[3],
                    payload: Array(raw[4..<18])
                )
            case cmdAck:
                return .acknowledgement(replyCommand: raw[3], replyOperation: raw[4])
            default:
                return .control(command: command)
            }
        case wireSyncRequest, wireUserProfile:
            return nil // phone -> scale only
        default:
            return nil
        }
    }

    private static func parseStoredRecord(command: UInt8, raw: [UInt8]) -> StoredRecord {
        let timestamp = Int(le32(raw, 3))
        let flags = convertIntEndian(be32(raw, 7))
        return StoredRecord(
            historyType: Int(command & 0x03),
            sequence: Int((command >> 2) & 0x3F),
            timestampEpochSeconds: timestamp,
            weightGrams: Int(flags & 0x3_FFFF),
            hasElectrode: bit(flags, 24),
            hasHeartRate: bit(flags, 25),
            hasPhaseAngle: bit(flags, 26),
            hasZx: bit(flags, 27),
            hasTemperature: bit(flags, 28),
            locked: bit(flags, 31),
            resistanceOhms: le16(raw, 13)
        )
    }

    private static func parseLiveWeight(_ raw: [UInt8]) -> LiveWeight {
        let flags = convertIntEndian(be32(raw, 2))
        return LiveWeight(
            weightGrams: Int(flags & 0x3_FFFF),
            mode: Int(raw[6]),
            locked: bit(flags, 31)
        )
    }

    // MARK: - Command building

    /// Time-sync frame (0x5F / 0x16).
    public static func timeSync(now: Date = .now) -> Data {
        var body = time4(now)
        body.append(0x20)
        body.append(contentsOf: [UInt8](repeating: 0, count: 10))
        return frame(command: cmdTimeSync, wireType: wireControl, body: body)
    }

    /// One of the two sync-request frames of the handshake (0x62 / 0x04).
    public static func syncRequest(_ variant: SyncRequestVariant) -> Data {
        let body: [UInt8] = variant == .first
            ? [0x00, 0x01, 0xAF, 0xB6, 0x17, 0x1D, 0x01, 0x00, 0x02, 0xB4, 0xC6, 0x1B, 0x56, 0x01, 0x00]
            : [0x01, 0x03, 0xA5, 0xF8, 0x11, 0x1D, 0x02, 0x00, 0x04, 0xB4, 0xC6, 0x1B, 0x1D, 0x01, 0x00]
        return frame(command: cmdSyncRequest, wireType: wireSyncRequest, body: body)
    }

    /// User-profile frame (0x61 / variant code). `sex`: 1 = male, 0 = female.
    public static func userProfile(
        variant: ProfileVariant,
        now: Date = .now,
        user: Int = 1,
        age: Int,
        sex: Int,
        targetKg: Double
    ) -> Data {
        var body = time4(now)
        body.append(contentsOf: profileTail(
            openByte: variant.openByte,
            user: user,
            age: age,
            sex: sex,
            targetKg: targetKg
        ))
        return frame(command: variant.rawValue, wireType: wireUserProfile, body: body)
    }

    /// Asks the scale to export its whole history queue (0x61 / 0x8E).
    public static func historyDumpRequest(
        now: Date = .now,
        user: Int = 1,
        age: Int,
        sex: Int,
        targetKg: Double
    ) -> Data {
        var body = time4(now)
        body.append(contentsOf: profileTail(
            openByte: 0xDE,
            user: user,
            age: age,
            sex: sex,
            targetKg: targetKg
        ))
        return frame(command: cmdHistoryDump, wireType: wireUserProfile, body: body)
    }

    private static func profileTail(
        openByte: UInt8,
        user: Int,
        age: Int,
        sex: Int,
        targetKg: Double
    ) -> [UInt8] {
        let targetX100 = UInt16(truncatingIfNeeded: Int((targetKg * 100).rounded()))
        return [
            0x00,
            UInt8(truncatingIfNeeded: user),
            0xAF,
            openByte,
            0x17,
            UInt8(truncatingIfNeeded: age),
            UInt8(truncatingIfNeeded: sex),
            UInt8(targetX100 & 0xFF),
            UInt8(targetX100 >> 8),
            0x03,
            0x00
        ]
    }

    /// Acknowledges a received frame (0x5F / 0x12).
    public static func ack(replyWireType: UInt8, correlationIndex: Int = 0) -> Data {
        var body: [UInt8] = [replyWireType, 0x00, UInt8(truncatingIfNeeded: correlationIndex)]
        body.append(contentsOf: [UInt8](repeating: 0, count: 12))
        return frame(command: cmdAck, wireType: wireControl, body: body)
    }

    /// Requests the report chunks of the last weigh (0x5F / 0x14).
    public static func chunkRequest() -> Data {
        frame(command: cmdBodyCompositionChunk, wireType: wireControl, body: [UInt8](repeating: 0, count: 15))
    }

    // MARK: - Body composition

    public struct BodyComposition: Equatable, Sendable {
        public var waterPercent: Double
        public var skeletalMusclePercent: Double
        public var boneMassKg: Double
        public var visceralFatIndex: Int
        public var proteinPercent: Double
        public var fatFreeMassKg: Double
    }

    /// Sex-aware body-fat percentage. Returns nil for zero impedance.
    public static func bodyFatPercent(
        weightKg: Double,
        heightCm: Double,
        age: Int,
        sex: Int,
        impedanceOhm: Double
    ) -> Double? {
        guard impedanceOhm != 0 else { return nil }
        let h = Float(heightCm / 100.0)
        let hd = Double(h)
        let h2 = hd * hd
        var r: Double

        if sex == 1 {
            let h2f = Double(h * (h * -486583.0))
            r = 1625303.0 / impedanceOhm / impedanceOhm
            r += 9.146 * weightKg / h2 / impedanceOhm
            r += h2f / weightKg / impedanceOhm + 61.8
            r += -251.193 * h2 / weightKg / Double(age)
            r += impedanceOhm * -0.0139
            r += Double(age) * 0.05975
        } else {
            let h2f = Double(h * (h * -382280.0))
            r = -186.422 * h2 / weightKg + 58.82
            r += h2f / weightKg / impedanceOhm
            r += 128.005 * weightKg / hd / impedanceOhm
            r += -0.0728 * weightKg / hd
            r += 7816.359 / hd / impedanceOhm
            r += -3.333 * weightKg / h2 / Double(age)
        }

        let clamped = min(max(Float(r), 5), 80)
        return (Double(clamped) * 10.0).rounded(.toNearestOrEven) / 10.0
    }

    /// Derives water, skeletal muscle, bone mass, visceral fat, protein and fat-free mass.
    public static func bodyComposition(
        sex: Int,
        age: Int,
        heightCm: Double,
        weightKg: Double,
        bodyFatPercent: Double
    ) -> BodyComposition? {
        guard sex <= 1, (10...99).contains(age) else { return nil }
        let heightF = Float(heightCm)
        let weightF = Float(weightKg)
        guard heightF >= 90, heightF <= 240, weightF >= 10, weightF <= 200 else { return nil }

        let bf = Double(Float(bodyFatPercent))
        let w = Double(weightF)
        let h = Double(heightF)

        let bandLow: Bool
        let bandHigh: Bool
        if (bf <= 4.0 && bf <= 3.999) || (bf >= 75.0 && (bf <= 74.999 || bf > 75.001)) {
            return nil
        }
        bandLow = bf <= 4.0
        bandHigh = bf >= 75.0

        let bmi = Float(w * 10000.0 / Double(heightF * heightF))

        let num: Double
        let denom: Double
        if sex == 0 {
            if age <= 15 {
                num = Double(Float(Double(Float(-556421.0 / Double(bmi))) + 17387.0))
                denom = bf - 44.19
            } else {
                num = Double(Float(Double(Float(-518695.0 / Double(bmi))) + 15802.0))
                denom = bf - 42.86 + Double(age) * -0.057
            }
        } else {
            if age <= 15 {
                num = Double(Float(Double(Float(-506791.0 / Double(bmi))) + 12009.0))
                denom = bf - 63.25 + Double(age) * 1.121
            } else {
                num = Double(Float(Double(Float(-460857.0 / Double(bmi))) + 10645.0))
                denom = bf - 37.74 + Double(age) * -0.0511
            }
        }
        let recomputedBf = Float(num / denom)

        let c0: Float
        if bandLow {
            c0 = Float(sex == 0 ? 66.5 : 66.0)
        } else if bandHigh {
            c0 = Float(sex == 0 ? 18.0 : 15.0)
        } else if sex == 0 {
            var s2 = Float(3752.4 * h)
            s2 *= heightF
            var s3 = Float(444.93 + Double(Float(556707.0 / Double(recomputedBf))))
            s2 /= recomputedBf
            s3 /= weightF
            s2 = Float(Double(s2) / 10000.0)
            let sa = Float(10276.0 / Double(recomputedBf))
            s2 = s3 + s2
            c0 = Float(24.305 + Double(s2 - sa))
        } else {
            var s2 = Float(3705.3 * h)
            s2 *= heightF
            var s3 = Float(299.43 + Double(Float(696819.0 / Double(recomputedBf))))
            s2 /= recomputedBf
            s3 /= weightF
            s2 = Float(Double(s2) / 10000.0)
            let sa = Float(10770.0 / Double(recomputedBf))
            s2 = s3 + s2
            c0 = Float(29.61 + Double(s2 - sa))
        }
        let c4 = Float(Double(c0) * w / 100.0)

        let boneMassKg: Float
        if bandLow || bandHigh {
            let fac: Float = bandLow
                ? Float(sex == 0 ? 5.8 : 5.0)
                : Float(sex == 0 ? 1.6 : 1.3)
            boneMassKg = Float(Double(Float(w * Double(fac))) / 100.0)
        } else {
            let fac = Double(sex == 0 ? 0.061 : 0.052)
            let p1 = Float(w * fac)
            let p2 = Float(100.0 - bf)
            boneMassKg = Float(Double(p1) * Double(p2) / 100.0)
        }

        let s1: Float
        let s4: Float
        if bandLow {
            s1 = Float(sex == 0 ? 56.6 : 59.0)
            s4 = Float(sex == 0 ? 90.2 : 91.0)
        } else if bandHigh {
            s1 = Float(sex == 0 ? 15.1 : 17.9)
            s4 = Float(sex == 0 ? 23.4 : 23.7)
        } else {
            s1 = sex == 0 ? c0 * 0.857 - 0.36 : c0 * 0.895
            let mf: Float = sex == 0 ? 0.939 : 0.948
            s4 = mf * (100 - Float(bf))
        }
        let skeletalMusclePercent = Double(Float(Double(Float(Double(s1) * w)) / 100.0)) * 100.0 / w

        let muscleKg = Float(Double(Float(Double(s4) * w)) / 100.0)
        let proteinRate = Float((Double(muscleKg) - Double(c4)) * 100.0 / w)

        let vfal: Int
        if bandLow {
            vfal = 1
        } else if bandHigh {
            vfal = 30
        } else if sex == 1 {
            let bf64 = Double(recomputedBf)
            var acc = 77.216 / bf64 + 0.068
            acc *= w
            let d17 = acc + 0.5
            var d5 = Double(Float(-5489.0 / bf64)) + 2.8
            d5 *= h
            d5 *= h
            var d6 = d17 + d5 / 10000.0
            d6 += 6096.3 / bf64
            let score = -1.22 + (d6 + 0.1668 * Double(age))
            guard score.isFinite else { return nil }
            let raw = Int(score)
            vfal = raw <= 0 ? 1 : (raw > 30 ? 30 : raw)
        } else {
            let bf64 = Double(recomputedBf)
            var acc = 71.92 / bf64 + 0.0876
            acc *= w
            let d17 = acc + 0.5
            var d5 = Double(Float(-1261.7 / bf64)) - 2.88
            d5 *= h
            d5 *= h
            var d6 = d17 + d5 / 10000.0
            d6 += -1545.6 / bf64
            let score = 5.9 + (d6 + 0.068 * Double(age))
            guard score.isFinite else { return nil }
            let raw = Int(score)
            vfal = raw <= 0 ? 1 : (raw > 30 ? 30 : raw)
        }

        let bonePct = Double(boneMassKg) * 100.0 / w
        let fatMassKg = Float(w * bf)
        let fatFreeMassKg = Float(w + Double(Float(Double(fatMassKg) / -100.0)))

        return BodyComposition(
            waterPercent: 100.0 - bf - bonePct - Double(proteinRate),
            skeletalMusclePercent: skeletalMusclePercent,
            boneMassKg: Double(boneMassKg),
            visceralFatIndex: vfal,
            proteinPercent: Double(proteinRate),
            fatFreeMassKg: Double(fatFreeMassKg)
        )
    }

    // MARK: - Byte helpers

    static func frame(command: UInt8, wireType: UInt8, body: [UInt8]) -> Data {
        precondition(body.count == 15, "AFU frame body must be 15 bytes, got \(body.count)")
        var bytes = [UInt8](repeating: 0, count: frameSize)
        bytes[0] = 0xAF
        bytes[1] = 0x45
        bytes[2] = command
        for (index, value) in body.enumerated() {
            bytes[3 + index] = value
        }
        bytes[18] = wireType
        bytes[19] = crc(bytes)
        return Data(bytes)
    }

    static func crc(_ raw: [UInt8]) -> UInt8 {
        var sum = 0
        for index in 2..<19 {
            sum += Int(raw[index])
        }
        return UInt8(sum & 0x1F)
    }

    static func convertIntEndian(_ value: UInt32) -> UInt32 {
        ((value & 0xFF) << 24)
            | ((value & 0xFF00) << 8)
            | ((value >> 8) & 0xFF00)
            | ((value >> 24) & 0xFF)
    }

    static func time4(_ date: Date) -> [UInt8] {
        let seconds = UInt32(truncatingIfNeeded: Int(date.timeIntervalSince1970))
        let value = convertIntEndian(seconds)
        return [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
    }

    static func le16(_ raw: [UInt8], _ offset: Int) -> Int {
        Int(raw[offset]) | (Int(raw[offset + 1]) << 8)
    }

    static func le32(_ raw: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(raw[offset])
            | (UInt32(raw[offset + 1]) << 8)
            | (UInt32(raw[offset + 2]) << 16)
            | (UInt32(raw[offset + 3]) << 24)
    }

    static func be32(_ raw: [UInt8], _ offset: Int) -> UInt32 {
        (UInt32(raw[offset]) << 24)
            | (UInt32(raw[offset + 1]) << 16)
            | (UInt32(raw[offset + 2]) << 8)
            | UInt32(raw[offset + 3])
    }

    static func bit(_ value: UInt32, _ index: Int) -> Bool {
        ((value >> UInt32(index)) & 1) == 1
    }
}

/// Driver that claims AFU / 薄荷 B1 scales.
public struct AfuB1Driver: ScaleDriver {
    public static let identifier = "afu-b1"

    public var id: String { Self.identifier }

    public init() {}

    public var displayName: String { "AFU-BH-TZ-B1（薄荷 B1）" }

    public func support(for advertisement: ScaleAdvertisement) -> ScaleDeviceSupport? {
        let name = advertisement.name.uppercased()
        // iOS frequently hands us an advertisement without the service list, so the
        // name alone has to be enough here; the GATT tree is checked again right after
        // connecting (see `BluetoothScaleManager.didDiscoverServices`).
        let hasVendorService = advertisement.normalizedServiceUUIDs.contains { uuid in
            uuid == "FC50" || uuid.hasPrefix(AfuB1.vendorServicePrefix)
        }
        guard name.contains("AFU") || hasVendorService else { return nil }
        return ScaleDeviceSupport(
            driverID: id,
            displayName: displayName,
            capabilities: [.weight, .bodyComposition, .timeSync, .userSync, .liveWeight]
        )
    }
}
