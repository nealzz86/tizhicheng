import Foundation
import OpenScaleCore

/// User data the AFU scale needs for its body-composition report.
struct ScaleUserInfo {
    var ageYears: Int
    var isMale: Bool
    var heightCm: Double
    var goalWeightKg: Double?
}

/// Drives one AFU-BH-TZ-B1 weighing session over an established GATT connection.
///
/// Ported from the Android `AfuB1Handler`: handshake (time-sync + 2x sync-request),
/// history dump, live weighing, commit pull after the user steps off, then a
/// post-weigh drain before disconnecting. Timers run on the main run loop because
/// CoreBluetooth delivers its callbacks there.
final class AfuB1Session {
    struct User {
        var age: Int
        /// 1 = male, 0 = female (the scale's convention).
        var sex: Int
        var heightCm: Double
        var targetKg: Double
    }

    private enum Constants {
        static let idleDelay: TimeInterval = 2.0
        static let idlePoll: TimeInterval = 0.25
        static let commitTimeout: TimeInterval = 15
        static let freshRecordWindow: TimeInterval = 600
        static let freshWeightToleranceG = 1000
        static let scaleUserSlot = 1
    }

    private enum CommitPhase {
        case waitingForIdle
        case awaitingRecord
    }

    private let user: User
    private let send: (Data) -> Void
    private let onReading: (ScaleReading) -> Void
    private let onFinish: () -> Void
    private let logLine: (String) -> Void

    private var handshakeComplete = false
    private var liveWeighInProgress = false
    private var profileSent = false
    private var historyDumpRequested = false
    private var weightIsFinal = false
    private var commitInProgress = false
    private var committedRecordSeen = false
    private var lastLiveWeightG: Int?
    private var lastFrameAt = Date()
    private var weighStartedAt: Date?

    private var commitPhase: CommitPhase = .waitingForIdle
    private var commitTimer: Timer?
    private var commitDeadline: Date?
    private var drainTimer: Timer?
    private var drainDeadline: Date?
    private var finished = false

    init(
        user: User,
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
        commitTimer?.invalidate()
        drainTimer?.invalidate()
    }

    // MARK: - Session lifecycle

    func start() {
        lastFrameAt = .now
        let sexLabel = user.sex == 1 ? "男" : "女"
        logLine("开始会话（\(user.age) 岁 · \(sexLabel) · \(Int(user.heightCm)) cm · 目标 \(String(format: "%.1f", user.targetKg)) kg）")
        sendTimeSync()
        sendSyncRequestPair()
        handshakeComplete = true
        // Drain the stored history right away; if the scale ignores an early 0x8E,
        // the first incoming record triggers it again.
        sendHistoryDump()
        logLine("握手完成：时间同步 + 同步请求，已请求历史记录")
    }

    func handle(_ data: Data) {
        guard !finished else { return }
        lastFrameAt = .now
        guard let frame = AfuB1.decode(data) else {
            logLine("忽略非 AFU 帧（\(data.count) 字节）")
            return
        }

        switch frame {
        case .storedRecord(let record):
            handleStoredRecord(record)
        case .liveWeight(let weight):
            handleLiveWeight(weight)
        case .impedanceResult(let result):
            handleImpedanceResult(result)
        case .bodyCompositionChunk(let index, _):
            logLine("收到体成分分片 #\(index)（加密报告，已丢弃）")
            send(AfuB1.ack(replyWireType: AfuB1.cmdBodyCompositionChunk, correlationIndex: Int(index)))
        case .acknowledgement(let command, let operation):
            logLine(String(format: "秤 ACK cmd=0x%02X op=0x%02X", command, operation))
        case .control(let command):
            logLine(String(format: "控制帧 cmd=0x%02X", command))
        }
    }

    // MARK: - Incoming frames

    private func handleStoredRecord(_ record: AfuB1.StoredRecord) {
        logLine(
            "历史记录 seq=\(record.sequence) type=\(record.historyType) "
                + "\(Self.iso(record.timestampEpochSeconds)) "
                + String(format: "%.3f kg", Double(record.weightGrams) / 1000)
                + " 阻抗 \(record.resistanceOhms) Ω"
                + (record.locked ? " · FINAL" : "")
                + (record.hasElectrode ? " · E" : "")
        )
        send(AfuB1.ack(replyWireType: AfuB1.wireStoredRecord, correlationIndex: record.sequence))

        // Idle: the scale repeats one stored record until asked for a full dump.
        if !liveWeighInProgress && !historyDumpRequested {
            historyDumpRequested = true
            sendHistoryDump()
            logLine("空闲：已请求历史导出（0x8E）以读取全部记录")
        }

        publish(
            weightKg: Double(record.weightGrams) / 1000,
            impedanceOhm: record.resistanceOhms > 0 ? Double(record.resistanceOhms) : nil,
            timestamp: plausibleDate(record.timestampEpochSeconds)
        )

        if isFreshCommitted(record) && !committedRecordSeen {
            committedRecordSeen = true
            stopCommitTimer()
            logLine("收到本次称重记录，开始收尾并断开")
            startPostWeighDrain()
        } else {
            logLine("已读取一条历史记录")
        }
    }

