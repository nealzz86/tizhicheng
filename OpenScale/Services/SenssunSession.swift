import Foundation
import OpenScaleCore

/// Drives one 香山 (SENSSUN) weighing session over an established GATT connection.
///
/// The scale streams four independent groups (weight, fat/water, muscle/bone, kcal)
/// and the Android driver only publishes once all four have arrived. That is a poor
/// fit for a weigh-in that must not be lost when a firmware skips a group, so this
/// session follows the AFU one instead: it publishes the live weight, treats a stable
/// weight as the final value, and completes the reading with whatever composition
/// frames arrive, falling back after a grace period.
final class SenssunSession {
    private enum Constants {
        /// How long after the stable weight we wait for the composition frames.
        static let compositionGrace: TimeInterval = 3.0
        /// Extra wait when no composition frame has arrived at all.
        static let noCompositionGrace: TimeInterval = 6.0
        static let idleDelay: TimeInterval = 2.0
        static let idlePoll: TimeInterval = 0.25
        /// Same floor as the AFU session: stepping off leaves a few hundred grams of
        /// residual reading, and a still 0.1 kg once saved as a weigh-in.
        static let minimumPlausibleWeightKg: Double = 5.0
    }

    private let user: ScaleUserInfo
    private let send: (Data) -> Void
    private let onReading: (ScaleReading) -> Void
    private let onFinish: () -> Void
    private let logLine: (String) -> Void

    private var weightKg: Double?
    private var weightIsStable = false
    private var bodyFat: Double?
    private var bodyWater: Double?
    private var muscle: Double?
    private var bone: Double?
    private var kcal: Double?
    private var profileSent = false

    private var completionTimer: Timer?
    private var idleTimer: Timer?
    private var lastFrameAt = Date()
    private var finished = false

    init(
        user: ScaleUserInfo,
        send: @escaping (Data) -> Void,
        onReading: @escaping (ScaleReading) -> Void,
        onFinish: @escaping () -> Void,
        log: @escaping (String) -> Void
    ) {
        self.user = user
        self.send = send
        self.onReading = onReading
        self.onFinish = onFinish
        self.logLine = log
    }

    deinit {
        completionTimer?.invalidate()
        idleTimer?.invalidate()
    }

    // MARK: - Lifecycle

    func start() {
        logLine("开始会话（\(user.ageYears) 岁 · \(user.isMale ? "男" : "女") · \(Int(user.heightCm)) cm）")
        send(Senssun.dateCommand())
        send(Senssun.timeCommand())
        armIdleTimer()
    }

    func handle(_ data: Data) {
        guard let frame = Senssun.decode(data) else { return }
        lastFrameAt = Date()

        switch frame {
        case .measurement(let measurement):
            weightKg = measurement.weightKg
            if measurement.isStable, !weightIsStable {
                weightIsStable = true
                logLine("体重锁定 \(String(format: "%.1f", measurement.weightKg)) kg")
                sendUserProfileIfNeeded()
                armCompletionTimer()
            } else if !weightIsStable {
                publishLive(measurement.weightKg)
            }

        case .fatWater(let values):
            bodyFat = values.bodyFatPercent
            bodyWater = values.bodyWaterPercent

        case .muscleBone(let values):
            muscle = values.musclePercent
            bone = values.boneKg

        case .kcal(let values):
            kcal = values.kcal

        case .measurementFailed:
            logLine("秤报告阻抗测量失败，断开连接")
            finish()
        }
    }

    // MARK: - Publishing

    private func publishLive(_ weight: Double) {
        guard weight >= Constants.minimumPlausibleWeightKg else { return }
        onReading(ScaleReading(weightKg: weight, timestamp: .now, isFinal: false))
    }

    private func sendUserProfileIfNeeded() {
        guard !profileSent else { return }
        profileSent = true
        send(Senssun.userCommand(
            ageYears: user.ageYears,
            isMale: user.isMale,
            heightCm: user.heightCm
        ))
        logLine("已发送用户资料，等待体成分")
    }

    /// Waits for the composition frames after the weight locked, then publishes.
    private func armCompletionTimer() {
        completionTimer?.invalidate()
        let hasComposition = bodyFat != nil || muscle != nil
        let delay = hasComposition ? Constants.compositionGrace : Constants.noCompositionGrace
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.publishFinal()
        }
        RunLoop.main.add(timer, forMode: .common)
        completionTimer = timer
    }

    private func publishFinal() {
        guard !finished, let weight = weightKg, weight >= Constants.minimumPlausibleWeightKg else {
            if !finished, let weight = weightKg {
                logLine(String(format: "忽略 %.3f kg 的残留读数（低于 %.1f kg）", weight, Constants.minimumPlausibleWeightKg))
            }
            return
        }
        // 香山 reports total muscle as a percentage; the app's 骨骼肌率 is a separate
        // metric, so leave it for the derived-value pass.
        let reading = ScaleReading(
            weightKg: weight,
            bodyFatPercent: bodyFat,
            bodyWaterPercent: bodyWater,
            musclePercent: muscle,
            boneKg: bone,
            bmrKcal: kcal,
            timestamp: .now,
            isFinal: true
        )
        onReading(reading)
        logLine("已发布：\(String(format: "%.1f", weight)) kg"
            + (bodyFat.map { " · 体脂 \(String(format: "%.1f", $0))%" } ?? ""))
        finish()
    }

    /// Some firmwares stop sending after the weight without ever flagging it stable.
    /// Treat a quiet stream as the end of the weigh.
    private func armIdleTimer() {
        idleTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: Constants.idlePoll, repeats: true) { [weak self] _ in
            guard let self, !self.finished else { return }
            guard Date().timeIntervalSince(self.lastFrameAt) > Constants.idleDelay else { return }
            if self.weightKg != nil {
                self.logLine("秤安静了，用已收到的数据收尾")
                self.publishFinal()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        completionTimer?.invalidate()
        idleTimer?.invalidate()
        onFinish()
    }
}
