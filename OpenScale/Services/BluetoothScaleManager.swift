import Foundation
import CoreBluetooth
import Observation
import OpenScaleCore

struct DiscoveredScale: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var serviceUUIDs: [String]
    var manufacturerData: Data?
    var support: ScaleDeviceSupport?
    var advertisement: ScaleAdvertisement

    var displayName: String {
        name.isEmpty ? "未命名设备" : name
    }
}

/// CoreBluetooth central that scans for scales, connects to the selected one and turns
/// notifications into `ScaleReading` values using the driver registry from OpenScaleCore.
@Observable
final class BluetoothScaleManager: NSObject {
    enum ConnectionState: Equatable {
        case idle
        case connecting(String)
        case connected(String)
        case failed(String)

        var isConnected: Bool {
            if case .connected = self { return true }
            return false
        }

        var label: String {
            switch self {
            case .idle: return "未连接"
            case .connecting(let name): return "正在连接 \(name)…"
            case .connected(let name): return "已连接 \(name)"
            case .failed(let reason): return "连接失败：\(reason)"
            }
        }
    }

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var knownPeripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private let registry = ScaleDriverRegistry.default
    @ObservationIgnored private var latestWeightKg: Double?
    @ObservationIgnored private var wantsScan = false
    @ObservationIgnored private var activeSupport: ScaleDeviceSupport?
    @ObservationIgnored private var afuSession: AfuB1Session?
    @ObservationIgnored private var afuWriteCharacteristic: CBCharacteristic?
    @ObservationIgnored private var afuPendingServiceCount = 0
    @ObservationIgnored private var afuFrameSeen = false
    @ObservationIgnored private var afuWatchdog: Timer?
    @ObservationIgnored private var senssunSession: SenssunSession?
    @ObservationIgnored private var senssunWriteCharacteristic: CBCharacteristic?
    @ObservationIgnored private var connectingID: UUID?
    @ObservationIgnored private var connectWatchdog: Timer?
    /// Passive (advertisement-only) weigh state — 香山 IF_B7 never connects.
    @ObservationIgnored private var broadcastDeviceID: UUID?
    @ObservationIgnored private var broadcastLastAt = Date.distantPast
    @ObservationIgnored private var broadcastFinished = false
    @ObservationIgnored private var broadcastIdleTimer: Timer?
    /// Blocks auto-reconnect for a while after a session-driven disconnect, so a scale
    /// that keeps advertising does not get reconnected in a loop.
    @ObservationIgnored private var autoReconnectSuppressedUntil: Date?

    /// UUID of the scale that connects automatically when it shows up. This is the
    /// "default device" the 设备管理 page sets; a manual connection only claims it when
    /// no default exists yet, so an explicit choice is never overwritten.
    private var autoReconnectID: UUID? {
        get { SavedDeviceStore.shared.defaultDeviceID }
        set { SavedDeviceStore.shared.setDefault(newValue) }
    }

    /// Profile used for the AFU body-composition session; set by the scan screen.
    var userInfo: ScaleUserInfo?

    var bluetoothState: CBManagerState = .unknown
    var devices: [DiscoveredScale] = []
    var isScanning = false
    var connectionState: ConnectionState = .idle
    var log: [String] = []
    var latestReading: ScaleReading?
    var batteryLevel: Int?
    var developerMode = false
    var onReading: ((ScaleReading) -> Void)?

    var isPoweredOn: Bool { bluetoothState == .poweredOn }

    var stateDescription: String {
        switch bluetoothState {
        case .poweredOn: return "蓝牙已开启"
        case .poweredOff: return "蓝牙已关闭"
        case .unauthorized: return "没有蓝牙权限"
        case .unsupported: return "此设备不支持蓝牙"
        case .resetting: return "蓝牙正在重置"
        case .unknown: return "正在检查蓝牙…"
        @unknown default: return "蓝牙状态未知"
        }
    }

    // MARK: - Public API

    func startScan() {
        ensureCentral()
        wantsScan = true
        guard bluetoothState == .poweredOn else {
            appendLog("等待蓝牙就绪后开始扫描（\(stateDescription)）")
            return
        }
        beginScan()
    }

    private func beginScan() {
        devices.removeAll()
        latestReading = nil
        latestWeightKg = nil
        isScanning = true
        // Duplicates are needed for auto-reconnect: the scale re-advertises after each
        // weigh, and without repeated callbacks we would never notice it come back.
        central?.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        appendLog("开始扫描附近的蓝牙设备…")
    }

    func stopScan() {
        wantsScan = false
        central?.stopScan()
        isScanning = false
        appendLog("停止扫描")
    }

    /// Starts (or keeps) scanning without clearing the current reading — used by the
    /// app-wide listener, which must not wipe the weigh-in it just detected.
    func resumeScan() {
        ensureCentral()
        wantsScan = true
        guard bluetoothState == .poweredOn else { return }
        guard !isScanning else { return }
        isScanning = true
        central?.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        appendLog("继续扫描附近的蓝牙秤…")
    }

