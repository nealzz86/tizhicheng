import Foundation
import Observation
import OpenScaleCore

/// A scale the user has connected to at least once.
///
/// CoreBluetooth peripheral identifiers are stable per phone (not per device), so they
/// are a usable key for remembering a scale across launches.
struct SavedDevice: Codable, Identifiable, Equatable {
    var id: UUID
    /// Name the scale advertises.
    var name: String
    /// Name the user gave it, when they renamed it.
    var customName: String?
    var driverID: String
    var driverName: String
    var lastConnectedAt: Date
    var connectCount: Int

    var displayName: String {
        if let customName, !customName.trimmingCharacters(in: .whitespaces).isEmpty {
            return customName
        }
        return name.isEmpty ? "未命名设备" : name
    }
}

/// The scales this phone has talked to, plus which one connects automatically.
@Observable
final class SavedDeviceStore {
    static let shared = SavedDeviceStore()

    private static let devicesKey = "savedScaleDevices"
    private static let defaultKey = "defaultScaleDeviceID"

    private(set) var devices: [SavedDevice] = []
    private(set) var defaultDeviceID: UUID?

    private init() {
        load()
    }

    var defaultDevice: SavedDevice? {
        devices.first { $0.id == defaultDeviceID }
    }

    /// Records a connection, keeping the user's custom name and bumping the counter.
    func record(_ device: DiscoveredScale) {
        let driverID = device.support?.driverID ?? ""
        let driverName = device.support?.displayName ?? "未识别"
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index].name = device.name.isEmpty ? devices[index].name : device.name
            devices[index].lastConnectedAt = .now
            devices[index].connectCount += 1
            if !driverID.isEmpty {
                devices[index].driverID = driverID
                devices[index].driverName = driverName
            }
        } else {
            devices.append(SavedDevice(
                id: device.id,
                name: device.name,
                customName: nil,
                driverID: driverID,
                driverName: driverName,
                lastConnectedAt: .now,
                connectCount: 1
            ))
        }
        // The first scale that is used becomes the automatic one.
        if defaultDeviceID == nil {
            defaultDeviceID = device.id
        }
        save()
    }

    func rename(_ id: UUID, to name: String) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        devices[index].customName = trimmed.isEmpty ? nil : trimmed
        save()
    }

    func remove(_ id: UUID) {
        devices.removeAll { $0.id == id }
        if defaultDeviceID == id {
            defaultDeviceID = devices.first?.id
        }
        save()
    }

    func setDefault(_ id: UUID?) {
        defaultDeviceID = id
        save()
    }

    // MARK: - Persistence

    private func load() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.devicesKey),
           let decoded = try? JSONDecoder().decode([SavedDevice].self, from: data) {
            devices = decoded.sorted { $0.lastConnectedAt > $1.lastConnectedAt }
        }
        if let raw = defaults.string(forKey: Self.defaultKey) {
            defaultDeviceID = UUID(uuidString: raw)
        }

        // A scale always advertises a name; an unnamed entry cannot be told apart from
        // the other nameless devices around it. A 香山 entry is only believable when the
        // name still looks like one — an earlier build claimed unrelated devices from
        // their manufacturer data and recorded them here.
        let named = devices.filter { device in
            guard !device.name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            guard device.driverID == SenssunDriver.identifier else { return true }
            let upper = device.name.uppercased()
            return (Senssun.nameMarkers + Senssun.broadcastNameMarkers).contains {
                upper.contains($0)
            }
        }
        if named.count != devices.count {
            devices = named
            if let id = defaultDeviceID, !devices.contains(where: { $0.id == id }) {
                defaultDeviceID = devices.first?.id
            }
            save()
        }
    }

    private func save() {
        devices.sort { $0.lastConnectedAt > $1.lastConnectedAt }
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: Self.devicesKey)
        }
        defaults.set(defaultDeviceID?.uuidString, forKey: Self.defaultKey)
    }

    #if DEBUG
    /// Fills the list in memory only (no persistence), for `-demo` screenshots.
    func seedForPreview(_ devices: [SavedDevice], defaultID: UUID?) {
        self.devices = devices
        defaultDeviceID = defaultID
    }
    #endif
}
