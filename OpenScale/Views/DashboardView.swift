import SwiftUI
import SwiftData
import OpenScaleCore

struct DashboardView: View {
    let user: UserProfile

    @Environment(\.modelContext) private var context
    @Query private var records: [MeasurementRecord]
    @AppStorage("currentUserID") private var currentUserIDString = ""

    @State private var showEditor = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-editor")
        #else
        return false
        #endif
    }()

    @State private var recordToEdit: MeasurementRecord?
    @State private var showScanner = false
    @State private var showUserManagement = false

    init(user: UserProfile) {
        self.user = user
        let uid = user.id
        _records = Query(
            filter: #Predicate<MeasurementRecord> { $0.userID == uid },
            sort: [SortDescriptor(\MeasurementRecord.date, order: .reverse)]
        )
    }

    private var weightRecords: [MeasurementRecord] {
        records.filter { $0.weightKg != nil }
    }

    private var latest: MeasurementRecord? { weightRecords.first }
    private var previous: MeasurementRecord? { weightRecords.dropFirst().first }

    private var bmi: Double? {
        guard let weight = latest?.weightKg else { return nil }
        return Metrics.bmi(weightKg: weight, heightCm: user.heightCm)
    }

    private var delta: Double? {
        guard let current = latest?.weightKg, let prior = previous?.weightKg else { return nil }
        return current - prior
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero
                metricsGrid
                recentSection
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(HealthTheme.pageBackground)
        .navigationTitle("摘要")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { userMenu }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    ScaleSession.shared.presentManually()
                } label: {
                    Image(systemName: "scalemass")
                }
                Button {
                    showScanner = true
                } label: {
                    Image(systemName: "dot.radiowaves.left.and.right")
                }
                Button {
                    showEditor = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            MeasurementEditorView(user: user, record: nil)
        }
        .sheet(item: $recordToEdit) { record in
            MeasurementEditorView(user: user, record: record)
        }
        .sheet(isPresented: $showScanner) {
            BluetoothScanView(user: user)
        }
        .sheet(isPresented: $showUserManagement) {
            UserManagementView(currentUser: user)
        }
    }

    private var userMenu: some View {
        Menu {
            Section("切换用户") {
                ForEach(users) { candidate in
                    Button {
                        currentUserIDString = candidate.id.uuidString
                    } label: {
                        if candidate.id == user.id {
                            Label(candidate.name, systemImage: "checkmark")
                        } else {
                            Text(candidate.name)
                        }
                    }
                }
            }
            Divider()
            Button {
                showUserManagement = true
            } label: {
                Label("管理用户", systemImage: "person.2")
            }
        } label: {
            Label(user.name, systemImage: "person.crop.circle")
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.medium))
        }
    }

    @Query(sort: \UserProfile.createdAt) private var users: [UserProfile]

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Image(systemName: "scalemass.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HealthTheme.color(for: .weight))
                        .frame(width: 24, height: 24)
                        .background(HealthTheme.color(for: .weight).opacity(0.15), in: Circle())
                    Text("当前体重")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let bmi {
                    Text(Metrics.bmiCategory(bmi))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HealthTheme.color(for: Metrics.bmiCategory(bmi)))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                if let latestWeight = latest?.weightKg {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Fmt.number(
                            UnitConverter.displayWeight(kilograms: latestWeight, unit: user.weightUnit),
                            digits: 1
                        ))
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(HealthTheme.color(for: .weight))
                        Text(user.weightUnit.symbol)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        if let delta, abs(delta) >= 0.05 {
                            Text(Fmt.delta(delta, unit: user.weightUnit))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(HealthTheme.color(for: .weight).opacity(0.14), in: Capsule())
                                .foregroundStyle(HealthTheme.color(for: .weight))
                        }
                    }
                } else {
                    Text("尚无记录")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                if let date = latest?.date {
                    Text(Fmt.dateTime(date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("点右上角 + 添加第一条")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let goal = user.goalWeightKg, let start = weightRecords.last?.weightKg,
               let current = latest?.weightKg {
                goalProgress(start: start, current: current, goal: goal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .healthCard(padding: 16, cornerRadius: 16)
    }

    private func goalProgress(start: Double, current: Double, goal: Double) -> some View {
        let progress = Metrics.goalProgress(startKg: start, currentKg: current, goalKg: goal) ?? 0
        let remaining = abs(current - goal)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("目标 \(Fmt.weight(goal, unit: user.weightUnit))")
                Spacer()
                Text("还差 \(Fmt.delta(remaining, unit: user.weightUnit).replacingOccurrences(of: "+", with: ""))")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(HealthTheme.color(for: .weight))
                        .frame(width: max(4, proxy.size.width * progress))
                }
            }
            .frame(height: 6)
        }
        .padding(.top, 2)
    }

    private var metricsGrid: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(MetricCategory.allCases) { category in
                let types = MeasurementType.types(in: category).filter { type in
                    guard MetricVisibilityStore.shared.isVisible(type) else { return false }
                    // BMI always has a value once a weight exists; the rest only when recorded.
                    if type == .bmi { return bmi != nil }
                    return latest?[type] != nil
                }
                if !types.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: category.displayName)
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                            spacing: 10
                        ) {
                            ForEach(types) { type in
                                MetricCard(
                                    title: type.displayName,
                                    value: value(for: type),
                                    systemImage: Fmt.icon(for: type),
                                    tint: HealthTheme.color(for: type),
                                    status: status(for: type)
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    /// The user's reference profile, derived from the profile page.
    private var referenceProfile: MetricReferenceProfile {
        MetricReferenceProfile(
            gender: user.gender,
            ageYears: user.ageYears,
            heightCm: user.heightCm
        )
    }

    /// The metric's value, with the BMI derived from the latest weight when the record
    /// itself has none.
    private func rawValue(for type: MeasurementType) -> Double? {
        if type == .bmi { return bmi }
        return latest?[type]
    }

    private func status(for type: MeasurementType) -> MetricStatus? {
        guard let value = rawValue(for: type) else { return nil }
        return Metrics.status(
            for: type,
            value: value,
            weightKg: latest?.weightKg,
            profile: referenceProfile
        )
    }

    private func value(for type: MeasurementType) -> String {
        if type == .bmi, let bmi { return Fmt.bmi(bmi) }
        return Fmt.metric(latest?[type], type: type, user: user)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: "最近记录")
                Spacer()
                if !records.isEmpty {
                    NavigationLink("全部", destination: RecordsView(user: user))
                        .font(.subheadline)
                }
            }

            if records.isEmpty {
                EmptyHint(
                    title: "暂无记录",
                    message: "手动添加一条，或连接蓝牙秤自动记录。",
                    systemImage: "scalemass"
                )
                .background(HealthTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(records.prefix(4).enumerated()), id: \.element.id) { index, record in
                        Button {
                            recordToEdit = record
                        } label: {
                            RecordRow(record: record, user: user)
                        }
                        .buttonStyle(.plain)
                        if index < min(records.count, 4) - 1 {
                            Divider().padding(.leading, 54)
                        }
                    }
                }
                .background(HealthTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }
}

struct RecordRow: View {
    let record: MeasurementRecord
    let user: UserProfile

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.15), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.day(record.date))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text("\(Fmt.time(record.date)) · \(record.source.displayName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.weight(record.weightKg, unit: user.weightUnit))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                if let fat = record.bodyFatPercent {
                    Text("体脂 \(Fmt.number(fat, digits: 1))%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var tint: Color {
        record.source == .bluetooth ? HealthTheme.color(for: .weight) : HealthTheme.color(for: record.source)
    }

    private var icon: String {
        switch record.source {
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .healthKit: return "heart.fill"
        case .imported: return "square.and.arrow.down"
        case .manual: return "square.and.pencil"
        }
    }
}
