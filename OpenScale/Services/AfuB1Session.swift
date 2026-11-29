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
        /// Shorter quiet window before asking for the record: once the weight is locked and
        /// the impedance is in, the scale has nothing left to stream.
        static let commitIdleDelay: TimeInterval = 1.2
        static let idlePoll: TimeInterval = 0.25
        static let commitTimeout: TimeInterval = 15
        /// Once the weigh is settled we ask the scale for the record. If it stays quiet this
        /// long, it is not going to send one — publish what we already measured instead of
        /// sitting on a 15 s timeout.
        static let recordGraceWithImpedance: TimeInterval = 2.5
        /// Without an impedance result there is no body composition to wait for, but give
        /// the electrodes a little longer before falling back to weight only.
        static let recordGraceWithoutImpedance: TimeInterval = 6.0
        static let freshRecordWindow: TimeInterval = 600
        static let freshWeightToleranceG = 1000
        /// Nothing this app measures weighs less than this. The scale keeps streaming
        /// after the user steps off (0.8 → 0.2 → 0.1 kg), and that leftover can sit
        /// still long enough to look "stable" — it once saved a 0.1 kg record.
        static let minimumPlausibleWeightG = 5000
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
    /// True once the scale has sent any decodable frame.
    private var afuAnswered = false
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
    /// When the record was asked for; the grace period counts from here, not from the last
    /// frame, or a scale that had already gone quiet would be given no time to answer.
    private var recordRequestedAt: Date?
    private var drainTimer: Timer?
    private var drainDeadline: Date?
    private var finished = false

    /// Stability watchdog: many firmwares never set the "locked" bit, so a weigh would
    /// otherwise never produce a final reading (and never get saved). The live stream also
    /// jitters by tens of grams, so stability is judged against a tolerance window rather
    /// than exact equality.
    private var stableTimer: Timer?
    private var keepAliveTimer: Timer?
    private var lastLiveWeightChangeAt = Date()
    private var stableReferenceG: Int?
    private var lastImpedanceOhm: Int?

    private enum Stability {
        /// How long the weight must stay within `toleranceG` to count as final.
        static let seconds: TimeInterval = 3.0
        /// Live readings wobble; anything inside this band counts as "not moving".
        static let toleranceG = 100
    }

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
        stableTimer?.invalidate()
        keepAliveTimer?.invalidate()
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
        startKeepAlive()
    }

    /// The scale stops streaming if nobody talks to it for a while, which is why a weigh
    /// minutes after connecting produced nothing. A periodic re-sync keeps the session
    /// warm so stepping on at any time starts a measurement.
    private func startKeepAlive() {
        keepAliveTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            guard let self, !self.finished, !self.weightIsFinal, !self.commitInProgress else { return }
            self.logLine("保持会话：重新同步")
            self.sendTimeSync()
            self.sendSyncRequestPair()
        }
        RunLoop.main.add(timer, forMode: .common)
        keepAliveTimer = timer
    }

    /// Re-sends the opening frames when the scale has stayed silent (it may have been
    /// asleep when the connection came up).
    func retryHandshake() {
        guard !finished, !afuAnswered else { return }
        logLine("重发握手（对时 + 同步请求 + 历史导出）")
        sendTimeSync()
        sendSyncRequestPair()
        sendHistoryDump()
        historyDumpRequested = true
    }

    func handle(_ data: Data) {
        guard !finished else { return }
        lastFrameAt = .now
        guard let frame = AfuB1.decode(data) else {
            logLine("忽略非 AFU 帧（\(data.count) 字节）")
            return
        }
        afuAnswered = true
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
                + "秤时间 \(Self.iso(record.timestampEpochSeconds))"
                + "（校准后 \(Self.iso(Int(calibratedDate(record.timestampEpochSeconds).timeIntervalSince1970)))）"
                + String(format: " %.3f kg", Double(record.weightGrams) / 1000)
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
            timestamp: calibratedDate(record.timestampEpochSeconds)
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
        // A new weigh starts from a standing start: a weight far below the last one means
        // the person stepped off and on again, so the old impedance no longer applies.
        if let previous = lastLiveWeightG, weight.weightGrams < previous - 5000 {
            lastImpedanceOhm = nil
            weightIsFinal = false
            stableReferenceG = nil
            weighStartedAt = .now
        }
        // The live stream jitters by tens of grams even when the person stands still, so
        // only a move outside the tolerance band restarts the stability clock.
        if let reference = stableReferenceG,
           abs(weight.weightGrams - reference) > Stability.toleranceG {
            stableReferenceG = weight.weightGrams
            lastLiveWeightChangeAt = .now
        } else if stableReferenceG == nil {
            stableReferenceG = weight.weightGrams
            lastLiveWeightChangeAt = .now
        }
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
            stableTimer?.invalidate()
            stableTimer = nil
            send(AfuB1.ack(replyWireType: AfuB1.wireLiveWeight))
            logLine("体重已锁定，ACK 0x51；等待离秤后拉取记录")
            startCommitFlow()
        } else if !weight.locked {
            startStabilityWatch()
        }
    }

    /// Firmwares that never set the locked bit still go quiet once the weight settles,
    /// so a weight that holds for a few seconds is taken as final.
    private func startStabilityWatch() {
        guard stableTimer == nil, !finished else { return }
        lastLiveWeightChangeAt = .now
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, !self.finished, !self.weightIsFinal else { return }
            guard let grams = self.lastLiveWeightG, grams > 0 else { return }
            guard Date().timeIntervalSince(self.lastLiveWeightChangeAt) >= Stability.seconds else { return }
            self.stableTimer?.invalidate()
            self.stableTimer = nil
            self.weightIsFinal = true
            self.send(AfuB1.ack(replyWireType: AfuB1.wireLiveWeight))
            self.logLine(String(format: "体重稳定在 %.3f kg（秤未报锁定，按稳定值收尾）", Double(grams) / 1000))
            self.publish(
                weightKg: Double(grams) / 1000,
                impedanceOhm: self.lastImpedanceOhm.map(Double.init),
                timestamp: nil
            )
            self.startCommitFlow()
        }
        RunLoop.main.add(timer, forMode: .common)
        stableTimer = timer
    }

    private func handleImpedanceResult(_ result: AfuB1.ImpedanceResult) {
        logLine("阻抗结果 adc=\(result.adcOhms) Ω（有效：\(result.valid)）")
        lastImpedanceOhm = result.adcOhms > 0 ? result.adcOhms : nil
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
            // Settled weight plus impedance means the measurement is over; a 2 s silence is
            // plenty. Before that, be more patient so a pause mid-weigh is not mistaken for
            // the end.
            let settled = weightIsFinal && lastImpedanceOhm != nil
            let idleFor = Date().timeIntervalSince(lastFrameAt)
            guard idleFor > (settled ? Constants.commitIdleDelay : Constants.idleDelay) else { return }
            commitPhase = .awaitingRecord
            commitInProgress = true
            recordRequestedAt = .now
            commitDeadline = Date().addingTimeInterval(Constants.commitTimeout)
            logLine("秤已空闲：重新同步并请求本次记录")
            sendTimeSync()
            sendSyncRequestPair()
            sendGetWeighAgain()

        case .awaitingRecord:
            // The scale either answers with the record or just goes quiet. Once it has been
            // silent for the grace period it is not going to answer, so publish what we
            // already have rather than waiting out the full timeout.
            let grace = lastImpedanceOhm != nil
                ? Constants.recordGraceWithImpedance
                : Constants.recordGraceWithoutImpedance
            let quiet = Date().timeIntervalSince(recordRequestedAt ?? lastFrameAt)
            let timedOut = commitDeadline.map { Date() >= $0 } ?? false
            if quiet >= grace || timedOut {
                stopCommitTimer()
                committedRecordSeen = true
                if let grams = lastLiveWeightG {
                    logLine(String(
                        format: "秤没有回记录（已等 %.1f 秒），改用稳定的实时体重",
                        quiet
                    ))
                    publish(
                        weightKg: Double(grams) / 1000,
                        impedanceOhm: lastImpedanceOhm.map(Double.init),
                        timestamp: nil
                    )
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
        stableTimer?.invalidate()
        stableTimer = nil
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        drainTimer?.invalidate()
        drainTimer = nil
        logLine("会话完成")
        onFinish()
    }

    private func stopCommitTimer() {
        commitTimer?.invalidate()
        commitTimer = nil
        recordRequestedAt = nil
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
        // Stepping off the scale leaves a few hundred grams of residual reading; that is
        // not a person, and letting it through stores a fake 0.1 kg weigh-in.
        guard Double(Int((weightKg * 1000).rounded())) >= Double(Constants.minimumPlausibleWeightG) else {
            logLine(String(format: "忽略 %.3f kg 的残留读数（低于 %.1f kg）", weightKg, Double(Constants.minimumPlausibleWeightG) / 1000))
            return
        }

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

    /// Scales report history timestamps in their own clock, which may be UTC or a local
    /// timezone and can drift. Rather than guessing the convention, keep the largest
    /// offset seen while draining history: the newest record was almost certainly taken
    /// moments ago, so its offset is the scale's clock error. Every record is then shifted
    /// by that same offset, which keeps a whole history dump consistent.
    private var clockOffset: TimeInterval?

    private func calibratedDate(_ epochSeconds: Int) -> Date {
        let raw = Date(timeIntervalSince1970: Double(epochSeconds))
        let millis = Double(epochSeconds) * 1000
        let lowerBound = 946_684_800_000.0 // 2000-01-01
        guard millis >= lowerBound else { return .now }

        // A record timestamped in the future means the scale's clock runs ahead; a record
        // older than a day cannot be this weigh. Both are clamped to "just now".
        let now = Date()
        let gap = now.timeIntervalSince(raw)
        if gap < 0 { return now }

        if clockOffset == nil || gap < (clockOffset ?? .infinity) {
            clockOffset = gap
            if abs(gap) > 60 {
                logLine(String(
                    format: "秤时钟比手机慢 %.0f 秒（%.1f 小时），已按此校准历史记录时间",
                    gap, gap / 3600
                ))
            }
        }
        let adjusted = raw.addingTimeInterval(clockOffset ?? 0)
        // Never let calibration push a record into the future.
        return min(adjusted, now)
    }

    private static func iso(_ epochSeconds: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: Double(epochSeconds)))
    }
}
