import SwiftUI
import OpenScaleCore

/// Lists the scales this phone has connected to, with rename, delete and the choice of
/// which one connects automatically.
struct DeviceManagementView: View {
    let user: UserProfile

    @State private var store = SavedDeviceStore.shared
    @State private var session = ScaleSession.shared
    @State private var renaming: SavedDevice?
    @State private var renameText = ""
    @State private var showScanner = false

    private var manager: BluetoothScaleManager { session.manager }

    var body: some View {
        List {
            if store.devices.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("还没有连接过秤", systemImage: "scalemass")
                            .font(.subheadline.weight(.medium))
                        Text("扫描一次并连上你的秤，它就会出现在这里，之后可以重命名、设成默认设备。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            } else {
                Section {
                    ForEach(store.devices) { device in
                        row(device)
                    }
                } header: {
                    Text("已保存的设备")
                } footer: {
                    Text("默认设备会在它出现在附近时自动连接；点一下列表里的设备也可以马上连接。")
                }

                Section("默认设备") {
                    ForEach(store.devices) { device in
                        Button {
                            store.setDefault(device.id)
                        } label: {
                            HStack {
                                Text(device.displayName)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if store.defaultDeviceID == device.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if store.defaultDeviceID != nil {
                        Button("不自动连接任何秤") {
                            store.setDefault(nil)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button {
                    showScanner = true
                } label: {
                    Label("扫描并连接新秤", systemImage: "dot.radiowaves.left.and.right")
                }
            }
        }
        .navigationTitle("设备管理")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showScanner) {
            BluetoothScanView(user: user)
        }
        .alert("重命名", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("名称", text: $renameText)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let device = renaming {
                    store.rename(device.id, to: renameText)
                }
                renaming = nil
            }
        } message: {
            Text("给这台秤起个容易认的名字。")
        }
    }

    private func row(_ device: SavedDevice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(device.displayName)
                    .font(.subheadline.weight(.medium))
                if store.defaultDeviceID == device.id {
                    Text("默认")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
                Button {
                    connect(device)
                } label: {
                    Image(systemName: "link")
                }
                .buttonStyle(.borderless)
            }

            Text("\(device.driverName) · 连接 \(device.connectCount) 次 · 最近 \(Fmt.dateTime(device.lastConnectedAt))")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if device.customName != nil {
                Text("原名称：\(device.name)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                renameText = device.customName ?? device.name
                renaming = device
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button {
                store.setDefault(device.id)
            } label: {
                Label("设为默认设备", systemImage: "star")
            }
            Button(role: .destructive) {
                store.remove(device.id)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                store.remove(device.id)
            } label: {
                Label("删除", systemImage: "trash")
            }
            Button {
                renameText = device.customName ?? device.name
                renaming = device
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .leading) {
            Button {
                store.setDefault(device.id)
            } label: {
                Label("设为默认", systemImage: "star")
            }
            .tint(.accentColor)
        }
    }

    /// Reconnects to a saved scale: use the live scan entry when the scale is around,
    /// otherwise start a scan and let the auto-connect pick it up.
    private func connect(_ device: SavedDevice) {
        if let discovered = manager.devices.first(where: { $0.id == device.id }) {
            manager.connect(discovered)
        } else {
            store.setDefault(device.id)
            manager.startScan()
        }
    }
}
