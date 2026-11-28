import SwiftUI
import SwiftData
import OpenScaleCore

struct RecordsView: View {
    let user: UserProfile

    @Environment(\.modelContext) private var context
    @Query private var records: [MeasurementRecord]
    @State private var showEditor = false
    @State private var recordToEdit: MeasurementRecord?

    init(user: UserProfile) {
        self.user = user
        let uid = user.id
        _records = Query(
            filter: #Predicate<MeasurementRecord> { $0.userID == uid },
            sort: [SortDescriptor(\MeasurementRecord.date, order: .reverse)]
        )
    }

    private struct MonthGroup: Identifiable {
        let id: String
        let title: String
        let records: [MeasurementRecord]
    }

    private var groups: [MonthGroup] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月"
        let grouped = Dictionary(grouping: records) { formatter.string(from: $0.date) }
        return grouped
            .map { MonthGroup(id: $0.key, title: $0.key, records: $0.value.sorted { $0.date > $1.date }) }
            .sorted { ($0.records.first?.date ?? .distantPast) > ($1.records.first?.date ?? .distantPast) }
    }

    var body: some View {
        Group {
            if records.isEmpty {
                EmptyHint(
                    title: "还没有记录",
                    message: "点右上角 + 手动添加，或到「设置 → 蓝牙秤」连接体重秤。",
                    systemImage: "list.bullet.rectangle"
                )
                .padding()
            } else {
                List {
                    ForEach(groups) { group in
                        Section(group.title) {
                            ForEach(group.records) { record in
                                Button {
                                    recordToEdit = record
                                } label: {
                                    RecordRow(record: record, user: user)
                                }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        context.delete(record)
                                        try? context.save()
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("记录")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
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
    }
}
