import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import OpenScaleCore

struct SettingsView: View {
    let user: UserProfile

    @Environment(\.modelContext) private var context
    @Query(sort: \UserProfile.createdAt) private var users: [UserProfile]
    @Query(sort: \MeasurementRecord.date, order: .reverse) private var allRecords: [MeasurementRecord]
    @AppStorage("currentUserID") private var currentUserIDString = ""
    @AppStorage("healthKitAutoSync") private var autoSyncHealthKit = false
    @AppStorage("developerMode") private var developerMode = false

    @State private var showImporter = false
    @State private var importMessage = ""
    @State private var showImportResult = false
    @State private var healthKitStatus = "未请求授权"
    @State private var showScanner = false

    /// DEBUG launch arguments `-devices` / `-metrics` open these pages straight away,
    /// so screenshots of them do not need manual tapping.
    @State private var showDeviceManagement = ProcessInfo.processInfo.arguments.contains("-devices")
    @State private var showMetricVisibility = ProcessInfo.processInfo.arguments.contains("-metrics")
    @State private var showRecordCleanup = ProcessInfo.processInfo.arguments.contains("-cleanup")

    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var userRecords: [MeasurementRecord] {
        allRecords.filter { $0.userID == user.id }
    }

    private var jsonDocument: JSONBackupDocument {
        let data = (try? BackupService.exportJSON(users: users, records: allRecords)) ?? Data()
        return JSONBackupDocument(data: data, filename: BackupCodec.suggestedFileName())
    }

    private var csvDocument: CSVExportDocument {
        let safeName = user.name.replacingOccurrences(of: " ", with: "-")
        let stamp = Date.now.formatted(.dateTime.year().month().day())
        return CSVExportDocument(
            text: BackupService.exportCSV(records: userRecords),
            filename: "体脂秤-\(safeName)-\(stamp).csv"
        )
    }

