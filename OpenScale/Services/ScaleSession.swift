import Foundation
import Observation
import SwiftData
import UIKit
import OpenScaleCore

/// One Bluetooth manager for the whole app, plus the "detect and pop up" flow.
///
/// The 薄荷 B1 only advertises while someone stands on it, so the app has to be
/// listening all the time — otherwise a weigh-in is simply missed. This keeps a single
/// `BluetoothScaleManager` alive at app level, listens while the app is in the
/// foreground, and raises `isPresented` as soon as a scale connects, so the weigh-in
/// popup appears without the user pressing anything.
@Observable
final class ScaleSession {
    static let shared = ScaleSession()

    let manager = BluetoothScaleManager()

    /// True while the weigh-in popup is on screen.
    var isPresented = false

    /// Set by screens that handle readings themselves (the 蓝牙秤 device list), so the
    /// popup does not jump in over them.
    var autoPopupSuppressed = false

    /// The user closed the popup by hand during this weigh; do not reopen it until a new
    /// weigh starts or the scale disconnects.
    var dismissedThisWeigh = false

    /// Result of the last auto-save, shown by the popup and the dashboard.
    var savedAt: Date?
    var savedWeightKg: Double?
    var saveNote = ""

    @ObservationIgnored private var listening = false
    @ObservationIgnored private var lastSavedSignature: String?
    /// When the last weigh finished, so a later notification can be told apart from a
    /// repeat of the same result.
    @ObservationIgnored private var weighEndedAt: Date?

    private init() {
        manager.autoReconnectEnabled = true
    }

    // MARK: - Profile

    func configure(user: UserProfile) {
        manager.userInfo = ScaleUserInfo(
            ageYears: user.ageYears,
            isMale: user.gender == .male,
            heightCm: user.heightCm,
            goalWeightKg: user.goalWeightKg
        )
    }

    // MARK: - Listening

    /// Starts listening. Safe to call repeatedly.
    func listen() {
        manager.autoReconnectEnabled = true
        manager.resumeScan()
        listening = true
    }

    /// Stops listening (the app is in the background, where iOS stops BLE scanning anyway).
    func pause() {
        manager.stopScan()
        listening = false
    }

    // MARK: - Readings

    /// Entry point for every notification: saves a finished weigh and raises the popup.
    func handle(_ reading: ScaleReading, user: UserProfile, context: ModelContext) {
        if startsNewWeigh(reading, user: user) {
            startNewWeigh()
        }
        if reading.isFinal {
            save(reading, user: user, context: context)
        }
        raisePopupIfNeeded()
    }

    /// True when this notification belongs to a weigh that began after the previous one
    /// finished — a live stream resuming, or a finished value we have not saved yet.
    private func startsNewWeigh(_ reading: ScaleReading, user: UserProfile) -> Bool {
        let quiet = weighEndedAt.map { Date().timeIntervalSince($0) > 1.5 } ?? false
        if reading.isFinal {
            return quiet
                && !isRepeatOfLastSave(reading)
                && signature(for: reading, user: user) != lastSavedSignature
        }
        // Ignore the zero readings a scale keeps sending after someone steps off.
        return quiet && (reading.weightKg ?? 0) > 1
    }

    /// The scale can send the same weigh twice — once as the live result, once as its stored
    /// record a few seconds later. The second copy must not reopen a popup the user closed.
    private func isRepeatOfLastSave(_ reading: ScaleReading) -> Bool {
        guard let savedAt, let saved = savedWeightKg, let weight = reading.weightKg else {
            return false
        }
        return Date().timeIntervalSince(savedAt) < 60 && abs(saved - weight) < 0.1
    }

    /// A fresh weigh: the popup may come back and the previous result banner goes away.
    private func startNewWeigh() {
        weighEndedAt = nil
        dismissedThisWeigh = false
        resetSaveState()
    }

    private func signature(for reading: ScaleReading, user: UserProfile) -> String {
        let date = reading.timestamp ?? .now
        let weight = reading.weightKg ?? 0
        return "\(user.id.uuidString)-\(Int(date.timeIntervalSince1970))-\(Int(weight * 100))"
    }

