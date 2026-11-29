import SwiftUI
import SwiftData
import OpenScaleCore

/// Bulk deletion of weigh-in records.
///
/// Swiping one row at a time is right for a single mistake; this page is for clearing a
/// day's worth or starting a user's history over. Nothing here touches the user profile.
struct RecordCleanupView: View {
    let user: UserProfile

    @Environment(\.modelContext) private var context
    @Query(sort: \MeasurementRecord.date, order: .reverse) private var allRecords: [MeasurementRecord]

    private enum Scope: String, Identifiable {
        case today
        case currentUser
        case allUsers

        var id: String { rawValue }
    }

    @State private var pendingScope: Scope?
    @State private var resultMessage = ""
    @State private var showResult = false

    private var userRecords: [MeasurementRecord] {
        allRecords.filter { $0.userID == user.id }
    }

    private var todayRecords: [MeasurementRecord] {
        let start = Calendar.current.startOfDay(for: .now)
        return userRecords.filter { $0.date >= start }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("当前用户", value: user.name)
                LabeledContent("今天", value: "\(todayRecords.count) 条")
                LabeledContent("累计", value: "\(userRecords.count) 条")
            } header: {
                Text("概况")
            }

            Section {
                Button(role: .destructive) {
                    pendingScope = .today
                } label: {
                    Label("清除「\(user.name)」今天的记录", systemImage: "calendar.badge.minus")
                }
                .disabled(todayRecords.isEmpty)

                Button(role: .destructive) {
                    pendingScope = .currentUser
                } label: {
                    Label("清除「\(user.name)」的全部记录", systemImage: "trash")
                }
                .disabled(userRecords.isEmpty)
            } header: {
                Text("当前用户")
            } footer: {
                Text("只删除称重记录，用户资料和设置都会保留。")
            }

            Section {
                Button(role: .destructive) {
                    pendingScope = .allUsers
                } label: {
                    Label("清除全部用户的全部记录（\(allRecords.count) 条）", systemImage: "trash.fill")
                }
                .disabled(allRecords.isEmpty)
            } header: {
                Text("所有用户")
            } footer: {
                Text("删除后无法恢复，建议先在「设置 → 数据」里导出一份 JSON 备份。已经写入「健康」App 的数据不会跟着删除，需要的话请在健康里单独处理。")
            }
        }
        .navigationTitle("清理记录")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            pendingScope.map(title(for:)) ?? "",
            isPresented: Binding(
                get: { pendingScope != nil },
                set: { if !$0 { pendingScope = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingScope
        ) { scope in
            Button("删除 \(records(for: scope).count) 条记录", role: .destructive) {
                delete(scope)
            }
            Button("取消", role: .cancel) {}
        } message: { scope in
            Text(message(for: scope))
        }
        .alert("已清理", isPresented: $showResult) {
            Button("好", role: .cancel) {}
        } message: {
            Text(resultMessage)
        }
    }

    // MARK: - Scope helpers

    private func records(for scope: Scope) -> [MeasurementRecord] {
        switch scope {
        case .today: return todayRecords
        case .currentUser: return userRecords
        case .allUsers: return allRecords
        }
    }

    private func title(for scope: Scope) -> String {
        switch scope {
        case .today: return "清除今天的记录？"
        case .currentUser: return "清除「\(user.name)」的全部记录？"
        case .allUsers: return "清除全部用户的全部记录？"
        }
    }

    private func message(for scope: Scope) -> String {
        switch scope {
        case .today:
            return "将删除「\(user.name)」今天的 \(todayRecords.count) 条称重记录，无法恢复。"
        case .currentUser:
            return "将删除「\(user.name)」的 \(userRecords.count) 条称重记录，无法恢复。"
        case .allUsers:
            return "将删除所有用户的 \(allRecords.count) 条称重记录，无法恢复。"
        }
    }

    // MARK: - Deletion

    private func delete(_ scope: Scope) {
        // Fetch fresh from the store instead of trusting the @Query snapshot, so the
        // count that gets removed is exactly what the confirmation promised.
        let targets: [MeasurementRecord]
        switch scope {
        case .today:
            let start = Calendar.current.startOfDay(for: .now)
            let userID = user.id
            let descriptor = FetchDescriptor<MeasurementRecord>(
                predicate: #Predicate { $0.userID == userID && $0.date >= start }
            )
            targets = (try? context.fetch(descriptor)) ?? []
        case .currentUser:
            let userID = user.id
            let descriptor = FetchDescriptor<MeasurementRecord>(
                predicate: #Predicate { $0.userID == userID }
            )
            targets = (try? context.fetch(descriptor)) ?? []
        case .allUsers:
            targets = (try? context.fetch(FetchDescriptor<MeasurementRecord>())) ?? []
        }

        let count = targets.count
        targets.forEach { context.delete($0) }
        do {
            try context.save()
            resultMessage = "已删除 \(count) 条记录"
        } catch {
            resultMessage = "删除失败：\(error.localizedDescription)"
        }
        showResult = true
    }
}