    private func handleLiveWeight(_ weight: AfuB1.LiveWeight) {
        liveWeighInProgress = true
        if weighStartedAt == nil { weighStartedAt = .now }
        lastLiveWeightG = weight.weightGrams
        logLine(String(
            format: "实时体重 %.3f kg（模式 %d，%@）",
            Double(weight.weightGrams) / 1000,
            weight.mode,
            weight.locked ? "已稳定" : "称量中"
        ))

        if !profileSent && handshakeComplete {
            profileSent = true
            send(AfuB1.userProfile(
                variant: .initial,
                user: Constants.scaleUserSlot,
                age: user.age,
                sex: user.sex,
                targetKg: user.targetKg
            ))
            logLine("已发送用户资料（0x3F），开始体成分测量")
        }

        // Show the weight while the user is still standing on the scale.
        onReading(ScaleReading(
            weightKg: Double(weight.weightGrams) / 1000,
            timestamp: .now,
            userIndex: Constants.scaleUserSlot,
            isFinal: false
        ))

        if weight.locked && !weightIsFinal && handshakeComplete {
            weightIsFinal = true
            send(AfuB1.ack(replyWireType: AfuB1.wireLiveWeight))
            logLine("体重已锁定，ACK 0x51；等待离秤后拉取记录")
            startCommitFlow()
        }
    }

    private func handleImpedanceResult(_ result: AfuB1.ImpedanceResult) {
        logLine("阻抗结果 adc=\(result.adcOhms) Ω（有效：\(result.valid)）")
        send(AfuB1.ack(replyWireType: AfuB1.wireImpedanceResult))
        if handshakeComplete && commitInProgress && !committedRecordSeen {
            logLine("发送收尾资料（0x68）为下一次称重做准备")
            sendFinalize()
        }
    }

    // MARK: - Commit flow

