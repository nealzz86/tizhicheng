import SwiftUI
import SwiftData
import UIKit
import OpenScaleCore

struct BluetoothScanView: View {
    let user: UserProfile

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("developerMode") private var developerMode = false
    @AppStorage("healthKitAutoSync") private var autoSyncHealthKit = false

    @State private var session = ScaleSession.shared
    @State private var savedMessage = ""
    @State private var showSaved = false

    private var manager: BluetoothScaleManager { session.manager }

    private var sortedDevices: [DiscoveredScale] {
        manager.devices.sorted { lhs, rhs in
            if (lhs.support != nil) != (rhs.support != nil) {
                return lhs.support != nil
            }
            return lhs.rssi > rhs.rssi
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(manager.isPoweredOn ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(manager.stateDescription)
                            .font(.subheadline)
                        Spacer()
                        if manager.isScanning {
                            ProgressView()
                        }
                    }
                    Text(manager.connectionState.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    if sortedDevices.isEmpty {
                        Text(manager.isScanning ? "正在搜索附近的秤…踩一下秤唤醒它" : "点右上角「扫描」开始搜索")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(sortedDevices) { device in
                            deviceRow(device)
                        }
                    }
                } header: {
                    Text("附近的设备")
                } footer: {
                    Text("支持标准蓝牙体重秤（0x181D）、薄荷 B1 / AFU-BH-TZ-B1（0xFC50 私有协议）和香山 SENSSUN 体脂秤（SENSSUN FAT 连接式 / IF_B7 广播式，踩上秤就会自动读数）。如果你的秤显示「未识别」，点它一次，把下面的调试日志发给我，就可以为它写驱动。")
                }

                if manager.connectionState.isConnected, let reading = manager.latestReading, reading.hasValues {
                    Section("实时读数") {
                        readingRows(reading)
                        Button {
                            save(reading)
                        } label: {
                            Label("保存为记录", systemImage: "square.and.arrow.down")
                        }
                        .disabled(reading.weightKg == nil)
                    }
                }

                if manager.connectionState.isConnected {
                    Section {
                        Button(role: .destructive) {
                            manager.disconnect()
                        } label: {
                            Label("断开连接", systemImage: "xmark.circle")
                        }
                    }
                }

                Section {
                    DisclosureGroup("调试日志（\(manager.log.count) 行）") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(manager.log.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 10, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 220)

                        HStack {
                            Button("复制日志") {
                                UIPasteboard.general.string = manager.log.joined(separator: "\n")
                            }
                            Spacer()
                            Button("清空") { manager.resetLog() }
                        }
                        .font(.footnote)
                    }
                }
            }
            .navigationTitle("蓝牙秤")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if manager.isScanning {
                            manager.stopScan()
                        } else {
                            manager.startScan()
                        }
                    } label: {
                        Image(systemName: manager.isScanning ? "stop.circle" : "arrow.clockwise")
                    }
                }
            }
            .onAppear {
                manager.developerMode = developerMode
                // This screen shows devices and readings itself, so the weigh-in popup
                // stays out of the way while it is up.
                session.autoPopupSuppressed = true
                session.configure(user: user)
                manager.onReading = { reading in
                    autoImport(reading)
                }
                session.listen()
            }
            .onDisappear {
                // Hand readings back to the app-wide handler so the weigh-in popup and
                // auto-save keep working after leaving this screen.
                session.autoPopupSuppressed = false
                manager.onReading = { reading in
                    session.handle(reading, user: user, context: context)
                }
                // Connecting or tapping 停止 above stopped the scan; pick it back up so the
                // next step-on is noticed, and show the popup if a weigh is already live.
                session.listen()
                session.raisePopupIfNeeded()
            }
            .onChange(of: developerMode) { _, value in
                manager.developerMode = value
            }
            .alert("已保存", isPresented: $showSaved) {
                Button("好", role: .cancel) {}
            } message: {
                Text(savedMessage)
            }
        }
    }

    private func deviceRow(_ device: DiscoveredScale) -> some View {
        Button {
            manager.connect(device)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(device.displayName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(device.rssi) dBm")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    if let support = device.support {
                        Text(support.displayName)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.15), in: Capsule())
                            .foregroundStyle(.green)
                    } else {
                        Text("未识别")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                    if !device.serviceUUIDs.isEmpty {
                        Text(device.serviceUUIDs.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if developerMode, let manufacturer = device.manufacturerData {
                    Text("厂商数据 \(manufacturer.hexPreview)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func readingRows(_ reading: ScaleReading) -> some View {
        // Show every body-composition value the scale reported.
        let preview = reading.measurementSample(
            source: .bluetooth,
            heightCm: user.heightCm,
            ageYears: user.ageYears,
            gender: user.gender
        )
        ForEach(MeasurementType.allCases.filter { preview[$0] != nil }) { type in
            LabeledContent(type.displayName, value: Fmt.metric(preview[type], type: type, user: user))
        }
        if let impedance = reading.impedanceOhm {
            LabeledContent("阻抗", value: "\(Fmt.number(impedance, digits: 1)) Ω")
        }
        if let battery = manager.batteryLevel {
            LabeledContent("电量", value: "\(battery) %")
        }
        if let timestamp = reading.timestamp {
            LabeledContent("秤上时间", value: Fmt.dateTime(timestamp))
        }
    }

    private func save(_ reading: ScaleReading) {
        guard let weight = reading.weightKg else { return }
        let date = reading.timestamp ?? .now
        if recordExists(weightKg: weight, date: date) {
            savedMessage = "这条记录已经在列表里了"
            showSaved = true
            return
        }
        let sample = reading.measurementSample(
            source: .bluetooth,
            heightCm: user.heightCm,
            ageYears: user.ageYears,
            gender: user.gender
        )
        context.insert(MeasurementRecord(sample: sample, userID: user.id))
        try? context.save()
        if autoSyncHealthKit {
            Task { await HealthKitService.shared.save(sample, heightCm: user.heightCm) }
        }
        savedMessage = "已保存到「\(user.name)」：\(Fmt.weight(sample.weightKg, unit: user.weightUnit))"
        showSaved = true
    }

    /// Saves final readings (live weigh, committed record, drained history) unless an
    /// equivalent record already exists, so re-connecting does not duplicate history.
    private func autoImport(_ reading: ScaleReading) {
        guard reading.isFinal, let weight = reading.weightKg, weight > 0 else {
            manager.note("自动导入：读数不是最终值或无体重，跳过")
            return
        }
        let date = reading.timestamp ?? .now
        guard !recordExists(weightKg: weight, date: date) else {
            manager.note("自动导入：已有相同记录，跳过")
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
            manager.note("自动导入：\(Fmt.weight(weight, unit: user.weightUnit)) · \(Fmt.dateTime(date))")
        } catch {
            manager.note("⚠️ 保存失败：\(error.localizedDescription)")
            return
        }
        if autoSyncHealthKit {
            Task { await HealthKitService.shared.save(sample, heightCm: user.heightCm) }
        }
    }

    private func recordExists(weightKg: Double, date: Date) -> Bool {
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
}