    func connect(_ device: DiscoveredScale) {
        ensureCentral()

        // 香山 IF_B7 and its siblings are advertisement-only: a connect request is
        // simply ignored by the hardware, which is why it used to sit at "正在连接…".
        if device.support?.linkMode == .advertisement {
            appendLog("\(device.displayName) 只靠广播传数据，不用连接；踩上秤就会自动读数")
            SavedDeviceStore.shared.record(device)
            return
        }

        guard let peripheral = knownPeripherals[device.id] else {
            appendLog("找不到设备 \(device.displayName)，请重新扫描")
            return
        }
        // A double tap (or a tap racing auto-reconnect) used to stack two connect
        // requests, and CoreBluetooth never reports the second one.
        if connectingID == device.id || peripheral.state == .connecting || peripheral.state == .connected {
            appendLog("已经在连接 \(device.displayName)，忽略重复点击")
            return
        }

        // Keep the scan running: a second, advertisement-only scale (香山 IF_B7) still
        // has to be noticed while the GATT scale is connected.
        self.peripheral = peripheral
        peripheral.delegate = self
        activeSupport = device.support
        afuSession = nil
        afuWriteCharacteristic = nil
        afuPendingServiceCount = 0
        connectingID = device.id
        // A manual connection claims the automatic slot only when none is set; the
        // 设备管理 page is where the default is changed after that.
        if autoReconnectID == nil {
            autoReconnectID = device.id
        }
        SavedDeviceStore.shared.record(device)
        connectionState = .connecting(device.displayName)
        latestReading = nil
        latestWeightKg = nil
        appendLog("连接 \(device.displayName)…")
        central?.connect(peripheral)
        armConnectWatchdog(device)
    }

    func disconnect() {
        connectWatchdog?.invalidate()
        connectWatchdog = nil
        if let peripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        connectingID = nil
        teardownAFU()
        teardownSenssun()
        connectionState = .idle
        appendLog("已断开连接")
    }