    var body: some View {
        Form {
            Section("当前用户") {
                NavigationLink {
                    ProfileEditView(user: user)
                } label: {
                    HStack {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name)
                                .font(.body.weight(.medium))
                            Text("\(user.gender.displayName) · \(user.ageYears) 岁 · \(Fmt.number(user.heightCm, digits: 0)) cm")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Picker("切换用户", selection: $currentUserIDString) {
                    ForEach(users) { candidate in
                        Text(candidate.name).tag(candidate.id.uuidString)
                    }
                }

                NavigationLink("管理用户") {
                    UserManagementView(currentUser: user)
                }
            }

            Section {
                NavigationLink {
                    DeviceManagementView(user: user)
                } label: {
                    Label("设备管理", systemImage: "hifispeaker.2")
                }
            } header: {
                Text("设备")
            } footer: {
                Text("查看连接过的秤，重命名、删除，并选择哪台秤自动连接。")
            }

            Section {
                ShareLink(item: jsonDocument, preview: SharePreview("体脂秤 JSON 备份")) {
                    Label("导出 JSON 备份（全部用户）", systemImage: "square.and.arrow.up")
                }
                ShareLink(item: csvDocument, preview: SharePreview("体脂秤 CSV")) {
                    Label("导出 CSV（当前用户）", systemImage: "tablecells")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("导入备份 / CSV", systemImage: "square.and.arrow.down")
                }
                NavigationLink {
                    RecordCleanupView(user: user)
                } label: {
                    Label("清理记录", systemImage: "trash")
                }
            } header: {
                Text("数据")
            } footer: {
                Text("共 \(users.count) 个用户、\(allRecords.count) 条记录。JSON 备份包含全部用户，CSV 只包含当前用户。")
            }

            Section {
                if !HealthKitService.shared.isSupported {
                    Text("此构建未包含 HealthKit")
                        .foregroundStyle(.secondary)
                } else {
                    Toggle("保存记录时写入 HealthKit", isOn: $autoSyncHealthKit)
                    LabeledContent("状态", value: healthKitStatus)
                    Button(healthKitStatus == "未请求授权" ? "请求 HealthKit 权限" : "重新检查权限") {
                        Task { await refreshHealthKit(asking: healthKitStatus == "未请求授权") }
                    }
                    // iOS shows the permission sheet only once per type. After that the
                    // answer can only be changed in the Health app, so point there.
                    if healthKitStatus != "未请求授权" {
                        Button("在「健康」里修改权限") {
                            HealthKitService.shared.openHealthSettings()
                        }
                    }
                }
            } header: {
                Text("健康")
            } footer: {
                Text("写入体重、体脂率、BMI、去脂体重、腰围、基础代谢，以及用户档案里的身高。HealthKit 只在真机上可用，模拟器会提示不支持。")
            }

            Section {
                Button {
                    ScaleSession.shared.presentManually()
                } label: {
                    Label("称重", systemImage: "scalemass")
                }
                Button {
                    showScanner = true
                } label: {
                    Label("扫描蓝牙秤", systemImage: "dot.radiowaves.left.and.right")
                }
                Toggle("开发者模式（显示全部 GATT 服务）", isOn: $developerMode)
            } header: {
                Text("蓝牙秤")
            } footer: {
                Text("「称重」是大字号实时体重界面，测完自动保存。「扫描蓝牙秤」可以看设备列表、手动连接和查看 GATT 服务。支持标准蓝牙体重秤协议（0x181D）、薄荷 B1 / AFU 私有协议和香山 SENSSUN 体脂秤；其它品牌需要对应驱动。香山 IF_B7 只广播体重，体脂、水分、肌肉等是 App 按身高 / 年龄 / 性别估算的，不是秤实测。")
            }

            Section {
                NavigationLink {
                    MetricVisibilityView()
                } label: {
                    Label("指标显示", systemImage: "square.grid.2x2")
                }
            } header: {
                Text("显示")
            } footer: {
                Text("选择摘要页显示哪些指标。")
            }

            Section("关于") {
                LabeledContent("版本", value: Self.versionText)
                if !HealthKitService.shared.isAvailable, HealthKitService.shared.statusText.contains("未包含") {
                    Text("此构建未包含 HealthKit（免费 Apple ID 签名无法开启该能力），其余功能不受影响。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Link(destination: URL(string: "https://github.com/oliexdev/openScale")!) {
                    Label("上游 Android 项目 openScale", systemImage: "link")
                }
                LabeledContent("许可", value: "GPL-3.0")
            }
        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(isPresented: $showDeviceManagement) {
            DeviceManagementView(user: user)
        }
        .navigationDestination(isPresented: $showMetricVisibility) {
            MetricVisibilityView()
        }
        .navigationDestination(isPresented: $showRecordCleanup) {
            RecordCleanupView(user: user)
        }
        .sheet(isPresented: $showScanner) {
            BluetoothScanView(user: user)
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json, .commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .alert("导入完成", isPresented: $showImportResult) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importMessage)
        }
        .task {
            await refreshHealthKit(asking: false)
        }
        .onChange(of: autoSyncHealthKit) { _, enabled in
            // Turning sync on should also put the height that is already in the profile
            // into the Health app; otherwise it would only arrive after the next edit.
            guard enabled else { return }
            let height = user.heightCm
            Task { await HealthKitService.shared.saveHeight(height) }
        }
    }

    /// Reads the current answer from iOS, asking for it only when the user explicitly
    /// wants to grant access for the first time.
    private func refreshHealthKit(asking: Bool) async {
        if asking {
            await HealthKitService.shared.requestAuthorization()
        } else {
            await HealthKitService.shared.refreshStatus()
        }
        healthKitStatus = HealthKitService.shared.statusText
        if let error = HealthKitService.shared.lastError {
            healthKitStatus += "（\(error)）"
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importMessage = "无法读取文件：\(error.localizedDescription)"
            showImportResult = true
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                if url.pathExtension.lowercased() == "json" {
                    let summary = try BackupService.importBackup(data, into: context)
                    importMessage = summary.description
                } else if let text = String(data: data, encoding: .utf8) {
                    let count = BackupService.importCSV(text, into: user, context: context)
                    importMessage = "导入 \(count) 条记录到「\(user.name)」"
                } else {
                    importMessage = "文件不是 UTF-8 文本"
                }
            } catch {
                importMessage = "导入失败：\(error.localizedDescription)"
            }
            showImportResult = true
        }
    }
}
