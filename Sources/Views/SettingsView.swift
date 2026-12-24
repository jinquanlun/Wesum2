import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

// MARK: - Unified Settings Sheet (Accessed via Top-Right Gear Button)

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @AppStorage("appAppearance") private var appAppearanceRaw = AppAppearance.system.rawValue
    @AppStorage("autoNotifyTodos") private var autoNotifyTodos = true
    @AppStorage("inspirationCategories") private var inspirationCategories = Pipelines.defaultInspirationCategories.joined(separator: ",")

    // Unified Analysis & Chat Preferences (Single Source of Truth)
    @AppStorage("chats_defaultScope") private var defaultScopeRaw = ChatDefaultScope.autoWatched.rawValue
    @AppStorage("chats_defaultRange") private var defaultRangeRaw = AnalysisRange.incremental.rawValue
    @AppStorage("chats_defaultReportMode") private var defaultReportModeRaw = ReportMode.full.rawValue
    @AppStorage("chats_defaultMessageCap") private var defaultMessageCapRaw = MessageCapOption.cap2000.rawValue
    @AppStorage("chats_defaultEnableOCR") private var defaultEnableOCR = true
    @AppStorage("chats_defaultEnableDocs") private var defaultEnableDocs = true
    @AppStorage("chats_defaultEnableLinks") private var defaultEnableLinks = false
    @AppStorage("chats_defaultTokenSaver") private var defaultTokenSaver = true
    @AppStorage("chats_showUnreadDot") private var showUnreadDot = true
    @AppStorage("chats_customGroups") private var customGroupsRaw = "投研,AI学习,核心项目"

    // Auto Silent Update & Daily Reminder Preferences
    @AppStorage("autoAnalyzeOnLaunch") private var autoAnalyzeOnLaunch = false
    @AppStorage("autoAnalyzeIntervalHours") private var autoAnalyzeIntervalHours = 12
    @AppStorage("notifyWhenAutoAnalyzeDone") private var notifyWhenAutoAnalyzeDone = true
    @AppStorage("dailyReminderEnabled") private var dailyReminderEnabled = false
    @AppStorage("dailyReminderHour") private var dailyReminderHour = 21
    @AppStorage("dailyReminderMinute") private var dailyReminderMinute = 30

    @State private var profiles: [LLMProfile] = LLMConfigStore.loadProfiles()
    @State private var activeProfileID: String = LLMConfigStore.activeProfileID
    @State private var editingProfile: LLMProfile?
    @State private var addingProfile = false

    @State private var importing = false
    @State private var testing = false
    @State private var scanning = false
    @State private var wcStatus: WeChatAccess.Status?
    @State private var selectedAccountID = UserDefaults.standard.string(forKey: WeChatAccess.selectedAccountKey) ?? ""
    @State private var notifStatusText = "检查中…"
    @State private var newGroupDraft = ""

    // Mandatory Confirmations for Destructive Actions (Book 1 Ch.5 Forcing Functions)
    @State private var confirmClearSnapshot = false
    @State private var confirmClearCache = false
    @State private var confirmClearAnalysis = false

    private var activeProfile: LLMProfile {
        profiles.first(where: { $0.id == activeProfileID }) ?? profiles[0]
    }

    private var groupList: [String] {
        customGroupsRaw
            .components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                // 1. WeChat Data Connection (Plain Human Status)
                Section {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(weChatStatusColor)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(weChatHumanTitle)
                                .font(.system(size: 15, weight: .semibold))
                            Text(weChatHumanSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)

                    if let wcStatus, wcStatus.accounts.count > 1 {
                        Picker("当前微信账号", selection: $selectedAccountID) {
                            ForEach(wcStatus.accounts) { acc in
                                Text(acc.label).tag(acc.id)
                            }
                        }
                        .onChange(of: selectedAccountID) { oldID, newID in
                            guard !oldID.isEmpty, !newID.isEmpty, newID != Snapshot.liveAccount?.id else { return }
                            UserDefaults.standard.set(newID, forKey: WeChatAccess.selectedAccountKey)
                            Task { await scanLive(preferredAccountID: newID) }
                        }
                    }

                    Button {
                        Task { await scanLive(preferredAccountID: selectedAccountID.isEmpty ? nil : selectedAccountID) }
                    } label: {
                        HStack {
                            Label(scanning ? "正在同步微信…" : "同步最新微信数据", systemImage: "arrow.clockwise")
                                .foregroundStyle(WQTheme.accent)
                            if scanning { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(scanning)

                    Button {
                        importing = true
                    } label: {
                        Label("手动导入微信数据库文件（备用）", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("微信数据连接")
                }

                // 2. AI Model Configuration
                Section {
                    ForEach(profiles) { profile in
                        let isActive = (profile.id == activeProfileID)
                        let hasKey = !LLMConfigStore.apiKey(for: profile).isEmpty || profile.isLocalEndpoint
                        HStack(spacing: 10) {
                            Button {
                                activeProfileID = profile.id
                                LLMConfigStore.setActiveProfileID(profile.id)
                                model.showToast("已切换模型：\(profile.name)", icon: "cpu")
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isActive ? WQTheme.accent : Color.secondary.opacity(0.45))
                                        .font(.system(size: 19))
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(profile.name)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.primary)
                                            if !hasKey {
                                                RexBadge(text: "需填 Key", color: WQTheme.amber)
                                            }
                                        }
                                        Text("\(profile.model.isEmpty ? "未设模型" : profile.model) · \(shortHost(profile.baseURL))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Button {
                                editingProfile = profile
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.subheadline)
                                    .foregroundStyle(WQTheme.accent)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                        }
                        .swipeActions(edge: .trailing) {
                            if profiles.count > 1 {
                                Button("删除", role: .destructive) {
                                    LLMConfigStore.delete(id: profile.id)
                                    reloadProfiles()
                                }
                            }
                        }
                    }

                    Button {
                        addingProfile = true
                    } label: {
                        Label("添加模型 / 服务商", systemImage: "plus.circle.fill")
                            .foregroundStyle(WQTheme.accent)
                    }

                    Button {
                        Task { await testActiveModel() }
                    } label: {
                        HStack {
                            Label(testing ? "正在测试 \(activeProfile.name)…" : "测试当前模型连接", systemImage: "bolt.horizontal.circle")
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing)
                } header: {
                    Text("AI 模型配置")
                } footer: {
                    Text("支持任意 OpenAI /v1 兼容接口（DeepSeek、OpenAI、Gemini、OpenRouter、硅基流动、本地 Ollama 等），API Key 仅存于本机 Keychain。")
                }

                // 3. Auto Silent Update & Daily Reminder
                Section {
                    Toggle(isOn: $autoAnalyzeOnLaunch) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("打开 App 自动静默更新重点关注")
                            Text("切回前台且超过间隔时间、有新消息时自动在后台提炼")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(WQTheme.accent)

                    if autoAnalyzeOnLaunch {
                        Picker("最小自动更新间隔", selection: $autoAnalyzeIntervalHours) {
                            Text("每 6 小时").tag(6)
                            Text("每 12 小时").tag(12)
                            Text("每 24 小时").tag(24)
                        }
                    }

                    Toggle("分析完成后发送本地通知", isOn: $notifyWhenAutoAnalyzeDone)
                        .tint(WQTheme.accent)

                    Toggle("每日定时提醒查看简报", isOn: $dailyReminderEnabled)
                        .tint(WQTheme.accent)
                        .onChange(of: dailyReminderEnabled) { _, on in
                            Task {
                                await NotificationManager.configureDailyDigestReminder(
                                    enabled: on,
                                    hour: dailyReminderHour,
                                    minute: dailyReminderMinute
                                )
                                await refreshNotifStatus()
                            }
                        }

                    if dailyReminderEnabled {
                        DatePicker(
                            "提醒时间",
                            selection: Binding(
                                get: {
                                    Calendar.current.date(bySettingHour: dailyReminderHour, minute: dailyReminderMinute, second: 0, of: Date()) ?? Date()
                                },
                                set: { newDate in
                                    let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                                    dailyReminderHour = comps.hour ?? 21
                                    dailyReminderMinute = comps.minute ?? 30
                                    Task {
                                        await NotificationManager.configureDailyDigestReminder(
                                            enabled: true,
                                            hour: dailyReminderHour,
                                            minute: dailyReminderMinute
                                        )
                                    }
                                }
                            ),
                            displayedComponents: [.hourAndMinute]
                        )
                    }
                } header: {
                    Text("自动更新与推送提醒")
                } footer: {
                    Text("开启「打开 App 自动静默更新」后，每天点开 Wesum 无需手动操作即可自动提炼重点群新消息。")
                }

                // 4. Default Analysis Preferences (Unified Single Source of Truth + Docs / Links / Token Saver)
                Section {
                    Picker("默认时间范围", selection: $defaultRangeRaw) {
                        ForEach(AnalysisRange.allCases.filter { $0 != .custom }) { r in
                            Text(r.rawValue).tag(r.rawValue)
                        }
                    }
                    Picker("默认群日报模式", selection: $defaultReportModeRaw) {
                        ForEach(ReportMode.allCases) { m in
                            Text(m.rawValue).tag(m.rawValue)
                        }
                    }
                    Picker("单群条数上限", selection: $defaultMessageCapRaw) {
                        ForEach(MessageCapOption.allCases) { c in
                            Text(c.label).tag(c.rawValue)
                        }
                    }
                    Toggle(isOn: $defaultTokenSaver) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("智能省 Token 模式（推荐）")
                            Text("过滤纯水闲聊、压缩时间、本地生成词云、略过无有效内容群，可省 55%~75% 费用")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(WQTheme.accent)

                    Toggle("默认开启离线图片识字 (OCR)", isOn: $defaultEnableOCR)
                        .tint(WQTheme.accent)

                    Toggle(isOn: $defaultEnableDocs) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("离线读取微信文档（PDF / Word / Excel）")
                            Text("仅在 iPhone 本地解析已下载文档的纯文本，不上传原文件")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(WQTheme.accent)

                    Toggle(isOn: $defaultEnableLinks) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("抓取群内网页 / 公众号链接正文")
                            Text("会联网读取分享链接正文并本地缓存（默认关闭以保护隐私）")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(WQTheme.accent)
                } header: {
                    Text("一键分析与内容解析")
                }

                // 4. Appearance & Chat List
                Section("外观与列表") {
                    Picker("主题模式", selection: $appAppearanceRaw) {
                        ForEach(AppAppearance.allCases) { mode in
                            Text(mode.rawValue).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("群聊默认视图", selection: $defaultScopeRaw) {
                        ForEach(ChatDefaultScope.allCases) { s in
                            Text(s.rawValue).tag(s.rawValue)
                        }
                    }
                    Toggle("显示未分析新消息绿点", isOn: $showUnreadDot)
                        .tint(WQTheme.accent)
                }

                // 5. Custom Groups & Inspiration Categories
                Section("自定义分组与标签") {
                    ForEach(groupList, id: \.self) { grp in
                        HStack {
                            Text(grp)
                            Spacer()
                            Button(role: .destructive) {
                                removeGroup(grp)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(WQTheme.coral)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack {
                        TextField("新增群分组（如 家人 / 副业）", text: $newGroupDraft)
                        Button("添加") { addGroup() }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WQTheme.accent)
                            .disabled(newGroupDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("灵感分类（逗号分隔）").font(.caption).foregroundStyle(.secondary)
                        TextField("技术/AI,产品/设计,...", text: $inspirationCategories)
                            .font(.subheadline)
                    }
                }

                // 6. Notifications
                Section("待办提醒通知") {
                    HStack {
                        Text("系统通知权限")
                        Spacer()
                        Text(notifStatusText).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("申请 / 刷新通知权限") {
                        Task {
                            _ = await NotificationManager.requestPermissionIfNeeded()
                            await refreshNotifStatus()
                        }
                    }
                    Toggle("AI 提取到截止时间时自动设提醒", isOn: $autoNotifyTodos)
                        .tint(WQTheme.accent)
                }

                // 7. Data & Storage (With Mandatory Confirmations!)
                Section {
                    let breakdown = LocalStore.shared.storageBreakdown()
                    HStack {
                        Text("本机已存记录")
                        Spacer()
                        Text("\(breakdown.summariesCount) 日报 · \(breakdown.todosCount) 待办 · \(breakdown.inspirationsCount) 灵感")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button("清理临时消息与识图索引") {
                        confirmClearCache = true
                    }

                    Button("清除微信同步副本", role: .destructive) {
                        confirmClearSnapshot = true
                    }

                    Button("清空全部日报 / 待办 / 灵感", role: .destructive) {
                        confirmClearAnalysis = true
                    }
                } header: {
                    Text("本机存储与清理")
                }

                // 8. Onboarding Replay & Developer Diagnostics (Isolated)
                Section("帮助与开发者诊断") {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            model.showingOnboarding = true
                        }
                    } label: {
                        Label("重新打开新手配置引导", systemImage: "sparkles.rectangle.stack")
                    }

                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        Label("高级诊断与自检（开发者）", systemImage: "wrench.and.screwdriver")
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog(
                "确认清理临时消息索引？",
                isPresented: $confirmClearCache,
                titleVisibility: .visible
            ) {
                Button("确认清理", role: .destructive) {
                    do {
                        try LocalStore.shared.clearCachedMessagesOnly()
                        model.reloadChats()
                        model.showToast("已清理临时索引（日报/待办/灵感已保留）", icon: "checkmark.circle.fill")
                    } catch {
                        model.showToast(error.localizedDescription, icon: "exclamationmark.triangle", isError: true)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("不会删除你已生成的日报、待办和灵感，下次问答时会自动重新读取。")
            }
            .confirmationDialog(
                "确认清除微信同步副本？",
                isPresented: $confirmClearSnapshot,
                titleVisibility: .visible
            ) {
                Button("清除副本", role: .destructive) {
                    Snapshot.clear()
                    model.chats = []
                    model.selected = []
                    model.showToast("已清除微信同步副本（日报/待办/灵感已保留）", icon: "checkmark.circle.fill")
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清除后需要重新点「同步最新微信数据」才能读取聊天记录。")
            }
            .confirmationDialog(
                "永久清空全部历史分析成果？",
                isPresented: $confirmClearAnalysis,
                titleVisibility: .visible
            ) {
                Button("永久清空", role: .destructive) {
                    do {
                        try LocalStore.shared.clearAnalysisData(includeWatermarks: true)
                        model.reloadDerivedData()
                        model.reloadChats()
                        model.showToast("已清空全部历史日报、待办与灵感", icon: "trash")
                    } catch {
                        model.showToast(error.localizedDescription, icon: "exclamationmark.triangle", isError: true)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将永久删除 \(model.summaries.count) 篇日报、\(model.todos.count) 条待办和 \(model.inspirations.count) 条灵感，此操作不可撤销。")
            }
            .sheet(item: $editingProfile) { profile in
                LLMProfileEditorSheet(
                    existing: profile,
                    canDelete: profiles.count > 1,
                    onSave: { updated, key, setActive in
                        LLMConfigStore.upsert(updated, apiKey: key)
                        if setActive { LLMConfigStore.setActiveProfileID(updated.id) }
                        reloadProfiles()
                        model.showToast("已保存模型「\(updated.name)」", icon: "checkmark.circle.fill")
                    },
                    onDelete: {
                        LLMConfigStore.delete(id: profile.id)
                        reloadProfiles()
                    }
                )
            }
            .sheet(isPresented: $addingProfile) {
                LLMProfileEditorSheet(
                    existing: nil,
                    canDelete: false,
                    onSave: { created, key, setActive in
                        LLMConfigStore.upsert(created, apiKey: key)
                        if setActive { LLMConfigStore.setActiveProfileID(created.id) }
                        reloadProfiles()
                        model.showToast("已添加模型「\(created.name)」", icon: "checkmark.circle.fill")
                    },
                    onDelete: {}
                )
            }
            .task {
                reloadProfiles()
                await refreshNotifStatus()
                if wcStatus == nil {
                    let s = await Task.detached(priority: .utility) { WeChatAccess.checkStatus() }.value
                    wcStatus = s
                    if selectedAccountID.isEmpty, let active = s.activeAccountID {
                        selectedAccountID = active
                    }
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    do {
                        let n = try Snapshot.importFiles(urls)
                        model.reloadChats()
                        model.showToast("已导入 \(n) 个微信数据库文件", icon: "checkmark.circle.fill")
                    } catch {
                        model.showToast(error.localizedDescription, icon: "exclamationmark.triangle", isError: true)
                    }
                case .failure(let error):
                    model.showToast(error.localizedDescription, icon: "exclamationmark.triangle", isError: true)
                }
            }
        }
    }

    // MARK: - Human-Readable WeChat Status

    private var weChatStatusColor: Color {
        if Snapshot.exists { return WQTheme.accent }
        if let wcStatus, wcStatus.dbFound { return WQTheme.accent }
        if let wcStatus, wcStatus.appGroup == nil || wcStatus.buildPatched { return WQTheme.coral }
        return WQTheme.amber
    }

    private var weChatHumanTitle: String {
        if Snapshot.exists {
            return Snapshot.isLive ? "已连接微信" : "已导入本地微信数据"
        }
        guard let wcStatus else { return "正在检测微信连接…" }
        if wcStatus.dbFound { return "已发现微信（\(wcStatus.accounts.count) 个账号）" }
        if wcStatus.appGroup == nil { return "签名权限不完整" }
        if wcStatus.buildPatched { return "当前系统暂不支持直读" }
        if wcStatus.apps.isEmpty { return "未检测到微信" }
        return "等待首次同步"
    }

    private var weChatHumanSubtitle: String {
        if Snapshot.exists {
            if Snapshot.isLive {
                return Snapshot.liveAccount?.label ?? "只读安全快照，退出后台自动清理"
            }
            return "导入时间：\(Snapshot.importedAt?.formatted() ?? "未知")"
        }
        guard let wcStatus else { return "所有数据仅在本机处理" }
        if wcStatus.appGroup == nil { return "签名时需合并 Wesum2.entitlements，详情见底部「高级诊断」" }
        if wcStatus.buildPatched { return "请使用下方「手动导入微信数据库文件」" }
        if wcStatus.dbFound { return "点击下方「同步最新微信数据」即可开始" }
        return "可尝试同步或进入底部「高级诊断」查看详情"
    }

    private func addGroup() {
        let trimmed = newGroupDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = groupList
        if !list.contains(trimmed) {
            list.append(trimmed)
            customGroupsRaw = list.joined(separator: ",")
        }
        newGroupDraft = ""
    }

    private func removeGroup(_ grp: String) {
        customGroupsRaw = groupList.filter { $0 != grp }.joined(separator: ",")
    }

    private func reloadProfiles() {
        profiles = LLMConfigStore.loadProfiles()
        activeProfileID = LLMConfigStore.activeProfileID
    }

    private func shortHost(_ raw: String) -> String {
        URL(string: raw)?.host ?? raw
    }

    private func refreshNotifStatus() async {
        let s = await NotificationManager.authorizationStatus()
        switch s {
        case .authorized: notifStatusText = "已开启"
        case .provisional: notifStatusText = "临时允许"
        case .ephemeral: notifStatusText = "临时"
        case .denied: notifStatusText = "已关闭（需去系统设置开启）"
        case .notDetermined: notifStatusText = "尚未申请"
        @unknown default: notifStatusText = "未知"
        }
    }

    private func scanLive(preferredAccountID: String? = nil) async {
        scanning = true
        defer { scanning = false }
        let checked = await Task.detached(priority: .userInitiated) { WeChatAccess.checkStatus() }.value
        wcStatus = checked
        let targetID = preferredAccountID ?? checked.activeAccountID
        if let targetID { selectedAccountID = targetID }
        do {
            let n = try await Task.detached(priority: .userInitiated) { try Snapshot.scanLive(preferredAccountID: targetID) }.value
            model.reloadChats()
            model.showToast("同步成功，已读取 \(n) 个数据库文件", icon: "checkmark.circle.fill")
        } catch {
            model.showToast("同步失败：\(error.localizedDescription)", icon: "exclamationmark.triangle", isError: true)
        }
    }

    private func testActiveModel() async {
        testing = true
        defer { testing = false }
        do {
            let client = try DeepSeekClient.fromProfile(activeProfile)
            let reply = try await client.chat([["role": "user", "content": "回复一个字：好"]], temperature: 0)
            model.showToast("\(activeProfile.name) 连接正常：\(reply.prefix(20))", icon: "checkmark.circle.fill")
        } catch {
            model.showToast("\(activeProfile.name) 连接失败：\(error.localizedDescription)", icon: "exclamationmark.triangle", isError: true)
        }
    }
}

// MARK: - Generic Custom LLM Profile Editor Sheet (With Progressive Disclosure)

struct LLMProfileEditorSheet: View {
    let existing: LLMProfile?
    let canDelete: Bool
    let onSave: (LLMProfile, String, Bool) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var baseURL: String
    @State private var modelID: String
    @State private var apiKey: String
    @State private var showKey = false
    @State private var temperature: Double
    @State private var maxTokens: Int
    @State private var supportsJSONMode: Bool
    @State private var customHeadersText: String
    @State private var setAsActive: Bool
    @State private var showAdvanced = false

    @State private var fetchedModels: [String] = []
    @State private var fetchingModels = false
    @State private var testing = false
    @State private var feedback = ""

    private let maxTokenChoices = [0, 4096, 8192, 16384]

    init(existing: LLMProfile?,
         canDelete: Bool,
         onSave: @escaping (LLMProfile, String, Bool) -> Void,
         onDelete: @escaping () -> Void) {
        self.existing = existing
        self.canDelete = canDelete
        self.onSave = onSave
        self.onDelete = onDelete

        let p = existing ?? LLMProfile(name: "新模型配置", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini")
        _name = State(initialValue: p.name)
        _baseURL = State(initialValue: p.baseURL)
        _modelID = State(initialValue: p.model)
        _apiKey = State(initialValue: existing.map { LLMConfigStore.apiKey(for: $0) } ?? "")
        _temperature = State(initialValue: p.temperature)
        _maxTokens = State(initialValue: p.maxTokens)
        _supportsJSONMode = State(initialValue: p.supportsJSONMode)
        let hdrLines = p.customHeaders.sorted(by: { $0.key < $1.key }).map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        _customHeadersText = State(initialValue: hdrLines)
        _setAsActive = State(initialValue: existing == nil || existing?.id == LLMConfigStore.activeProfileID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("一键填入常见服务商") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(LLMPreset.all) { preset in
                                Button {
                                    applyPreset(preset)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(preset.name)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.primary)
                                        Text(preset.defaultModel.isEmpty ? "自定义" : preset.defaultModel)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(WQTheme.surfaceMuted)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("基本参数（OpenAI /v1 协议）") {
                    TextField("配置名称（如 DeepSeek / OpenAI）", text: $name)
                    TextField("Base URL（如 https://api.openai.com/v1）", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    HStack {
                        if showKey {
                            TextField("API Key（本地模型可留空）", text: $apiKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("API Key（本地模型可留空）", text: $apiKey)
                        }
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack {
                        TextField("模型 ID（如 deepseek-chat）", text: $modelID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            Task { await loadModels() }
                        } label: {
                            if fetchingModels {
                                ProgressView()
                            } else {
                                Text("拉取模型")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(WQTheme.accent)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(fetchingModels)
                    }

                    if !fetchedModels.isEmpty {
                        Picker("从接口选择模型 (\(fetchedModels.count))", selection: $modelID) {
                            ForEach(fetchedModels, id: \.self) { m in
                                Text(m).tag(m)
                            }
                        }
                    }

                    Toggle("保存后设为当前默认模型", isOn: $setAsActive)
                        .tint(WQTheme.accent)
                }

                // Progressive Disclosure for Power-User Params
                Section {
                    DisclosureGroup("高级参数（温度 / Token / JSON 兼容 / 请求头）", isExpanded: $showAdvanced) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("默认温度 (Temperature)")
                                Spacer()
                                Text(String(format: "%.2f", temperature))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $temperature, in: 0...1.2, step: 0.05)
                                .tint(WQTheme.accent)
                        }

                        Picker("最大输出 Token", selection: $maxTokens) {
                            Text("不限制（由服务商默认）").tag(0)
                            ForEach(maxTokenChoices.filter { $0 > 0 }, id: \.self) { n in
                                Text("\(n)").tag(n)
                            }
                        }

                        Toggle(isOn: $supportsJSONMode) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启用结构化 JSON 模式")
                                Text("推理模型（如 R1 / o1）不支持时请关闭")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(WQTheme.accent)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("自定义请求头（可选，每行 Key: Value）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("HTTP-Referer: https://example.com", text: $customHeadersText, axis: .vertical)
                                .font(.system(.caption, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .lineLimit(2...4)
                        }
                    }
                }

                Section {
                    Button {
                        Task { await testDraft() }
                    } label: {
                        HStack {
                            Label(testing ? "测试连接中…" : "测试此配置连接", systemImage: "bolt.fill")
                                .foregroundStyle(WQTheme.accent)
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing)

                    if !feedback.isEmpty {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(feedback.contains("成功") || feedback.contains("拉取到") ? WQTheme.accent : WQTheme.coral)
                    }
                }

                if canDelete {
                    Section {
                        Button("删除此模型配置", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "添加模型配置" : "编辑模型配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let profile = buildDraftProfile()
                        onSave(profile, apiKey, setAsActive)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func applyPreset(_ preset: LLMPreset) {
        name = preset.name
        baseURL = preset.baseURL
        if !preset.defaultModel.isEmpty { modelID = preset.defaultModel }
        supportsJSONMode = preset.supportsJSONMode
        feedback = preset.note
    }

    private func parseHeaders() -> [String: String] {
        var out: [String: String] = [:]
        for raw in customHeadersText.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if !k.isEmpty && !v.isEmpty { out[k] = v }
        }
        return out
    }

    private func buildDraftProfile() -> LLMProfile {
        LLMProfile(
            id: existing?.id ?? UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: modelID.trimmingCharacters(in: .whitespacesAndNewlines),
            temperature: temperature,
            maxTokens: maxTokens,
            supportsJSONMode: supportsJSONMode,
            customHeaders: parseHeaders()
        )
    }

    private func loadModels() async {
        fetchingModels = true
        feedback = ""
        defer { fetchingModels = false }
        do {
            var p = buildDraftProfile()
            if p.model.isEmpty { p.model = "placeholder" }
            let client = try DeepSeekClient.fromProfile(p, apiKey: apiKey)
            let models = try await client.fetchModels()
            fetchedModels = models
            if modelID.isEmpty, let first = models.first { modelID = first }
            feedback = "拉取到 \(models.count) 个可用模型"
        } catch {
            feedback = "拉取失败：\(error.localizedDescription)"
        }
    }

    private func testDraft() async {
        testing = true
        feedback = ""
        defer { testing = false }
        do {
            let client = try DeepSeekClient.fromProfile(buildDraftProfile(), apiKey: apiKey)
            let reply = try await client.chat([["role": "user", "content": "回复一个字：好"]], temperature: 0)
            feedback = "连接成功：\(reply.prefix(40))"
        } catch {
            feedback = "连接失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 3-Step First-Launch Onboarding Wizard (Book 1 Ch.4 Constraints + Book 2 Ch.7 Positive Start)

struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @State private var step = 0
    @State private var selectedPreset = LLMPreset.all[0]
    @State private var apiKeyDraft = ""
    @State private var testingKey = false
    @State private var keyTestOK = false
    @State private var keyFeedback = ""
    @State private var scanningWeChat = false
    @State private var weChatFeedback = ""

    private var recommendedChats: [ChatItem] {
        Array(model.chats.filter { !$0.hidden && $0.isGroup }.prefix(12))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                VStack(spacing: 0) {
                    // Clean 3-step progress bar
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { i in
                            Capsule()
                                .fill(i <= step ? WQTheme.accent : WQTheme.surfaceMuted)
                                .frame(height: 4)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if step == 0 {
                                step1WeChat
                            } else if step == 1 {
                                step2LLM
                            } else {
                                step3PickChats
                            }
                        }
                        .padding(24)
                    }

                    // Bottom Action Bar
                    VStack(spacing: 10) {
                        if step < 2 {
                            Button {
                                withAnimation(.snappy) { step += 1 }
                            } label: {
                                Text(step == 0 ? "下一步：接入 AI 模型" : "下一步：挑选常看群聊")
                                    .font(.system(size: 16, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(WQTheme.accent)
                                    .foregroundStyle(WQTheme.onAccent)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                model.markOnboardingDone()
                                if !model.watchedChats.isEmpty && model.hasValidLLMConfig {
                                    var opts = AnalysisOptions.fromDefaults()
                                    opts.range = .day
                                    model.startAnalysis(chats: model.watchedChats, options: opts)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                    Text(model.watchedChats.isEmpty ? "进入 Wesum" : "完成并生成首份群聊日报 (\(model.watchedChats.count)群)")
                                }
                                .font(.system(size: 16, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(WQTheme.accent)
                                .foregroundStyle(WQTheme.onAccent)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if step > 0 {
                        Button("上一步") { withAnimation(.snappy) { step -= 1 } }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("稍后配置") {
                        model.markOnboardingDone()
                    }
                    .font(.subheadline)
                    .foregroundStyle(WQTheme.textSecondary)
                }
            }
            .onAppear {
                let active = LLMConfigStore.activeProfile
                apiKeyDraft = LLMConfigStore.apiKey(for: active)
                if !apiKeyDraft.isEmpty { keyTestOK = true }
            }
        }
    }

    private var step1WeChat: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "bubble.left.and.sparkles.fill")
                .font(.system(size: 38))
                .foregroundStyle(WQTheme.accent)
                .padding(.top, 8)

            Text("欢迎使用 Wesum")
                .font(.system(size: 26, weight: .bold))
            Text("几分钟内把每天上千条微信群聊，变成清晰的热点日报、待办事项与灵感笔记。所有数据仅在本机处理。")
                .font(WQFont.body)
                .foregroundStyle(WQTheme.textSecondary)
                .lineSpacing(4)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: model.chats.isEmpty ? "antenna.radiowaves.left.and.right" : "checkmark.circle.fill")
                        .foregroundStyle(WQTheme.accent)
                    Text(model.chats.isEmpty ? "第 1 步：连接本机微信数据" : "已发现 \(model.chats.filter { !$0.hidden }.count) 个微信会话")
                        .font(WQFont.title)
                }

                if !weChatFeedback.isEmpty {
                    Text(weChatFeedback)
                        .font(.caption)
                        .foregroundStyle(WQTheme.textSecondary)
                }

                Button {
                    Task { await runInitialScan() }
                } label: {
                    HStack(spacing: 8) {
                        if scanningWeChat { ProgressView().controlSize(.small) }
                        Text(scanningWeChat ? "正在读取微信…" : (model.chats.isEmpty ? "立即连接微信" : "重新同步微信"))
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(WQTheme.accentSoft)
                    .foregroundStyle(WQTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(scanningWeChat)
            }
            .rexCard(padding: 18, cornerRadius: 18)
        }
    }

    private var step2LLM: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("第 2 步：接入 AI 大脑")
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 8)
            Text("选择你常用的模型服务商并填入 API Key（仅加密存储在你的 iPhone Keychain 中）。")
                .font(WQFont.body)
                .foregroundStyle(WQTheme.textSecondary)
                .lineSpacing(3.5)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LLMPreset.all.prefix(7)) { preset in
                        let active = (selectedPreset.id == preset.id)
                        Button {
                            selectedPreset = preset
                            keyTestOK = false
                            keyFeedback = ""
                        } label: {
                            Text(preset.name)
                                .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .background(active ? WQTheme.accent : WQTheme.cardBackground)
                                .foregroundStyle(active ? WQTheme.onAccent : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("\(selectedPreset.name) · \(selectedPreset.defaultModel)")
                    .font(.system(size: 14, weight: .semibold))
                SecureField("粘贴 API Key（如 sk-...）", text: $apiKeyDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(WQTheme.surfaceMuted)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button {
                    Task { await saveAndTestOnboardingKey() }
                } label: {
                    HStack(spacing: 8) {
                        if testingKey { ProgressView().controlSize(.small) }
                        Text(testingKey ? "正在验证连通性…" : (keyTestOK ? "✓ 验证通过，已保存" : "保存并测试连接"))
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(WQTheme.accentSoft)
                    .foregroundStyle(WQTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(testingKey || (apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedPreset.id != "ollama"))

                if !keyFeedback.isEmpty {
                    Text(keyFeedback)
                        .font(.caption)
                        .foregroundStyle(keyTestOK ? WQTheme.accent : WQTheme.coral)
                }
            }
            .rexCard(padding: 18, cornerRadius: 18)
        }
    }

    private var step3PickChats: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("第 3 步：选几个最常看的群")
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 8)
            Text("挑出 3~5 个信息量最大的核心群，之后在「今日」点一键更新即可自动生成它们的日报和待办。")
                .font(WQFont.body)
                .foregroundStyle(WQTheme.textSecondary)
                .lineSpacing(3.5)

            if recommendedChats.isEmpty {
                Text("暂未同步到群聊列表，你可以先点击下方进入 App，稍后在「群聊」页再挑选。")
                    .font(.subheadline)
                    .foregroundStyle(WQTheme.textSecondary)
                    .rexCard(padding: 16, cornerRadius: 16)
            } else {
                VStack(spacing: 8) {
                    ForEach(recommendedChats) { chat in
                        Button {
                            model.toggleWatched(chat)
                        } label: {
                            HStack(spacing: 12) {
                                ChatAvatarView(name: chat.name, category: chat.category, isGroup: chat.isGroup, seed: chat.id, size: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(chat.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(chat.messageCount) 条消息")
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: chat.watched ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22))
                                    .foregroundStyle(chat.watched ? WQTheme.accent : WQTheme.textSecondary.opacity(0.4))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(chat.watched ? WQTheme.accentSoft : WQTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(chat.watched ? WQTheme.accent.opacity(0.4) : WQTheme.hairline, lineWidth: 0.6)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func runInitialScan() async {
        scanningWeChat = true
        weChatFeedback = ""
        defer { scanningWeChat = false }
        do {
            let n = try await Task.detached(priority: .userInitiated) { try Snapshot.scanLive() }.value
            weChatFeedback = "已成功读取 \(n) 个微信数据库文件"
            model.reloadChats(rescanLiveIfNeeded: false)
        } catch {
            weChatFeedback = "暂未直接读到微信（可先跳过，稍后在「设置 → 导入文件」或「高级诊断」处理）：\(error.localizedDescription)"
        }
    }

    private func saveAndTestOnboardingKey() async {
        testingKey = true
        keyFeedback = ""
        defer { testingKey = false }
        let existing = LLMConfigStore.activeProfile
        let profile = LLMProfile(
            id: existing.id,
            name: selectedPreset.name,
            baseURL: selectedPreset.baseURL,
            model: selectedPreset.defaultModel.isEmpty ? "gpt-4o-mini" : selectedPreset.defaultModel,
            temperature: 0.3,
            maxTokens: 8192,
            supportsJSONMode: selectedPreset.supportsJSONMode
        )
        LLMConfigStore.upsert(profile, apiKey: apiKeyDraft)
        LLMConfigStore.setActiveProfileID(profile.id)
        do {
            let client = try DeepSeekClient.fromProfile(profile, apiKey: apiKeyDraft)
            let reply = try await client.chat([["role": "user", "content": "回复一个字：好"]], temperature: 0)
            keyTestOK = true
            keyFeedback = "连接成功：\(reply.prefix(20))"
        } catch {
            keyTestOK = false
            keyFeedback = "连接失败：\(error.localizedDescription)"
        }
    }
}