    func save(_ reading: ScaleReading, user: UserProfile, context: ModelContext) {
        guard let weight = reading.weightKg, weight > 0 else { return }
        weighEndedAt = .now
        let date = reading.timestamp ?? .now
        let signature = "\(user.id.uuidString)-\(Int(date.timeIntervalSince1970))-\(Int(weight * 100))"
        if signature == lastSavedSignature {
            return
        }
        if recordExists(weightKg: weight, date: date, user: user, context: context) {
            lastSavedSignature = signature
            savedAt = .now
            savedWeightKg = weight
            saveNote = "这条记录已经在列表里了"
            manager.note("自动保存：已有相同记录，跳过")
            return
        }

        let sample = reading.measurementSample(
            source: .bluetooth,
            heightCm: user.heightCm,
            ageYears: user.ageYears,
            gender: user.gender
        )
        context.insert(MeasurementRecord(sample: sample, userID: user.id))
        do {
            try context.save()
        } catch {
            saveNote = "保存失败：\(error.localizedDescription)"
            manager.note("⚠️ 自动保存失败：\(error.localizedDescription)")
            return
        }

        lastSavedSignature = signature
        savedAt = .now
        savedWeightKg = weight
        saveNote = "已保存 \(Fmt.weight(weight, unit: user.weightUnit))"
        manager.note("自动保存：\(Fmt.weight(weight, unit: user.weightUnit)) · \(Fmt.dateTime(date))")
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        if UserDefaults.standard.bool(forKey: "healthKitAutoSync") {
            Task { await HealthKitService.shared.save(sample, heightCm: user.heightCm) }
        }
    }

    private func recordExists(
        weightKg: Double,
        date: Date,
        user: UserProfile,
        context: ModelContext
    ) -> Bool {
        let userID = user.id
        let lower = date.addingTimeInterval(-120)
        let upper = date.addingTimeInterval(120)
        let descriptor = FetchDescriptor<MeasurementRecord>(
            predicate: #Predicate { record in
                record.userID == userID && record.date >= lower && record.date <= upper
            }
        )
        let existing = (try? context.fetch(descriptor)) ?? []
        return existing.contains { record in
            guard let other = record.weightKg else { return false }
            return abs(other - weightKg) < 0.1
        }
    }

    // MARK: - Popup

    /// Raises the popup when a scale connects or a reading arrives, unless the user has
    /// already closed it for this weigh.
    func raisePopupIfNeeded() {
        guard !isPresented, !autoPopupSuppressed, !dismissedThisWeigh else { return }
        guard manager.connectionState.isConnected || manager.latestReading != nil else { return }
        isPresented = true
    }

    /// The user tapped the scale icon: always open, and start listening if we are not.
    func presentManually() {
        dismissedThisWeigh = false
        resetSaveState()
        listen()
        isPresented = true
    }

    /// The scale disconnected: the next connection is a new weigh-in.
    func connectionEnded() {
        dismissedThisWeigh = false
        weighEndedAt = nil
    }

    /// The popup closed (by hand, or by itself after showing the result).
    func dismissPopup() {
        isPresented = false
        dismissedThisWeigh = true
    }

    /// Clears the saved-state banner before a fresh weigh.
    func resetSaveState() {
        savedAt = nil
        savedWeightKg = nil
        saveNote = ""
    }

    #if DEBUG
    /// Drives a whole weigh without a scale — `-fake-scale` in the simulator — so the
    /// auto popup → live weight → auto save → auto close path can be watched end to end.
    func runFakeWeigh(user: UserProfile, context: ModelContext) async {
        manager.connectionState = .connected("薄荷 B1（模拟）")
        raisePopupIfNeeded()
        for step in 1...6 {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            let live = ScaleReading(
                weightKg: 60 + Double(step) * 2,
                timestamp: .now,
                isFinal: false
            )
            manager.latestReading = live
            handle(live, user: user, context: context)
        }
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard !Task.isCancelled else { return }
        let finished = ScaleReading(
            weightKg: 72.4,
            bodyFatPercent: 21.6,
            bodyWaterPercent: 56.8,
            musclePercent: 41.2,
            boneKg: 2.9,
            proteinPercent: 16.4,
            leanBodyMassKg: 56.8,
            visceralFat: 7,
            bmrKcal: 1584,
            impedanceOhm: 512,
            timestamp: .now,
            isFinal: true
        )
        manager.latestReading = finished
        handle(finished, user: user, context: context)
    }
    #endif
}
