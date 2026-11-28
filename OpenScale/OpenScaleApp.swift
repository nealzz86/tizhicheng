import SwiftUI
import SwiftData

@main
struct OpenScaleApp: App {
    private let container: ModelContainer

    init() {
        let schema = Schema([UserProfile.self, MeasurementRecord.self])
        let demoMode = ProcessInfo.processInfo.arguments.contains("-demo")
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: demoMode)
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("无法打开数据库：\(error)")
        }
        #if DEBUG
        if demoMode {
            DemoData.seed(in: container.mainContext)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \UserProfile.createdAt) private var users: [UserProfile]
    @AppStorage("currentUserID") private var currentUserIDString = ""
    @State private var selectedTab: Int = {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-tab"),
           index + 1 < arguments.count,
           let value = Int(arguments[index + 1]) {
            return value
        }
        return 0
    }()

    private var currentUser: UserProfile? {
        if let id = UUID(uuidString: currentUserIDString),
           let match = users.first(where: { $0.id == id }) {
            return match
        }
        return users.first
    }

    var body: some View {
        Group {
            if let user = currentUser {
                TabView(selection: $selectedTab) {
                    NavigationStack {
                        DashboardView(user: user)
                    }
                    .tabItem { Label("摘要", systemImage: "heart.text.square.fill") }
                    .tag(0)

                    NavigationStack {
                        ChartsView(user: user)
                    }
                    .tabItem { Label("图表", systemImage: "chart.xyaxis.line") }
                    .tag(1)

                    NavigationStack {
                        RecordsView(user: user)
                    }
                    .tabItem { Label("记录", systemImage: "list.bullet.rectangle") }
                    .tag(2)

                    NavigationStack {
                        SettingsView(user: user)
                    }
                    .tabItem { Label("设置", systemImage: "gearshape.fill") }
                    .tag(3)
                }
                .id(user.id)
                .tint(.accentColor)
            } else {
                ProgressView("正在初始化…")
            }
        }
        .task { bootstrap() }
        .onChange(of: users.count) { _, _ in bootstrap() }
    }

    private func bootstrap() {
        if currentUser == nil {
            if let user = UserBootstrap.ensureDefaultUser(in: context) {
                currentUserIDString = user.id.uuidString
            }
        } else if currentUserIDString.isEmpty, let id = currentUser?.id {
            currentUserIDString = id.uuidString
        }
    }
}
