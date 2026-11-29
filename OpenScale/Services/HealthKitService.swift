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
    /// False when this build cannot talk to HealthKit at all.
    var isSupported: Bool { false }

    func requestAuthorization() async {}

    func refreshStatus() async {}

    func save(_ sample: MeasurementSample, heightCm: Double? = nil) async {}

    func saveHeight(_ heightCm: Double) async {}

    func openHealthSettings() {}
}
#else
import HealthKit
import UIKit

/// Thin wrapper around HealthKit. Writing is best-effort: failures are surfaced in the UI,
/// never block saving a measurement locally.
@Observable
final class HealthKitService {
    static let shared = HealthKitService()

    /// Where the user changes their answer after the system sheet has been shown once:
    /// iOS never shows the share sheet for the same types a second time.
    static let healthAppURL = URL(string: "x-apple-health://")!

    private let store = HKHealthStore()

    private(set) var statusText = "未请求授权"
    private(set) var lastError: String?

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    var isSupported: Bool { true }

    /// Every type this app can write. Keep this in sync with `save(_:heightCm:)`.
    private var writeTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = []
        let identifiers: [HKQuantityTypeIdentifier] = [
            .bodyMass,
            .bodyFatPercentage,
            .bodyMassIndex,
            .leanBodyMass,
            .height,
            .waistCircumference,
            .basalEnergyBurned
        ]
        for identifier in identifiers {
            if let type = HKObjectType.quantityType(forIdentifier: identifier) {
                types.insert(type)
            }
        }
        return types
    }

    /// True once every writable type has an answer from the user (allowed or denied).
    /// After that the system sheet will not appear again — changing the answer means
    /// going to the Health app.
    private var hasBeenAsked: Bool {
        get async {
            let status = try? await store.statusForAuthorizationRequest(toShare: writeTypes, read: [])
            return status == .unnecessary
        }
    }

    /// True when at least one type is explicitly denied, so writes will silently drop.
    private var hasDeniedType: Bool {
        writeTypes.contains { store.authorizationStatus(for: $0) == .sharingDenied }
    }

    func requestAuthorization() async {
        guard isAvailable else {
            statusText = "此设备不支持 HealthKit"
            return
        }
        if await hasBeenAsked {
            statusText = hasDeniedType ? "部分权限被拒绝" : "已授权"
            lastError = nil
            return
        }
        do {
            try await store.requestAuthorization(toShare: writeTypes, read: [])
            statusText = hasDeniedType ? "部分权限被拒绝" : "已授权"
            lastError = nil
        } catch {
            statusText = "授权失败"
            lastError = error.localizedDescription
        }
    }

    /// Reads the answer iOS already holds, without ever showing the sheet.
    func refreshStatus() async {
        guard isAvailable else {
            statusText = "此设备不支持 HealthKit"
            return
        }
        if await hasBeenAsked {
            statusText = hasDeniedType ? "部分权限被拒绝" : "已授权"
        } else {
            statusText = "未请求授权"
        }
    }

    /// Opens the Health app, where 个人头像 → 隐私与访问 → App → OpenScale holds the
    /// per-type switches. This is the only way to change an answer after the sheet.
    func openHealthSettings() {
        UIApplication.shared.open(Self.healthAppURL)
    }

    func save(_ sample: MeasurementSample, heightCm: Double? = nil) async {
        guard isAvailable else { return }
        var objects: [HKQuantitySample] = []
        let date = sample.date

        if let weight = sample.weightKg {
            append(&objects, identifier: .bodyMass, unit: .gramUnit(with: .kilo), value: weight, start: date)
            let bmi = sample.bmi ?? heightCm.flatMap { Metrics.bmi(weightKg: weight, heightCm: $0) }
            if let bmi {
                append(&objects, identifier: .bodyMassIndex, unit: .count(), value: bmi, start: date)
            }
        }
        if let fat = sample.bodyFatPercent {
            append(&objects, identifier: .bodyFatPercentage, unit: .percent(), value: fat / 100, start: date)
        }
        let lean = sample.leanBodyMassKg ?? sample.weightKg.flatMap { weight in
            sample.bodyFatPercent.flatMap { Metrics.leanBodyMassKg(weightKg: weight, bodyFatPercent: $0) }
        }
        if let lean {
            append(&objects, identifier: .leanBodyMass, unit: .gramUnit(with: .kilo), value: lean, start: date)
        }
        if let waist = sample.waistCm {
            append(&objects, identifier: .waistCircumference, unit: .meterUnit(with: .centi), value: waist, start: date)
        }
        if let bmr = sample.bmrKcal, bmr > 0 {
            // 基础代谢 is a daily rate, but HealthKit stores 基础能量消耗 as a cumulative
            // quantity — a value burned over an interval. A 24 h window ending at the
            // measurement is exactly one day's worth, which is what the number means.
            append(
                &objects,
                identifier: .basalEnergyBurned,
                unit: .kilocalorie(),
                value: bmr,
                start: date.addingTimeInterval(-24 * 3600),
                end: date
            )
        }

        guard !objects.isEmpty else { return }
        // One denied type makes a batched `save` fail for every object in it, so each
        // type is written on its own: a permission the user withheld costs only that
        // metric, never the whole weigh-in.
        var failures: [String] = []
        var wroteSomething = false
        for object in objects {
            do {
                try await store.save(object)
                wroteSomething = true
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if wroteSomething {
            lastError = failures.isEmpty ? nil : "部分数据没写进HealthKit：\(failures[0])"
        } else {
            lastError = "写入HealthKit失败：\(failures.first ?? "未知错误")"
        }
    }

    /// Writes the profile height. Called when the profile is saved, so HealthKit has the
    /// same height the app uses for BMI and body composition.
    func saveHeight(_ heightCm: Double) async {
        guard isAvailable, heightCm > 0,
              let type = HKObjectType.quantityType(forIdentifier: .height),
              store.authorizationStatus(for: type) == .sharingAuthorized,
              let object = sample(
                  identifier: .height,
                  unit: .meterUnit(with: .centi),
                  value: heightCm,
                  start: .now,
                  end: .now
              )
        else { return }
        do {
            try await store.save([object])
            lastError = nil
        } catch {
            lastError = "写入 HealthKit 失败：\(error.localizedDescription)"
        }
    }

    private func sample(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        value: Double,
        start: Date,
        end: Date
    ) -> HKQuantitySample? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        let quantity = HKQuantity(unit: unit, doubleValue: value)
        return HKQuantitySample(type: type, quantity: quantity, start: start, end: end)
    }

    private func append(
        _ objects: inout [HKQuantitySample],
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        value: Double,
        start: Date,
        end: Date? = nil
    ) {
        guard let object = sample(
            identifier: identifier,
            unit: unit,
            value: value,
            start: start,
            end: end ?? start
        ) else { return }
        objects.append(object)
    }
}
#endif
