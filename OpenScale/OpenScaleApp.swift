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
    @Environment(\.scenePhase) private var scenePhase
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

    @State private var scale = ScaleSession.shared

    private var openWeighInAtLaunch: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-weighin")
        #else
        return false
        #endif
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
                .overlay {
                    if scale.isPresented {
                        WeighInPopupHost(user: user, session: scale)
                    }
                }
            } else {
                ProgressView("正在初始化…")
            }
        }
        .task {
            bootstrap()
            if let user = currentUser {
                scale.configure(user: user)
                scale.manager.onReading = { reading in
                    scale.handle(reading, user: user, context: context)
                }
                // Listen all the time so a scale that wakes up pops the weigh-in by itself.
                scale.listen()
                if openWeighInAtLaunch {
                    scale.isPresented = true
                }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-fake-scale") {
                    Task { await scale.runFakeWeigh(user: user, context: context) }
                }
                #endif
            }
        }
        .onChange(of: users.count) { _, _ in bootstrap() }
        .onChange(of: currentUser?.id) { _, _ in
            if let user = currentUser {
                scale.configure(user: user)
                scale.manager.onReading = { reading in
                    scale.handle(reading, user: user, context: context)
                }
            }
        }
        .onChange(of: scale.manager.connectionState) { _, state in
            if state.isConnected {
                scale.raisePopupIfNeeded()
            } else if case .idle = state {
                scale.connectionEnded()
            }
        }
        .onChange(of: scale.isPresented) { wasPresented, isPresented in
            // After a weigh finishes and the popup closes itself, land on the data screen
            // so the new record is right there.
            if wasPresented, !isPresented, scale.savedAt != nil {
                selectedTab = 0
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                scale.listen()
            case .background:
                scale.pause()
            default:
                break
            }
        }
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