    private func startCommitFlow() {
        guard commitTimer == nil, !finished else { return }
        commitPhase = .waitingForIdle
        let timer = Timer.scheduledTimer(withTimeInterval: Constants.idlePoll, repeats: true) { [weak self] _ in
            self?.commitTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        commitTimer = timer
    }

    private func commitTick() {
        guard !finished else {
            stopCommitTimer()
            return
        }
        if committedRecordSeen {
            stopCommitTimer()
            return
        }

        switch commitPhase {
        case .waitingForIdle:
            guard isIdle else { return }
            commitPhase = .awaitingRecord
            commitInProgress = true
            commitDeadline = Date().addingTimeInterval(Constants.commitTimeout)
            logLine("秤已空闲：重新同步并请求本次记录")
            sendTimeSync()
            sendSyncRequestPair()
            sendGetWeighAgain()

        case .awaitingRecord:
            if let deadline = commitDeadline, Date() >= deadline {
                stopCommitTimer()
                committedRecordSeen = true
                if let grams = lastLiveWeightG {
                    logLine("等待记录超时，改用稳定的实时体重")
                    publish(weightKg: Double(grams) / 1000, impedanceOhm: nil, timestamp: nil)
                }
                finish()
            }
        }
    }

    private func startPostWeighDrain() {
        stopCommitTimer()
        sendTimeSync()
        sendSyncRequestPair()
        sendHistoryDump()
        drainDeadline = Date().addingTimeInterval(Constants.commitTimeout)

        let timer = Timer.scheduledTimer(withTimeInterval: Constants.idlePoll, repeats: true) { [weak self] _ in
            guard let self, !self.finished else { return }
            if self.isIdle || Date() >= (self.drainDeadline ?? .distantPast) {
                self.finish()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        drainTimer = timer
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        stopCommitTimer()
        drainTimer?.invalidate()
        drainTimer = nil
        logLine("会话完成")
        onFinish()
    }

    private func stopCommitTimer() {
        commitTimer?.invalidate()
        commitTimer = nil
    }

    private var isIdle: Bool {
        Date().timeIntervalSince(lastFrameAt) > Constants.idleDelay
    }

    /// A stored record counts as this weigh only when it was recorded around now and
    /// matches the final live weight; everything else is older history.
    private func isFreshCommitted(_ record: AfuB1.StoredRecord) -> Bool {
        guard commitInProgress, let started = weighStartedAt else { return false }
        let nowSeconds = Date().timeIntervalSince1970
        let timestamp = Double(record.timestampEpochSeconds)
        if timestamp < started.timeIntervalSince1970 - 60 { return false }
        if abs(nowSeconds - timestamp) > Constants.freshRecordWindow { return false }
        guard let live = lastLiveWeightG else { return false }
        return abs(record.weightGrams - live) <= Constants.freshWeightToleranceG
    }

    // MARK: - Publishing

    private func publish(weightKg: Double, impedanceOhm: Double?, timestamp: Date?) {
        guard weightKg > 0 else { return }

        var reading = ScaleReading(
            weightKg: weightKg,
            impedanceOhm: impedanceOhm,
            timestamp: timestamp ?? .now,
            userIndex: Constants.scaleUserSlot,
            isFinal: true
        )

        if let impedance = impedanceOhm, impedance > 0, user.heightCm >= 90 {
            let bodyFat = AfuB1.bodyFatPercent(
                weightKg: weightKg,
                heightCm: user.heightCm,
                age: user.age,
                sex: user.sex,
                impedanceOhm: impedance
            )
            if let bodyFat,
               let composition = AfuB1.bodyComposition(
                   sex: user.sex,
                   age: user.age,
                   heightCm: user.heightCm,
                   weightKg: weightKg,
                   bodyFatPercent: bodyFat
               ) {
                reading.bodyFatPercent = bodyFat
                reading.bodyWaterPercent = composition.waterPercent
                // The scale reports skeletal muscle only; total muscle follows from
                // lean mass minus bone when the reading is turned into a sample.
                reading.skeletalMusclePercent = composition.skeletalMusclePercent
                reading.boneKg = composition.boneMassKg
                reading.proteinPercent = composition.proteinPercent
                reading.leanBodyMassKg = composition.fatFreeMassKg
                reading.visceralFat = Double(composition.visceralFatIndex)
            }
        }

        logLine(String(format: "发布测量 %.3f kg", weightKg) + (reading.bodyFatPercent.map { String(format: " · 体脂 %.1f%%", $0) } ?? ""))
        onReading(reading)
    }

    // MARK: - Outgoing frames

    private func sendTimeSync() {
        send(AfuB1.timeSync())
    }

    private func sendSyncRequestPair() {
        send(AfuB1.syncRequest(.first))
        send(AfuB1.syncRequest(.second))
    }

    private func sendHistoryDump() {
        send(AfuB1.historyDumpRequest(
            user: Constants.scaleUserSlot,
            age: user.age,
            sex: user.sex,
            targetKg: user.targetKg
        ))
    }

    private func sendGetWeighAgain() {
        send(AfuB1.userProfile(
            variant: .getWeighAgain1,
            user: Constants.scaleUserSlot,
            age: user.age,
            sex: user.sex,
            targetKg: user.targetKg
        ))
        send(AfuB1.userProfile(
            variant: .getWeighAgain2,
            user: Constants.scaleUserSlot,
            age: user.age,
            sex: user.sex,
            targetKg: user.targetKg
        ))
        send(AfuB1.chunkRequest())
    }

    private func sendFinalize() {
        send(AfuB1.userProfile(
            variant: .final,
            user: Constants.scaleUserSlot,
            age: user.age,
            sex: user.sex,
            targetKg: user.targetKg
        ))
        sendTimeSync()
        sendSyncRequestPair()
    }

    // MARK: - Helpers

    /// History timestamps are Unix seconds; guard against a wildly wrong scale clock.
    private func plausibleDate(_ epochSeconds: Int) -> Date {
        let millis = Double(epochSeconds) * 1000
        let lowerBound = 946_684_800_000.0 // 2000-01-01
        let upperBound = Date().timeIntervalSince1970 * 1000 + 86_400_000
        if millis >= lowerBound, millis <= upperBound {
            return Date(timeIntervalSince1970: Double(epochSeconds))
        }
        return .now
    }

    private static func iso(_ epochSeconds: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: Double(epochSeconds)))
    }
}
