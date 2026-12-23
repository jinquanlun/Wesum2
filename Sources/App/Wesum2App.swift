import SwiftUI

@main
struct WQSummaryApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appAppearance") private var appAppearanceRaw = AppAppearance.system.rawValue

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appAppearanceRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $model.activeTab) {
                ChatsView()
                    .tag(0)
                    .tabItem { Label("会话", systemImage: "bubble.left.and.bubble.right") }

                TodosView()
                    .tag(1)
                    .badge(model.openTodoCount)
                    .tabItem { Label("待办", systemImage: "checklist") }

                InspirationsView()
                    .tag(2)
                    .tabItem { Label("灵感", systemImage: "lightbulb") }

                SummariesView()
                    .tag(3)
                    .tabItem { Label("日报", systemImage: "doc.text") }

                SettingsView()
                    .tag(4)
                    .tabItem { Label("设置", systemImage: "gearshape") }
            }
            .tint(WQTheme.accent)
            .preferredColorScheme(appearance.colorScheme)
            .environmentObject(model)
            .task {
                model.loadCachedChatsImmediately()
                model.reloadChats(rescanLiveIfNeeded: !Snapshot.exists)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Drop temp raw DB copies on background; Tier-1 index & Tier-2 cleaned cache persist in LocalStore.
            if phase == .background { Snapshot.clearLiveOnly() }
        }
    }
}
