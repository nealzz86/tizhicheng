import Foundation
import Observation
import OpenScaleCore

#if NO_HEALTHKIT
/// Build without HealthKit, for signing with a free Apple ID: personal teams cannot
/// provision the `com.apple.developer.healthkit` entitlement. Every call site keeps
/// working; nothing is written to the Health app.
@Observable
final class HealthKitService {
    static let shared = HealthKitService()

    private(set) var statusText = "此构建未包含 HealthKit"
    private(set) var lastError: String?

    var isAvailable: Bool { false }

    func requestAuthorization() async {
        statusText = "此构建未包含 HealthKit（用免费 Apple ID 签名时无法启用）"
    }

    func save(_ sample: MeasurementSample, heightCm: Double? = nil) async {}
}
#else
import HealthKit

/// Thin wrapper around HealthKit. Writing is best-effort: failures are surfaced in the UI,
/// never block saving a measurement locally.
@Observable
final class HealthKitService {
    static let shared = HealthKitService()

    private let store = HKHealthStore()

    private(set) var statusText = "未请求授权"
    private(set) var lastError: String?

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var writeTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = []
        let identifiers: [HKQuantityTypeIdentifier] = [
            .bodyMass, .bodyFatPercentage, .bodyMassIndex, .leanBodyMass, .height, .waistCircumference
        ]
        for identifier in identifiers {
            if let type = HKObjectType.quantityType(forIdentifier: identifier) {
                types.insert(type)
            }
        }
        return types
    }

    func requestAuthorization() async {
        guard isAvailable else {
            statusText = "此设备不支持 HealthKit"
            return
        }
        do {
            try await store.requestAuthorization(toShare: writeTypes, read: [])
            statusText = "已请求写入权限"
            lastError = nil
        } catch {
            statusText = "授权失败"
            lastError = error.localizedDescription
        }
    }

    func save(_ sample: MeasurementSample, heightCm: Double? = nil) async {
        guard isAvailable else { return }
        var objects: [HKObject] = []
        let date = sample.date

        if let weight = sample.weightKg {
            append(&objects, identifier: .bodyMass, unit: .gramUnit(with: .kilo), value: weight, date: date)
            let bmi = sample.bmi ?? heightCm.flatMap { Metrics.bmi(weightKg: weight, heightCm: $0) }
            if let bmi {
                append(&objects, identifier: .bodyMassIndex, unit: .count(), value: bmi, date: date)
            }
        }
        if let fat = sample.bodyFatPercent {
            append(&objects, identifier: .bodyFatPercentage, unit: .percent(), value: fat / 100, date: date)
        }
        let lean = sample.leanBodyMassKg ?? sample.weightKg.flatMap { weight in
            sample.bodyFatPercent.flatMap { Metrics.leanBodyMassKg(weightKg: weight, bodyFatPercent: $0) }
        }
        if let lean {
            append(&objects, identifier: .leanBodyMass, unit: .gramUnit(with: .kilo), value: lean, date: date)
        }
        if let waist = sample.waistCm {
            append(&objects, identifier: .waistCircumference, unit: .meterUnit(with: .centi), value: waist, date: date)
        }

        guard !objects.isEmpty else { return }
        do {
            try await store.save(objects)
            lastError = nil
        } catch {
            lastError = "写入 HealthKit 失败：\(error.localizedDescription)"
        }
    }

    private func append(
        _ objects: inout [HKObject],
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        value: Double,
        date: Date
    ) {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return }
        let quantity = HKQuantity(unit: unit, doubleValue: value)
        objects.append(HKQuantitySample(type: type, quantity: quantity, start: date, end: date))
    }
}
#endif