    /// iOS keeps a connect request pending forever when the scale goes quiet mid-handshake,
    /// and reports neither success nor failure. Without this the app looked frozen.
    private func armConnectWatchdog(_ device: DiscoveredScale) {
        connectWatchdog?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            guard let self, self.connectingID == device.id else { return }
            self.appendLog("⚠️ 连接 \(device.displayName) 超时：秤没有响应，恢复扫描，稍后再试")
            if let peripheral = self.knownPeripherals[device.id] {
                self.central?.cancelPeripheralConnection(peripheral)
            }
            self.connectingID = nil
            self.connectionState = .failed("连接超时")
            self.teardownAFU()
            self.teardownSenssun()
            self.autoReconnectSuppressedUntil = Date().addingTimeInterval(10)
            self.resumeScanForAutoReconnect()
        }
        RunLoop.main.add(timer, forMode: .common)
        connectWatchdog = timer
    }

    func resetLog() {
        log.removeAll()
    }

    /// Appends a line to the debug log from the UI layer.
    func note(_ message: String) {
        appendLog(message)
    }

    // MARK: - Internals

    private func ensureCentral() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: .now))] \(message)"
        log.append(line)
        if log.count > 400 {
            log.removeFirst(log.count - 400)
        }
        // Mirror to a file inside the app container so the log can be pulled off the
        // phone without the user copying it by hand (see 安装到iPhone.md).
        appendToLogFile(line)
    }

    /// Appends one line to Documents/scale-log.txt, rotating it when it grows past ~1 MB.
    private func appendToLogFile(_ line: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let url = documents.appendingPathComponent("scale-log.txt")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            if (try? handle.seekToEnd()) != nil, (try? handle.write(contentsOf: data)) != nil {
                return
            }
        }
        try? data.write(to: url, options: .atomic)
    }

    private func advertisement(from data: [String: Any], name: String, rssi: Int) -> ScaleAdvertisement {
        let services = (data[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let manufacturer = data[CBAdvertisementDataManufacturerDataKey] as? Data
        // 香山 IF_B7 never accepts a connection; knowing this up front keeps us from
        // parking a connect request on it that iOS will never answer.
        let connectable = (data[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true
        return ScaleAdvertisement(
            name: name,
            serviceUUIDs: services,
            manufacturerData: manufacturer,
            rssi: rssi,
            isConnectable: connectable
        )
    }

    private func publish(_ reading: ScaleReading) {
        var merged = reading
        // Only fold in earlier fields when they belong to the same weigh: a live weight
        // continues into its final reading, but separate history records must not borrow
        // each other's body composition.
        if let previous = latestReading, reading.isFinal, isSameWeigh(previous, reading) {
            merged.weightKg = merged.weightKg ?? previous.weightKg
            merged.bodyFatPercent = merged.bodyFatPercent ?? previous.bodyFatPercent
            merged.subcutaneousFatPercent = merged.subcutaneousFatPercent ?? previous.subcutaneousFatPercent
            merged.fatMassKg = merged.fatMassKg ?? previous.fatMassKg
            merged.bodyWaterPercent = merged.bodyWaterPercent ?? previous.bodyWaterPercent
            merged.waterMassKg = merged.waterMassKg ?? previous.waterMassKg
            merged.musclePercent = merged.musclePercent ?? previous.musclePercent
            merged.muscleMassKg = merged.muscleMassKg ?? previous.muscleMassKg
            merged.skeletalMusclePercent = merged.skeletalMusclePercent ?? previous.skeletalMusclePercent
            merged.skeletalMuscleMassKg = merged.skeletalMuscleMassKg ?? previous.skeletalMuscleMassKg
            merged.boneKg = merged.boneKg ?? previous.boneKg
            merged.bonePercent = merged.bonePercent ?? previous.bonePercent
            merged.proteinPercent = merged.proteinPercent ?? previous.proteinPercent
            merged.proteinMassKg = merged.proteinMassKg ?? previous.proteinMassKg
            merged.leanBodyMassKg = merged.leanBodyMassKg ?? previous.leanBodyMassKg
            merged.visceralFat = merged.visceralFat ?? previous.visceralFat
            merged.bmrKcal = merged.bmrKcal ?? previous.bmrKcal
            merged.bodyAge = merged.bodyAge ?? previous.bodyAge
            merged.impedanceOhm = merged.impedanceOhm ?? previous.impedanceOhm
            merged.timestamp = merged.timestamp ?? previous.timestamp
        }
        latestReading = merged
        if let weight = merged.weightKg {
            latestWeightKg = weight
        }
        onReading?(merged)
    }

    /// True when both readings describe the same weigh: same scale timestamp, or a live
    /// reading that the final one replaced moments later.
    private func isSameWeigh(_ lhs: ScaleReading, _ rhs: ScaleReading) -> Bool {
        guard let left = lhs.timestamp, let right = rhs.timestamp else { return true }
        return abs(left.timeIntervalSince(right)) < 30
    }

    // MARK: - AFU-BH-TZ-B1 session

    private var isAFUDevice: Bool {
        activeSupport?.driverID == AfuB1Driver.identifier
    }

    private var isSenssunDevice: Bool {
        activeSupport?.driverID == SenssunDriver.identifier
    }

    /// The advertisement often arrives without the service list (and sometimes without a
    /// name), so the GATT tree is the authoritative signal. Promote the connection to the
    /// AFU driver as soon as the vendor service shows up.
    private func adoptAFUIfVendorServicePresent(_ services: [CBService]) {
        guard !isAFUDevice else { return }
        let hasVendor = services.contains { service in
            let uuid = service.uuid.uuidString.uppercased()
            return uuid == AfuB1.writeServiceUUID.uppercased() || uuid == "FC50"
        }
        guard hasVendor else { return }
        activeSupport = AfuB1Driver().support(
            for: ScaleAdvertisement(name: "AFU", serviceUUIDs: ["FC50"])
        )
        appendLog("按 GATT 服务识别为薄荷 B1 / AFU 私有协议")
    }

    /// Same idea for 香山: the advertised name may be missing, but the vendor service
    /// in the GATT tree is authoritative.
    private func adoptSenssunIfServicePresent(_ services: [CBService]) {
        guard !isSenssunDevice else { return }
        let hasVendor = services.contains { service in
            let uuid = service.uuid.uuidString.uppercased()
            return uuid == Senssun.serviceA || uuid == Senssun.serviceB
        }
        guard hasVendor else { return }
        activeSupport = SenssunDriver().support(
            for: ScaleAdvertisement(name: "SENSSUN FAT", serviceUUIDs: [Senssun.serviceA])
        )
        appendLog("按 GATT 服务识别为香山 SENSSUN 体脂秤")
    }

    private func startAFUSessionIfPossible() {
        guard afuSession == nil else { return }
        guard let characteristic = afuWriteCharacteristic else {
            appendLog("未找到 AFU 写入特征，无法启动会话")
            return
        }
        guard let info = userInfo else {
            appendLog("缺少用户资料，无法启动 AFU 体成分会话")
            return
        }
        if developerMode {
            appendLog("开发者模式：会话照常启动，同时记录全部原始字节")
        }

        let target = info.goalWeightKg.flatMap { $0 > 0 ? $0 : nil } ?? 60
        let session = AfuB1Session(
            user: AfuB1Session.User(
                age: info.ageYears,
                sex: info.isMale ? 1 : 0,
                heightCm: info.heightCm,
                targetKg: target
            ),
            send: { [weak self] data in self?.writeAFU(data) },
            onReading: { [weak self] reading in self?.publish(reading) },
            onFinish: { [weak self] in
                self?.sessionDidFinish()
            },
            log: { [weak self] message in self?.appendLog("AFU: \(message)") }
        )
        afuSession = session
        afuFrameSeen = false
        appendLog("已启动 AFU 会话（写入特征 \(characteristic.uuid.uuidString)）")
        session.start()
        armAFUWatchdog()
    }

    /// A completed weigh does not end the connection: the scale stays paired and a fresh
    /// session starts, so the next step-on is measured without a reconnect in between.
    private func sessionDidFinish() {
        afuSession = nil
        guard peripheral != nil, connectionState.isConnected else {
            appendLog("AFU 会话结束，断开连接")
            disconnect()
            return
        }
        appendLog("本次称重完成，保持连接；再踩一次秤即可测下一次")
        // Let the scale settle before the next handshake, so it is not talked over.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.connectionState.isConnected else { return }
            self.startAFUSessionIfPossible()
        }
    }

    /// If the scale never answers the handshake, retry once and then say so instead of
    /// sitting silent.
    private func armAFUWatchdog(attempt: Int = 1) {
        afuWatchdog?.invalidate()
        let delay: TimeInterval = attempt == 1 ? 6 : 12
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, let session = self.afuSession, !self.afuFrameSeen else { return }
            if attempt == 1 {
                self.appendLog("秤没有回包，重发一次握手")
                session.retryHandshake()
                self.armAFUWatchdog(attempt: 2)
            } else {
                self.appendLog("⚠️ 一直没收到秤的任何回包：确认踩上秤唤醒它；把这份日志发我就能定位")
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        afuWatchdog = timer
    }

    private func writeAFU(_ data: Data) {
        guard let peripheral, let characteristic = afuWriteCharacteristic else {
            appendLog("⚠️ 没有可写的 AFU 特征，丢弃一帧")
            return
        }
        // Acknowledged writes pace the handshake for us (four frames go out at once and
        // the scale's UART drops bursts), so prefer them when the characteristic allows.
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.write)
            ? .withResponse
            : .withoutResponse
        peripheral.writeValue(data, for: characteristic, type: type)
        appendLog("→ AFU \(data.hexPreview)")
    }

    /// Cuts one notification payload into 20-byte AFU frames, tolerating coalesced or
    /// padded packets.
    private static func afuFrames(in data: Data) -> [Data] {
        let bytes = [UInt8](data)
        guard bytes.count >= AfuB1.frameSize else { return [] }
        var frames: [Data] = []
        var index = 0
        while index + AfuB1.frameSize <= bytes.count {
            if bytes[index] == 0xAF, bytes[index + 1] == 0x45 {
                frames.append(Data(bytes[index..<(index + AfuB1.frameSize)]))
                index += AfuB1.frameSize
            } else {
                index += 1
            }
        }
        return frames
    }

    private func teardownAFU() {
        afuWatchdog?.invalidate()
        afuWatchdog = nil
        afuFrameSeen = false
        afuSession = nil
        afuWriteCharacteristic = nil
        afuPendingServiceCount = 0
        activeSupport = nil
    }

    private func teardownSenssun() {
        senssunSession = nil
        senssunWriteCharacteristic = nil
    }

    // MARK: - 香山 SENSSUN session

    /// Starts the 香山 session once both write and notify characteristics are known.
    private func startSenssunSessionIfPossible() {
        guard senssunSession == nil else { return }
        guard let characteristic = senssunWriteCharacteristic else {
            appendLog("未找到香山写入特征，无法启动会话")
            return
        }
        guard let info = userInfo else {
            appendLog("缺少用户资料，无法启动香山体成分会话")
            return
        }

        let session = SenssunSession(
            user: info,
            send: { [weak self] data in self?.writeSenssun(data) },
            onReading: { [weak self] reading in self?.publish(reading) },
            onFinish: { [weak self] in self?.senssunSessionDidFinish() },
            log: { [weak self] message in self?.appendLog("香山: \(message)") }
        )
        senssunSession = session
        appendLog("已启动香山会话（写入特征 \(characteristic.uuid.uuidString)）")
        session.start()
    }

    private func senssunSessionDidFinish() {
        senssunSession = nil
        guard peripheral != nil, connectionState.isConnected else {
            appendLog("香山会话结束，断开连接")
            disconnect()
            return
        }
        appendLog("本次称重完成，保持连接；再踩一次秤即可测下一次")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.connectionState.isConnected else { return }
            self.startSenssunSessionIfPossible()
        }
    }

    private func writeSenssun(_ data: Data) {
        guard let peripheral, let characteristic = senssunWriteCharacteristic else {
            appendLog("⚠️ 没有可写的香山特征，丢弃一帧")
            return
        }
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.write)
            ? .withResponse
            : .withoutResponse
        peripheral.writeValue(data, for: characteristic, type: type)
        appendLog("→ 香山 \(data.hexPreview)")
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothScaleManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothState = central.state
        appendLog(stateDescription)
        if central.state == .poweredOn {
            if wantsScan, !isScanning {
                beginScan()
            }
        } else {
            isScanning = false
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? peripheral.name
            ?? ""
        let advertisement = advertisement(from: advertisementData, name: name, rssi: RSSI.intValue)
        let match = registry.match(advertisement)
        knownPeripherals[peripheral.identifier] = peripheral

        let entry = DiscoveredScale(
            id: peripheral.identifier,
            name: name,
            rssi: RSSI.intValue,
            serviceUUIDs: advertisement.serviceUUIDs,
            manufacturerData: advertisement.manufacturerData,
            support: match?.support,
            advertisement: advertisement
        )

        if let index = devices.firstIndex(where: { $0.id == entry.id }) {
            // Keep a driver match if a later advertisement lacks the service list.
            devices[index].rssi = entry.rssi
            devices[index].name = entry.name.isEmpty ? devices[index].name : entry.name
            devices[index].manufacturerData = entry.manufacturerData ?? devices[index].manufacturerData
            if entry.support != nil {
                devices[index].support = entry.support
            }
        } else if developerMode || match != nil || !name.isEmpty {
            devices.append(entry)
            if match != nil {
                appendLog("发现 \(entry.displayName)"
                    + (entry.serviceUUIDs.isEmpty ? "" : " · \(entry.serviceUUIDs.joined(separator: ","))")
                    + (entry.manufacturerData.map { " · 厂商数据 \($0.hexPreview)" } ?? ""))
            }
        }

        // Advertisement-only scales (香山 IF_B7) carry the whole reading in the
        // advertisement and must never be connected to. Handle them and stop here.
        if let support = entry.support, support.linkMode == .advertisement,
           let reading = SenssunBroadcast.decode(manufacturerData: entry.manufacturerData) {
            handleBroadcastReading(reading, device: entry)
            return
        }

        maybeAutoReconnect(peripheral: peripheral, entry: entry)
    }

    // MARK: - Advertisement-only scales (香山 IF_B7)

    /// One advertisement is one data point: `0x01` while the weight is still settling,
    /// anything else once it has settled. A settled frame ends the weigh, so a weigh is
    /// published exactly once even though the scale keeps repeating the advertisement.
    private func handleBroadcastReading(_ reading: SenssunBroadcast.Reading, device: DiscoveredScale) {
        let gap = Date().timeIntervalSince(broadcastLastAt)
        // A new live frame, a long silence, or a different scale all mean a new weigh.
        if broadcastDeviceID != device.id || gap > 5 || (!reading.isStable && broadcastFinished) {
            beginBroadcastWeigh(device)
        }
        broadcastLastAt = .now
        broadcastDeviceID = device.id
        armBroadcastIdleTimer()
        guard !broadcastFinished else { return }

        if reading.isStable {
            broadcastFinished = true
            var final = ScaleReading(weightKg: reading.weightKg, timestamp: .now, isFinal: true)
            // The advert only carries weight; fill the rest from the profile so the
            // record is not a bare number. `BluetoothScanView` says these are estimates.
            if let info = userInfo,
               let composition = SenssunBroadcast.estimateComposition(
                   weightKg: reading.weightKg,
                   heightCm: info.heightCm,
                   ageYears: info.ageYears,
                   isMale: info.isMale
               ) {
                final.bodyFatPercent = composition.bodyFatPercent
                final.bodyWaterPercent = composition.bodyWaterPercent
                final.boneKg = composition.boneKg
                final.musclePercent = composition.musclePercent
                final.visceralFat = composition.visceralFat
                appendLog("香山广播：体重稳定 \(String(format: "%.2f", reading.weightKg)) kg"
                    + "，体脂估算 \(String(format: "%.1f", composition.bodyFatPercent))%")
            } else {
                appendLog("香山广播：体重稳定 \(String(format: "%.2f", reading.weightKg)) kg")
            }
            publish(final)
        } else if reading.weightKg > 1 {
            publish(ScaleReading(weightKg: reading.weightKg, timestamp: .now, isFinal: false))
        }
    }

    private func beginBroadcastWeigh(_ device: DiscoveredScale) {
        broadcastFinished = false
        // Drop whatever the previous scale left behind, so its body composition is
        // never folded into this weigh.
        latestReading = nil
        latestWeightKg = nil
        // A real GATT session (or a connection in flight) owns the state; do not relabel it.
        switch connectionState {
        case .idle, .failed:
            connectionState = .connected("\(device.displayName)（广播）")
        default:
            break
        }
        SavedDeviceStore.shared.record(device)
        if autoReconnectID == nil {
            autoReconnectID = device.id
        }
        appendLog("检测到 \(device.displayName) 的广播，开始读数（这类秤不需要连接）")
    }

    /// Ends the "connected" state once the scale stops advertising for a few seconds.
    private func armBroadcastIdleTimer() {
        guard broadcastIdleTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard Date().timeIntervalSince(self.broadcastLastAt) > 6 else { return }
            self.broadcastIdleTimer?.invalidate()
            self.broadcastIdleTimer = nil
            self.broadcastDeviceID = nil
            self.broadcastFinished = false
            if case .connected(let name) = self.connectionState, name.hasSuffix("（广播）") {
                self.connectionState = .idle
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        broadcastIdleTimer = timer
    }

    /// Reconnects to the remembered scale as soon as it shows up again.
    private func maybeAutoReconnect(peripheral: CBPeripheral, entry: DiscoveredScale) {
        guard peripheral.state == .disconnected,
              connectingID == nil,
              connectionState.isConnected == false,
              Date() >= (autoReconnectSuppressedUntil ?? .distantPast),
              let target = autoReconnectID,
              target == entry.id
        else { return }
        // Advertisement-only scales are handled by `handleBroadcastReading`, never here.
        guard entry.support?.linkMode != .advertisement else { return }
        // The UUID is the scale the user explicitly chose, so it is enough on its own.
        // Requiring a driver match here is what kept a name-only 香山 scale from ever
        // reconnecting; the GATT tree still decides the driver after connecting.
        appendLog("检测到上次连接的秤，自动连接…")
        connect(entry)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectWatchdog?.invalidate()
        connectWatchdog = nil
        connectingID = nil
        connectionState = .connected(peripheral.name ?? "设备")
        appendLog("已连接 \(peripheral.name ?? peripheral.identifier.uuidString)，正在发现服务…")
        peripheral.discoverServices(nil)
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        connectWatchdog?.invalidate()
        connectWatchdog = nil
        connectingID = nil
        // Back off so a device that keeps failing is not retried on every advertisement.
        autoReconnectSuppressedUntil = Date().addingTimeInterval(30)
        connectionState = .failed(error?.localizedDescription ?? "未知错误")
        appendLog("连接失败：\(error?.localizedDescription ?? "未知错误")")
        teardownAFU()
        teardownSenssun()
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        connectWatchdog?.invalidate()
        connectWatchdog = nil
        connectingID = nil
        // A session ends by disconnecting on purpose; keep the scale from being grabbed
        // again immediately, but allow the next weigh to reconnect.
        autoReconnectSuppressedUntil = Date().addingTimeInterval(20)
        connectionState = .idle
        appendLog("设备已断开" + (error.map { "：\($0.localizedDescription)" } ?? ""))
        teardownAFU()
        teardownSenssun()
        resumeScanForAutoReconnect()
    }

    /// Connecting stops the scan, so without this the scale could never be spotted again
    /// after the first weigh — that is exactly why it looked like it "never auto-connects".
    private func resumeScanForAutoReconnect() {
        guard autoReconnectID != nil else { return }
        beginScan()
        appendLog("继续扫描，踩一下秤就会自动重连")
    }
}

// MARK: - CBPeripheralDelegate

extension BluetoothScaleManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            appendLog("发现服务失败：\(error.localizedDescription)")
            return
        }
        let services = peripheral.services ?? []
        appendLog("发现 \(services.count) 个服务：")
        for service in services {
            appendLog("  • \(service.uuid.uuidString) \(Self.serviceName(service.uuid))")
        }

        adoptAFUIfVendorServicePresent(services)
        adoptSenssunIfServicePresent(services)

        // The AFU scale hides its write characteristic in a vendor service, so walk
        // every service it exposes; otherwise only the standard scale services matter.
        let afu = isAFUDevice
        if afu {
            afuPendingServiceCount = services.count
            appendLog("AFU 设备：发现 \(services.count) 个服务，开始枚举特征")
        }
        let senssun = isSenssunDevice
        if senssun {
            let hasVendor = services.contains { service in
                let uuid = service.uuid.uuidString.uppercased()
                return uuid == Senssun.serviceA || uuid == Senssun.serviceB
            }
            if hasVendor {
                appendLog("香山设备：发现 \(services.count) 个服务，开始枚举特征")
            } else {
                appendLog("⚠️ 名字像香山，但 GATT 里没有 FFF0/FFB0；这台秤可能只靠广播传数据")
            }
        }
        // An unrecognised device the user tapped: walk everything once so its GATT tree
        // lands in the log — that is all we need to write a driver for it.
        let unknown = activeSupport == nil
        if unknown {
            appendLog("未识别的设备，枚举全部服务与特征以便定位")
        }
        for service in services {
            if afu || senssun || unknown || developerMode || Self.isScaleService(service.uuid) {
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
        if afu, services.isEmpty {
            afuPendingServiceCount = 0
            startAFUSessionIfPossible()
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        if let error {
            appendLog("发现特征失败：\(error.localizedDescription)")
        }
        for characteristic in service.characteristics ?? [] {
            appendLog("  ◦ \(characteristic.uuid.uuidString) \(Self.characteristicName(characteristic.uuid)) \(Self.properties(characteristic.properties))")

            switch characteristic.uuid {
            case CBUUID(string: StandardWeightScaleParser.weightMeasurement):
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                    appendLog("已订阅体重数据 \(characteristic.uuid.uuidString)")
                }
            case CBUUID(string: StandardWeightScaleParser.bodyCompositionMeasurement):
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                    appendLog("已订阅体成分数据 \(characteristic.uuid.uuidString)")
                }
            case CBUUID(string: StandardWeightScaleParser.currentTime):
                let payload = StandardWeightScaleParser.currentTimePayload()
                peripheral.writeValue(payload, for: characteristic, type: .withResponse)
                appendLog("已写入当前时间")
            case CBUUID(string: StandardWeightScaleParser.batteryLevel):
                if characteristic.properties.contains(.read) {
                    peripheral.readValue(for: characteristic)
                }
            default:
                if developerMode, characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                    appendLog("调试模式：订阅 \(characteristic.uuid.uuidString)")
                }
            }
        }

        if isAFUDevice {
            collectAFUCharacteristics(service, peripheral: peripheral)
        }
        if isSenssunDevice {
            collectSenssunCharacteristics(service, peripheral: peripheral)
        }
    }

    /// 香山: subscribe to the notifying characteristic and remember the write one.
    ///
    /// Model A (`0xFFF0` / notify `0xFFF1` / write `0xFFF2`) and model B
    /// (`0xFFB0` / notify+write `0xFFB2`) are both handled; whichever service the
    /// device actually exposes decides where commands go.
    private func collectSenssunCharacteristics(_ service: CBService, peripheral: CBPeripheral) {
        let serviceID = service.uuid.uuidString.uppercased()
        let isModelA = serviceID == Senssun.serviceA
        let isModelB = serviceID == Senssun.serviceB
        guard isModelA || isModelB else { return }

        let notifyID = isModelA ? Senssun.notifyA : Senssun.notifyB
        let writeID = isModelA ? Senssun.writeA : Senssun.writeB
        let characteristics = service.characteristics ?? []
        let canNotify = { (characteristic: CBCharacteristic) in
            characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate)
        }
        let canWrite = { (characteristic: CBCharacteristic) in
            characteristic.properties.contains(.write) || characteristic.properties.contains(.writeWithoutResponse)
        }

        // Firmware revisions shuffle the characteristic IDs inside the vendor service,
        // so prefer the documented ones and fall back to the first useful characteristic.
        let notify = characteristics.first {
            $0.uuid.uuidString.uppercased() == notifyID && canNotify($0)
        } ?? characteristics.first(where: canNotify)
        let write = characteristics.first {
            $0.uuid.uuidString.uppercased() == writeID && canWrite($0)
        } ?? characteristics.first(where: canWrite)

        if let notify {
            peripheral.setNotifyValue(true, for: notify)
            appendLog("已订阅香山数据 \(notify.uuid.uuidString)")
        }
        if let write {
            senssunWriteCharacteristic = write
            appendLog("找到香山写入特征 \(write.uuid.uuidString)")
        }
        if senssunWriteCharacteristic != nil {
            startSenssunSessionIfPossible()
        }
    }

    /// AFU: remember the vendor write characteristic and subscribe to every stream.
    private func collectAFUCharacteristics(_ service: CBService, peripheral: CBPeripheral) {
        let isVendorWriteService = service.uuid.uuidString.uppercased()
            == AfuB1.writeServiceUUID.uppercased()

        for characteristic in service.characteristics ?? [] {
            let canWrite = characteristic.properties.contains(.write)
                || characteristic.properties.contains(.writeWithoutResponse)
            if canWrite, isVendorWriteService,
               characteristic.uuid.uuidString.uppercased() == AfuB1.writeCharacteristicUUID.uppercased() {
                afuWriteCharacteristic = characteristic
                appendLog("找到 AFU 写入特征 \(characteristic.uuid.uuidString)")
            }

            let canNotify = characteristic.properties.contains(.notify)
                || characteristic.properties.contains(.indicate)
            // Standard scale services already subscribed above; everything else on an
            // AFU device is a candidate data stream.
            if canNotify, !Self.isScaleService(service.uuid) {
                peripheral.setNotifyValue(true, for: characteristic)
                appendLog("已订阅 AFU 数据 \(characteristic.uuid.uuidString)")
            }
        }

        if afuWriteCharacteristic == nil, isVendorWriteService {
            afuWriteCharacteristic = (service.characteristics ?? []).first {
                $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)
            }
            if let characteristic = afuWriteCharacteristic {
                appendLog("使用厂商服务内的写入特征 \(characteristic.uuid.uuidString)")
            }
        }

        afuPendingServiceCount = max(0, afuPendingServiceCount - 1)
        if afuPendingServiceCount == 0 {
            resolveAFUWriteCharacteristic(peripheral)
            startAFUSessionIfPossible()
        }
    }

    /// Picks the characteristic the scale listens on. The vendor UUID is preferred; if the
    /// device exposes a different vendor layout, fall back to any writable characteristic
    /// outside the standard scale services, then to anything writable at all.
    private func resolveAFUWriteCharacteristic(_ peripheral: CBPeripheral) {
        guard afuWriteCharacteristic == nil else { return }
        let all = (peripheral.services ?? []).flatMap { $0.characteristics ?? [] }
        let writable = all.filter {
            $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)
        }
        let nonStandard = writable.first {
            !Self.isScaleService($0.service?.uuid ?? CBUUID())
        }
        if let characteristic = nonStandard ?? writable.first {
            afuWriteCharacteristic = characteristic
            appendLog("回退到写入特征 \(characteristic.uuid.uuidString)")
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            appendLog("读取数据失败：\(error.localizedDescription)")
            return
        }
        guard let data = characteristic.value else { return }
        appendLog("← \(characteristic.uuid.uuidString) \(data.hexPreview)")

        if let session = afuSession {
            // Frames are 20 bytes, but iOS may coalesce or split notifications, so look
            // for the 0xAF 0x45 header anywhere in the payload instead of demanding an
            // exact-length packet.
            var handled = false
            for frame in Self.afuFrames(in: data) {
                afuFrameSeen = true
                handled = true
                session.handle(frame)
            }
            if handled { return }
        }

        // Safety net: the scale is talking but no session is running (a previous one just
        // ended, or startup raced the connection). Start one so this weigh is not lost.
        if afuSession == nil, isAFUDevice,
           data.first == 0xAF, data.dropFirst().first == 0x45 {
            appendLog("收到秤的数据但没有进行中的会话，重新启动会话")
            startAFUSessionIfPossible()
        }

        if let session = senssunSession {
            session.handle(data)
            return
        }
        if senssunSession == nil, isSenssunDevice, data.first == Senssun.paddingByte {
            appendLog("收到香山的数据但没有进行中的会话，重新启动会话")
            startSenssunSessionIfPossible()
        }

        switch characteristic.uuid {
        case CBUUID(string: StandardWeightScaleParser.weightMeasurement):
            if let reading = StandardWeightScaleParser.parseWeightMeasurement(data) {
                publish(reading)
            }
        case CBUUID(string: StandardWeightScaleParser.bodyCompositionMeasurement):
            if let reading = StandardWeightScaleParser.parseBodyComposition(data) {
                publish(reading)
            }
        case CBUUID(string: StandardWeightScaleParser.batteryLevel):
            if let byte = data.first {
                batteryLevel = Int(byte)
                appendLog("电量 \(byte)%")
            }
        default:
            break
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            appendLog("⚠️ 订阅 \(characteristic.uuid.uuidString) 失败：\(error.localizedDescription)")
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            appendLog("⚠️ 写入 \(characteristic.uuid.uuidString) 失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Naming helpers

    private static func isScaleService(_ uuid: CBUUID) -> Bool {
        [
            StandardWeightScaleParser.weightService,
            StandardWeightScaleParser.bodyCompositionService,
            StandardWeightScaleParser.currentTimeService,
            StandardWeightScaleParser.batteryService
        ].contains(uuid.uuidString.uppercased())
    }

    private static func serviceName(_ uuid: CBUUID) -> String {
        switch uuid.uuidString.uppercased() {
        case "180F": return "(电池)"
        case "180A": return "(设备信息)"
        case "1805": return "(当前时间)"
        case "181D": return "(标准体重秤)"
        case "181B": return "(身体成分)"
        case "181C": return "(用户数据)"
        case "FC50": return "(AFU 私有服务)"
        case "AF000000-9F2D-4C8A-8D6F-6A7B45F90000": return "(AFU 写入服务)"
        case "FFF0": return "(香山服务 A)"
        case "FFB0": return "(香山服务 B)"
        default: return ""
        }
    }

    private static func characteristicName(_ uuid: CBUUID) -> String {
        switch uuid.uuidString.uppercased() {
        case "2A9D": return "(体重测量)"
        case "2A9C": return "(身体成分测量)"
        case "2A2B": return "(当前时间)"
        case "2A19": return "(电量)"
        case "FFF1": return "(香山数据)"
        case "FFF2": return "(香山写入)"
        case "FFB2": return "(香山数据/写入)"
        case "2A29": return "(厂商名)"
        case "2A24": return "(型号)"
        default: return ""
        }
    }

    private static func properties(_ properties: CBCharacteristicProperties) -> String {
        var names: [String] = []
        if properties.contains(.read) { names.append("read") }
        if properties.contains(.write) { names.append("write") }
        if properties.contains(.writeWithoutResponse) { names.append("writeNR") }
        if properties.contains(.notify) { names.append("notify") }
        if properties.contains(.indicate) { names.append("indicate") }
        return names.isEmpty ? "" : "[\(names.joined(separator: ","))]"
    }
}

extension Data {
    var hexPreview: String {
        prefix(24).map { String(format: "%02X", $0) }.joined(separator: " ")
            + (count > 24 ? " …(\(count) 字节)" : "")
    }
}
