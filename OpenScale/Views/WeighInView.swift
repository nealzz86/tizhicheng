import SwiftUI
import SwiftData
import OpenScaleCore

/// The weigh-in card. It appears by itself the moment a scale connects, saves the result
/// by itself, and closes by itself — the user only watches.
struct WeighInView: View {
    let user: UserProfile
    var onClose: (() -> Void)? = nil

    @AppStorage("developerMode") private var developerMode = false

    @State private var session = ScaleSession.shared
    @State private var justFinished = false
    @State private var spinning = false
    @State private var autoCloseDeadline: Date?
    @State private var autoCloseTask: Task<Void, Never>?

    /// How long the finished result stays on screen before the popup closes itself.
    private static let autoCloseSeconds: Double = 3

    private var manager: BluetoothScaleManager { session.manager }

    private var reading: ScaleReading? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-weighin-final") {
            return Self.demoReading
        }
        #endif
        return manager.latestReading
    }

    #if DEBUG
    /// A finished sample used by the `-weighin-final` launch argument so the results
    /// layout can be checked in the simulator without a real scale.
    private static let demoReading = ScaleReading(
        weightKg: 72.4,
        bodyFatPercent: 21.6,
        subcutaneousFatPercent: 18.2,
        fatMassKg: 15.6,
        bodyWaterPercent: 56.8,
        waterMassKg: 41.1,
        musclePercent: 41.2,
        muscleMassKg: 29.8,
        skeletalMusclePercent: 38.4,
        skeletalMuscleMassKg: 27.8,
        boneKg: 2.9,
        proteinPercent: 16.4,
        proteinMassKg: 11.9,
        leanBodyMassKg: 56.8,
        visceralFat: 7,
        bmrKcal: 1584,
        impedanceOhm: 512,
        timestamp: .now,
        isFinal: true
    )
    #endif

    private var isWeighing: Bool {
        guard let reading else { return false }
        return !reading.isFinal
    }

    private var isFinished: Bool { reading?.isFinal == true }
    private var isConnected: Bool { manager.connectionState.isConnected }
    private var accent: Color { HealthTheme.color(for: .weight) }

    private var status: (title: String, detail: String, color: Color) {
        if let reading {
            if reading.isFinal {
                return ("测量完成", session.savedAt == nil ? "正在保存…" : "已自动保存", .green)
            }
            return ("正在称重", "请站稳，别晃动", accent)
        }
        if !manager.isPoweredOn {
            return ("蓝牙未开启", "请到系统设置里打开蓝牙", .orange)
        }
        if isConnected {
            return ("已连接", "踩上秤开始测量", .green)
        }
        if manager.isScanning {
            return ("等待上秤", "光脚踩一下秤，会自动连接", .secondary)
        }
        return ("未连接", "点下面重新搜索", .secondary)
    }

    private var displayWeight: String {
        guard let kg = reading?.weightKg else { return "—" }
        let shown = UnitConverter.displayWeight(kilograms: kg, unit: user.weightUnit)
        return String(format: "%.1f", shown)
    }

    var body: some View {
        VStack(spacing: 14) {
            statusPill

            ringHero

            Text(status.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: status.detail)

            if let impedance = reading?.impedanceOhm, impedance > 0 {
                Text(String(format: "阻抗 %.0f Ω", impedance))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .transition(.opacity)
            }

            if !session.saveNote.isEmpty {
                Text(session.saveNote)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isFinished ? .green : .secondary)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if needsRetryButton {
                retryButton
            }

            footer
        }
        .padding(.top, 28)
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: 380)
        .background(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(HealthTheme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [status.color.opacity(0.13), .clear],
                                center: .top, startRadius: 4, endRadius: 260
                            )
                        )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(.white.opacity(0.4), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.24), radius: 36, y: 16)
        .padding(.horizontal, 24)
        .animation(.easeInOut(duration: 0.4), value: status.title)
        .animation(.easeInOut(duration: 0.25), value: session.saveNote)
        .onAppear(perform: start)
        .onChange(of: session.savedAt) { _, savedAt in
            if savedAt != nil {
                scheduleAutoClose()
            } else {
                // A new weigh started (someone stepped back on): stop counting down.
                keepOpen()
            }
        }
        .onChange(of: reading?.isFinal) { _, isFinal in
            if isFinal == true {
                justFinished = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    justFinished = false
                }
            }
        }
    }

    // MARK: - Pieces

    private var statusPill: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(status.color)
                .frame(width: 7, height: 7)
                .scaleEffect(isWeighing ? 1.35 : 1)
                .animation(
                    isWeighing
                        ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true)
                        : .default,
                    value: isWeighing
                )

            Text(status.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(status.color)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 6)
        .background(status.color.opacity(0.12), in: Capsule())
        .animation(.easeInOut(duration: 0.3), value: status.title)
    }

    private var ringHero: some View {
        ZStack {
            Circle()
                .stroke(Color(.tertiarySystemFill), lineWidth: 7)
                .frame(width: 196, height: 196)

            // Indeterminate arc while the scale streams live weight.
            if isWeighing {
                Circle()
                    .trim(from: 0, to: 0.26)
                    .stroke(
                        AngularGradient(colors: [accent.opacity(0.1), accent], center: .center),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round)
                    )
                    .frame(width: 196, height: 196)
                    .rotationEffect(.degrees(spinning ? 360 : 0))
                    .onAppear {
                        spinning = false
                        withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                            spinning = true
                        }
                    }
                    .onDisappear { spinning = false }
                    .transition(.opacity)
            }

            // Solid ring once the weigh is final.
            if isFinished {
                Circle()
                    .trim(from: 0, to: 1)
                    .stroke(
                        LinearGradient(colors: [.green.opacity(0.65), .green], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round)
                    )
                    .frame(width: 196, height: 196)
                    .rotationEffect(.degrees(-90))
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
            }

            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(displayWeight)
                        .font(.system(size: 66, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .foregroundStyle(
                            reading == nil
                                ? AnyShapeStyle(Color.secondary)
                                : AnyShapeStyle(LinearGradient(
                                    colors: isFinished ? [.green, .green.opacity(0.75)] : [accent, accent.opacity(0.72)],
                                    startPoint: .top, endPoint: .bottom
                                ))
                        )
                    Text(user.weightUnit.symbol)
                        .font(.system(size: 18, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 26)
                .scaleEffect(justFinished ? 1.07 : 1)
                .animation(.spring(response: 0.42, dampingFraction: 0.5), value: justFinished)

                if isFinished {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.green)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.18), value: displayWeight)
        }
        .frame(height: 208)
        .shadow(color: (isFinished ? Color.green : accent).opacity(0.16), radius: 20)
    }

    /// Only offered when the scale never showed up — everything else is automatic.
    private var needsRetryButton: Bool {
        manager.isPoweredOn && !manager.isScanning && !isConnected && reading == nil
    }

    private var retryButton: some View {
        Button {
            session.listen()
        } label: {
            Label("重新搜索蓝牙秤", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
        .transition(.opacity)
    }

    // MARK: - Footer

    @ViewBuilder
    private var footer: some View {
        if let deadline = autoCloseDeadline {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let remaining = max(0, deadline.timeIntervalSince(timeline.date))
                VStack(spacing: 8) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(.tertiarySystemFill))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [.green.opacity(0.85), .green],
                                        startPoint: .leading, endPoint: .trailing
                                    )
                                )
                                .frame(width: proxy.size.width * CGFloat(remaining / Self.autoCloseSeconds))
                        }
                    }
                    .frame(height: 3)

                    Button {
                        keepOpen()
                    } label: {
                        Text("\(Int(ceil(remaining))) 秒后返回 · 点此停留")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        } else {
            Button {
                close()
            } label: {
                Text("点空白处或这里关闭")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
    }

    // MARK: - Lifecycle

    private func start() {
        manager.developerMode = developerMode
        session.configure(user: user)
        // Listening stays on app-wide so the scale is noticed the moment it wakes up.
        session.listen()
    }

    private func scheduleAutoClose() {
        #if DEBUG
        // Keep the results on screen for layout checks in the simulator.
        if ProcessInfo.processInfo.arguments.contains("-weighin-final") { return }
        #endif
        autoCloseDeadline = Date().addingTimeInterval(Self.autoCloseSeconds)
        autoCloseTask?.cancel()
        autoCloseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.autoCloseSeconds * 1_000_000_000))
            guard !Task.isCancelled, autoCloseDeadline != nil else { return }
            close()
        }
    }

    private func keepOpen() {
        autoCloseTask?.cancel()
        autoCloseTask = nil
        withAnimation(.easeInOut(duration: 0.25)) {
            autoCloseDeadline = nil
        }
    }

    private func close() {
        autoCloseTask?.cancel()
        autoCloseTask = nil
        session.dismissPopup()
        onClose?()
    }
}

// MARK: - Popup presentation

/// Dimmed backdrop plus the centred weigh-in card, animated in and out.
struct WeighInPopupHost: View {
    let user: UserProfile
    let session: ScaleSession

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .transition(.opacity)
                .onTapGesture { session.dismissPopup() }

            WeighInView(user: user) {
                session.dismissPopup()
            }
            .transition(.scale(scale: 0.9, anchor: .center).combined(with: .opacity))
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: session.isPresented)
    }
}
