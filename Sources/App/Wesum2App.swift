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
            ZStack(alignment: .bottom) {
                // Scheme B: 5 High-Frequency Core Tabs (Settings lives in Top-Right Gear)
                TabView(selection: $model.activeTab) {
                    SummariesView()
                        .tag(MainTab.today.rawValue)
                        .tabItem { Label("今日", systemImage: "sun.max") }

                    TodosView()
                        .tag(MainTab.todos.rawValue)
                        .badge(model.openTodoCount)
                        .tabItem { Label("待办", systemImage: "checklist") }

                    QATabView()
                        .tag(MainTab.qa.rawValue)
                        .tabItem { Label("问答", systemImage: "bubble.left.and.text.bubble.right") }

                    InspirationsView()
                        .tag(MainTab.inspirations.rawValue)
                        .tabItem { Label("灵感", systemImage: "lightbulb") }

                    ChatsView()
                        .tag(MainTab.chats.rawValue)
                        .tabItem { Label("群聊", systemImage: "person.2") }
                }

                // Non-blocking Floating Overlays above Tab Bar (Active Analysis Pill + Undo Toast)
                VStack(spacing: 8) {
                    if let job = model.analysisJob {
                        ActiveAnalysisPill(job: job) {
                            model.cancelAnalysis()
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if let toast = model.toast {
                        FloatingToastView(
                            item: toast,
                            onUndo: { model.triggerToastUndo() },
                            onDismiss: { model.dismissToast() }
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 58)
                .animation(.snappy(duration: 0.25), value: model.analysisJob != nil)
                .animation(.snappy(duration: 0.22), value: model.toast)
            }
            .tint(WQTheme.accent)
            .preferredColorScheme(appearance.colorScheme)
            .environmentObject(model)
            .sensoryFeedback(.success, trigger: model.successHapticTick)
            .sensoryFeedback(.warning, trigger: model.warningHapticTick)
            .sensoryFeedback(.selection, trigger: model.selectionHapticTick)
            .sheet(isPresented: $model.showingSettings) {
                SettingsView()
                    .environmentObject(model)
            }
            .sheet(item: $model.customAnalysisRequest) { req in
                UnifiedAnalysisSheet(chats: req.chats)
                    .environmentObject(model)
            }
            .sheet(isPresented: $model.showingOnboarding) {
                OnboardingView()
                    .environmentObject(model)
            }
            .task {
                model.loadCachedChatsImmediately()
                model.reloadChats(rescanLiveIfNeeded: !Snapshot.exists, checkAutoAnalyze: true)
                model.evaluateOnboardingIfNeeded()
            }
            .onOpenURL { url in
                if url.host == "auto-analyze" {
                    model.activeTab = MainTab.today.rawValue
                    model.reloadChats(rescanLiveIfNeeded: true, checkAutoAnalyze: false)
                    if !model.watchedChats.isEmpty {
                        model.startAnalysis(chats: model.watchedChats, options: nil, isAutomatic: true)
                    }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                Snapshot.clearLiveOnly()
            } else if phase == .active {
                model.reloadChats(rescanLiveIfNeeded: !Snapshot.exists, checkAutoAnalyze: true)
            }
        }
    }
}
