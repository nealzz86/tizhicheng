import SwiftUI
import SwiftData
import OpenScaleCore

struct UserManagementView: View {
    let currentUser: UserProfile

    @Environment(\.modelContext) private var context
    @Query(sort: \UserProfile.createdAt) private var users: [UserProfile]
    @AppStorage("currentUserID") private var currentUserIDString = ""

    @State private var showAdd = false
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                ForEach(users) { user in
                    Button {
                        currentUserIDString = user.id.uuidString
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.title3)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(user.name)
                                    .foregroundStyle(.primary)
                                Text("\(user.gender.displayName) · \(user.ageYears) 岁 · \(Fmt.number(user.heightCm, digits: 0)) cm")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if user.id == currentUser.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        if users.count > 1 {
                            Button(role: .destructive) {
                                delete(user)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            } footer: {
                Text("删除用户会同时删除该用户的全部记录，且无法恢复。")
            }
        }
        .navigationTitle("用户")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newName = ""
                    showAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .alert("新建用户", isPresented: $showAdd) {
            TextField("昵称", text: $newName)
            Button("创建") { create() }
            Button("取消", role: .cancel) {}
        }
    }

    private func create() {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = UserProfile(name: trimmed.isEmpty ? "新用户" : trimmed)
        context.insert(user)
        try? context.save()
        currentUserIDString = user.id.uuidString
    }

    private func delete(_ user: UserProfile) {
        let userID = user.id
        let descriptor = FetchDescriptor<MeasurementRecord>(
            predicate: #Predicate { $0.userID == userID }
        )
        let records = (try? context.fetch(descriptor)) ?? []
        records.forEach { context.delete($0) }
        context.delete(user)
        try? context.save()

        if currentUserIDString == user.id.uuidString,
           let next = users.first(where: { $0.id != user.id }) {
            currentUserIDString = next.id.uuidString
        }
    }
}
