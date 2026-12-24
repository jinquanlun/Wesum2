import Foundation
import WeChatData
import SwiftUI

enum MainTab: Int, CaseIterable, Hashable {
    case today = 0        // 今日 / 日报
    case todos = 1        // 待办
    case qa = 2           // 问答
    case inspirations = 3 // 灵感
    case chats = 4        // 群聊
}

struct ToastItem: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let icon: String
    let isError: Bool
    let undoTitle: String?

    static func == (lhs: ToastItem, rhs: ToastItem) -> Bool {
        lhs.id == rhs.id
    }
}

struct AnalysisJobState: Equatable {
    var targetCount: Int
    var completed: Int
    var total: Int
    var currentChatName: String
    var statusText: String
    var isPreparing: Bool

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1.0, max(0.05, Double(completed) / Double(total)))
    }
}

struct CustomAnalysisRequest: Identifiable {
    let id = UUID()
    let chats: [ChatItem]
}

@MainActor
final class AppModel: ObservableObject {
    @Published var activeTab: Int = MainTab.today.rawValue
    @Published var chats: [ChatItem] = []
    @Published var selected: Set<String> = []
    @Published var loadError: String?
    @Published var loadWarning: String?
    @Published var isSyncingWeChat = false
    @Published var lastSyncedAt: Date?

    @Published var todos: [TodoItem] = []
    @Published var inspirations: [InspirationCard] = []
    @Published var summaries: [SummaryRecord] = []
    @Published var qaSessions: [PersistedQASession] = []

    // Global UI state (Non-blocking jobs, Toast + Undo, Settings, Onboarding, Deep-Links)
    @Published var analysisJob: AnalysisJobState?
    @Published var lastRunReport: UnifiedRunReport?
    @Published var toast: ToastItem?
    @Published var showingSettings = false
    @Published var showingOnboarding = false
    @Published var customAnalysisRequest: CustomAnalysisRequest?
    @Published var pendingQAChat: ChatItem?
    @Published var pendingOpenSummaryID: String?
    @Published var avatarVersion: Int = 0

    // Haptic triggers
    @Published var successHapticTick = 0
    @Published var warningHapticTick = 0
    @Published var selectionHapticTick = 0

    private var toastDismissTask: Task<Void, Never>?
    private var toastUndoAction: (@MainActor () -> Void)?
    private var analysisTask: Task<Void, Never>?

    // MARK: - Derived Computations

    var selectedChats: [ChatItem] {
        chats.filter { selected.contains($0.id) }
    }

    var watchedChats: [ChatItem] {
        chats.filter { $0.watched && !$0.hidden }
    }

    var chatsWithNewMessages: [ChatItem] {
        watchedChats.filter { $0.hasNewSinceLastRun }
    }

    var openTodoCount: Int {
        todos.filter { $0.status == .open }.count
    }

    var unreviewedOpenTodos: [TodoItem] {
        todos.filter { $0.status == .open && !$0.isReviewed }
    }

    var hasValidLLMConfig: Bool {
        let profile = LLMConfigStore.activeProfile
        if profile.isLocalEndpoint { return !profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return !LLMConfigStore.apiKey(for: profile).isEmpty && !profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var needsSetupAttention: Bool {
        !hasValidLLMConfig || (chats.isEmpty && !Snapshot.exists)
    }

    // MARK: - Toast & Undo

    func showToast(_ message: String,
                   icon: String = "checkmark.circle.fill",
                   isError: Bool = false,
                   duration: TimeInterval? = nil,
                   undoTitle: String? = nil,
                   onUndo: (@MainActor () -> Void)? = nil) {
        toastDismissTask?.cancel()
        toastUndoAction = onUndo
        withAnimation(.snappy(duration: 0.24)) {
            toast = ToastItem(message: message, icon: icon, isError: isError, undoTitle: undoTitle)
        }
        if isError {
            warningHapticTick += 1
        }
        let waitSec = duration ?? (undoTitle != nil ? 4.5 : 2.6)
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(waitSec * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.toast = nil
                self.toastUndoAction = nil
            }
        }
    }

    func triggerToastUndo() {
        toastDismissTask?.cancel()
        let action = toastUndoAction
        toastUndoAction = nil
        withAnimation(.snappy(duration: 0.2)) {
            toast = nil
        }
        action?()
        selectionHapticTick += 1
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        toastUndoAction = nil
        withAnimation(.easeOut(duration: 0.18)) {
            toast = nil
        }
    }

    // MARK: - Cross-Module Navigation

    func openSettings() {
        showingSettings = true
    }

    func openCustomAnalysis(for targets: [ChatItem]) {
        guard !targets.isEmpty else {
            showToast("请先挑选至少一个群聊", icon: "info.circle", isError: false)
            return
        }
        customAnalysisRequest = CustomAnalysisRequest(chats: targets)
    }

    func openQA(for chat: ChatItem) {
        pendingQAChat = chat
        activeTab = MainTab.qa.rawValue
    }

    func openSummary(id: String) {
        pendingOpenSummaryID = id
        activeTab = MainTab.today.rawValue
    }

    func evaluateOnboardingIfNeeded() {
        let completed = UserDefaults.standard.bool(forKey: "wesum_onboarding_done_v2")
        if !completed && (!hasValidLLMConfig || (chats.isEmpty && summaries.isEmpty)) {
            showingOnboarding = true
        }
    }

    func markOnboardingDone() {
        UserDefaults.standard.set(true, forKey: "wesum_onboarding_done_v2")
        showingOnboarding = false
    }

    // MARK: - Data Loading

    func reloadDerivedData() {
        todos = LocalStore.shared.listTodos()
        inspirations = LocalStore.shared.listInspirations()
        summaries = LocalStore.shared.listSummaries()
        qaSessions = LocalStore.shared.listQASessions()
    }

    func loadCachedChatsImmediately() {
        let cached = LocalStore.shared.loadCachedChats(accountID: Snapshot.currentAccountKey)
        if !cached.isEmpty && chats.isEmpty {
            chats = cached
        }
        reloadDerivedData()
    }

    func reloadChats(rescanLiveIfNeeded: Bool = false, showSuccessToast: Bool = false, checkAutoAnalyze: Bool = false) {
        Task {
            if rescanLiveIfNeeded { isSyncingWeChat = true }
            defer { isSyncingWeChat = false }
            do {
                let res = try await Task.detached(priority: .userInitiated) { () -> (chats: [ChatItem], warning: String?, headURLs: [String: String]) in
                    if rescanLiveIfNeeded || !Snapshot.exists {
                        _ = try? Snapshot.scanLive()
                    }
                    let listed = try ChatRepo.listChats()
                    let urls = ChatRepo.headImageURLsByMD5()
                    return (listed.chats, listed.warning, urls)
                }.value
                chats = res.chats
                loadWarning = res.warning
                selected = selected.intersection(Set(res.chats.map(\.id)))
                loadError = nil
                lastSyncedAt = Date()
                if showSuccessToast {
                    showToast("已同步 \(res.chats.filter { !$0.hidden }.count) 个微信会话", icon: "checkmark.circle.fill")
                }
                // 1A: Silently copy local WeChat HeadImg (incl. group 9-grid) + fallback URLs in background
                let priorityChats = (res.chats.filter { $0.watched && !$0.hidden } + res.chats.filter { !$0.hidden }.prefix(60))
                let md5s = Array(Set(priorityChats.map(\.chatMD5)))
                let urls = res.headURLs
                Task.detached(priority: .utility) {
                    let added = await WeChatAccess.syncAvatars(chatMD5s: md5s, headURLsByMD5: urls)
                    if added > 0 {
                        await MainActor.run {
                            self.avatarVersion += 1
                        }
                    }
                }
            } catch {
                let fallback = LocalStore.shared.loadCachedChats(accountID: Snapshot.currentAccountKey)
                if !fallback.isEmpty {
                    chats = fallback
                    loadError = nil
                } else {
                    chats = []
                    loadError = error.localizedDescription
                }
            }
            reloadDerivedData()
            if checkAutoAnalyze {
                triggerAutoAnalyzeIfNeeded()
            }
        }
    }

    // MARK: - App Launch / Foreground Auto Silent Update

    func triggerAutoAnalyzeIfNeeded() {
        let d = UserDefaults.standard
        guard d.bool(forKey: "autoAnalyzeOnLaunch") else { return }
        guard hasValidLLMConfig, !watchedChats.isEmpty, analysisJob == nil else { return }

        let intervalHours = max(1, d.object(forKey: "autoAnalyzeIntervalHours") as? Int ?? 12)
        let lastRun = d.double(forKey: "lastAutoAnalyzeTimestamp")
        let elapsed = Date().timeIntervalSince1970 - lastRun
        guard elapsed >= Double(intervalHours * 3600) else { return }

        // Only auto-run if there are new messages OR it has been >= 24h since last run
        guard !chatsWithNewMessages.isEmpty || elapsed >= 86_400 else { return }

        d.set(Date().timeIntervalSince1970, forKey: "lastAutoAnalyzeTimestamp")
        var opts = AnalysisOptions.fromDefaults()
        opts.range = .incremental
        startAnalysis(chats: watchedChats, options: opts, isAutomatic: true)
    }

    // MARK: - Non-Blocking Background Analysis Job (Book 2 Ch.7 Designing for Waiting)

    func startAnalysis(chats targetChats: [ChatItem], options: AnalysisOptions? = nil, isAutomatic: Bool = false) {
        guard !targetChats.isEmpty else {
            if !isAutomatic { showToast("请先勾选或设置重点关注群聊", icon: "star.slash") }
            return
        }
        guard hasValidLLMConfig else {
            if !isAutomatic {
                showToast("请先配置 AI 模型 API Key", icon: "key.fill", isError: true)
                showingSettings = true
            }
            return
        }
        if analysisJob != nil {
            if !isAutomatic { showToast("当前已有分析任务在进行中", icon: "hourglass") }
            return
        }

        let opts = options ?? AnalysisOptions.fromDefaults()
        let autoNotify = UserDefaults.standard.object(forKey: "autoNotifyTodos") as? Bool ?? true
        let notifyDone = UserDefaults.standard.object(forKey: "notifyWhenAutoAnalyzeDone") as? Bool ?? true

        lastRunReport = nil
        analysisJob = AnalysisJobState(
            targetCount: targetChats.count,
            completed: 0,
            total: max(1, targetChats.count),
            currentChatName: targetChats.first?.name ?? "",
            statusText: isAutomatic ? "自动静默更新重点关注中…" : "正在同步并读取聊天记录…",
            isPreparing: true
        )

        analysisTask = Task {
            do {
                let client = try DeepSeekClient.fromSettings()

                let estimate = try await Task.detached(priority: .userInitiated) { () throws -> PipelineEstimate in
                    if !Snapshot.exists {
                        _ = try? Snapshot.scanLive()
                    }
                    return try Pipelines.prepareUnified(chats: targetChats, options: opts, skipOCR: false) { msg in
                        Task { @MainActor in
                            self.analysisJob?.statusText = msg
                        }
                    }
                }.value

                if Task.isCancelled {
                    self.analysisJob = nil
                    self.showToast("已取消分析", icon: "stop.circle")
                    return
                }

                guard estimate.totalMessages > 0 else {
                    self.analysisJob = nil
                    if !isAutomatic {
                        self.showToast("「\(opts.effectiveWindowLabel)」没有新的可读消息", icon: "checkmark.circle")
                    }
                    return
                }

                self.analysisJob = AnalysisJobState(
                    targetCount: targetChats.count,
                    completed: 0,
                    total: max(1, estimate.activeChats),
                    currentChatName: estimate.perChat.first(where: { !$0.msgs.isEmpty })?.chat.name ?? "",
                    statusText: "已就绪 \(estimate.totalMessages) 条消息，开始 AI 提炼…",
                    isPreparing: false
                )

                let report = await Pipelines.runUnified(
                    estimate: estimate,
                    client: client,
                    autoNotifyTodos: autoNotify,
                    onStep: { completed, total, chatName, message in
                        Task { @MainActor in
                            self.analysisJob?.completed = completed
                            self.analysisJob?.total = max(1, total)
                            self.analysisJob?.currentChatName = chatName
                            self.analysisJob?.statusText = message
                        }
                    },
                    onProgress: { message in
                        Task { @MainActor in
                            self.analysisJob?.statusText = message
                        }
                    }
                )

                self.analysisJob = nil
                self.selected.removeAll()
                self.lastRunReport = report
                self.reloadDerivedData()
                self.reloadChats(rescanLiveIfNeeded: false)
                if isAutomatic {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastAutoAnalyzeTimestamp")
                }
                if notifyDone && (isAutomatic || report.createdSummaries > 0 || report.createdTodos > 0) {
                    await NotificationManager.sendAnalysisCompleteNotification(report: report)
                }

                if report.wasCancelled {
                    self.showToast("已停止，已完成的 \(report.processedChats) 个群已保存", icon: "stop.circle")
                } else if !report.errors.isEmpty && report.createdSummaries == 0 && report.createdTodos == 0 {
                    self.showToast(report.errors.first ?? "分析出现错误", icon: "exclamationmark.triangle.fill", isError: true)
                } else {
                    self.successHapticTick += 1
                    var summaryParts: [String] = []
                    if report.createdSummaries > 0 { summaryParts.append("日报 +\(report.createdSummaries)") }
                    if report.createdTodos > 0 { summaryParts.append("待办 +\(report.createdTodos)") }
                    if report.createdInspirations > 0 { summaryParts.append("灵感 +\(report.createdInspirations)") }
                    if report.skippedLowSignalChats > 0 { summaryParts.append("略过 \(report.skippedLowSignalChats) 闲聊群") }
                    let text = summaryParts.isEmpty ? "分析完成（无新增条目）" : "更新完成：" + summaryParts.joined(separator: " · ")
                    self.showToast(text, icon: "sparkles")
                }
            } catch {
                self.analysisJob = nil
                if !isAutomatic {
                    self.showToast("分析失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
                }
            }
        }
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
    }

    // MARK: - Chat Metadata Mutations

    func toggleWatched(_ chat: ChatItem) {
        let next = !chat.watched
        saveChatMeta(
            chatID: chat.id,
            customName: chat.isCustomNamed ? chat.name : nil,
            customCategory: chat.category.rawValue,
            customGroup: chat.customGroup,
            customPrompt: chat.customPrompt,
            reportMode: chat.reportMode,
            modelProfileID: chat.modelProfileID,
            watched: next,
            pinned: chat.pinned,
            hidden: chat.hidden
        )
        selectionHapticTick += 1
        showToast(next ? "已加入重点关注「\(chat.name)」" : "已取消关注「\(chat.name)」", icon: next ? "star.fill" : "star.slash")
    }

    func togglePinned(_ chat: ChatItem) {
        let next = !chat.pinned
        saveChatMeta(
            chatID: chat.id,
            customName: chat.isCustomNamed ? chat.name : nil,
            customCategory: chat.category.rawValue,
            customGroup: chat.customGroup,
            customPrompt: chat.customPrompt,
            reportMode: chat.reportMode,
            modelProfileID: chat.modelProfileID,
            watched: chat.watched,
            pinned: next,
            hidden: chat.hidden
        )
        selectionHapticTick += 1
        showToast(next ? "已置顶「\(chat.name)」" : "已取消置顶", icon: next ? "pin.fill" : "pin.slash")
    }

    func quickRename(chat: ChatItem, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let custom = (trimmed.isEmpty || trimmed == chat.resolvedName) ? nil : trimmed
        let newCat: ChatCategory = (custom != nil && chat.category == .unrecognized)
            ? (chat.isGroup ? .group : .direct)
            : chat.category
        saveChatMeta(
            chatID: chat.id,
            customName: custom,
            customCategory: newCat.rawValue,
            customGroup: chat.customGroup,
            customPrompt: chat.customPrompt,
            reportMode: chat.reportMode,
            modelProfileID: chat.modelProfileID,
            watched: chat.watched,
            pinned: chat.pinned,
            hidden: chat.hidden
        )
    }

    func saveChatMeta(chatID: String,
                      customName: String?,
                      customCategory: String?,
                      customGroup: String? = nil,
                      customPrompt: String? = nil,
                      reportMode: String? = nil,
                      modelProfileID: String? = nil,
                      watched: Bool,
                      pinned: Bool,
                      hidden: Bool) {
        let cleanedCustom = customName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let cleanedGroup = customGroup?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let cleanedPrompt = customPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let cleanedMode = reportMode?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let cleanedProfile = modelProfileID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let meta = ChatMeta(
            chatID: chatID,
            customName: cleanedCustom,
            customCategory: customCategory,
            customGroup: cleanedGroup,
            customPrompt: cleanedPrompt,
            reportMode: cleanedMode,
            modelProfileID: cleanedProfile,
            watched: watched,
            pinned: pinned,
            hidden: hidden,
            updatedAt: Date()
        )
        try? LocalStore.shared.saveChatMeta(meta)

        if let idx = chats.firstIndex(where: { $0.id == chatID }) {
            var item = chats[idx]
            let finalName = cleanedCustom ?? item.resolvedName
            item.name = finalName
            if let customCategory, let cat = ChatCategory(rawValue: customCategory) {
                item.category = cat
            }
            item.customGroup = cleanedGroup
            item.customPrompt = cleanedPrompt
            item.reportMode = cleanedMode
            item.modelProfileID = cleanedProfile
            item.watched = watched
            item.pinned = pinned
            item.hidden = hidden
            chats[idx] = item
            chats = ChatRepo.sortChats(chats)
            LocalStore.shared.saveCachedChats(chats, accountID: Snapshot.currentAccountKey)
            LocalStore.shared.updateChatDisplayNameEverywhere(chatID: chatID, displayName: finalName)
            reloadDerivedData()
        } else {
            reloadChats()
        }
    }

    // MARK: - Todos with Undo & Reminder Restoration (Book 1 Ch.5)

    func toggleTodo(_ item: TodoItem) {
        let previous = item
        var updated = item
        updated.status = (item.status == .open) ? .done : .open
        updated.isReviewed = true
        if updated.status == .done {
            NotificationManager.cancelReminder(notificationID: updated.notificationID)
            updated.notificationID = nil
            updated.remindAt = nil
        }
        try? LocalStore.shared.upsertTodo(updated)
        reloadDerivedData()

        if updated.status == .done {
            successHapticTick += 1
            showToast(
                "已完成「\(item.title)」",
                icon: "checkmark.circle.fill",
                undoTitle: "撤销",
                onUndo: { [weak self] in
                    self?.restoreTodo(previous)
                }
            )
        } else {
            selectionHapticTick += 1
            showToast("已重新打开「\(item.title)」", icon: "arrow.uturn.backward.circle")
        }
    }

    private func restoreTodo(_ original: TodoItem) {
        Task {
            var restored = original
            if let rem = original.remindAt, rem > Date(), original.status == .open {
                let nid = await NotificationManager.scheduleReminder(for: restored, at: rem)
                restored.notificationID = nid
            }
            try? LocalStore.shared.upsertTodo(restored)
            self.reloadDerivedData()
        }
    }

    func updateTodo(_ item: TodoItem) {
        var copy = item
        copy.isReviewed = true
        try? LocalStore.shared.upsertTodo(copy)
        reloadDerivedData()
    }

    func scheduleQuickReminder(for item: TodoItem, at date: Date) {
        Task {
            var updated = item
            updated.isReviewed = true
            NotificationManager.cancelReminder(notificationID: updated.notificationID)
            let nid = await NotificationManager.scheduleReminder(for: updated, at: date)
            updated.remindAt = date
            updated.notificationID = nid
            try? LocalStore.shared.upsertTodo(updated)
            self.reloadDerivedData()
            self.successHapticTick += 1
            let f = DateFormatter()
            f.dateFormat = "MM/dd HH:mm"
            self.showToast("已设提醒：\(f.string(from: date))", icon: "bell.fill")
        }
    }

    func confirmTodo(_ item: TodoItem) {
        try? LocalStore.shared.markTodoReviewed(id: item.id)
        reloadDerivedData()
        selectionHapticTick += 1
    }

    func confirmAllUnreviewedTodos() {
        let count = unreviewedOpenTodos.count
        try? LocalStore.shared.markAllTodosReviewed()
        reloadDerivedData()
        successHapticTick += 1
        if count > 0 {
            showToast("已确认收入 \(count) 条待办", icon: "checkmark.circle.fill")
        }
    }

    func deleteTodo(_ item: TodoItem) {
        let backup = item
        NotificationManager.cancelReminder(notificationID: item.notificationID)
        try? LocalStore.shared.deleteTodo(id: item.id)
        reloadDerivedData()
        showToast(
            "已删除待办「\(item.title)」",
            icon: "trash",
            undoTitle: "撤销",
            onUndo: { [weak self] in
                self?.restoreTodo(backup)
            }
        )
    }

    // MARK: - Inspirations with Undo

    func toggleInspirationStar(_ card: InspirationCard) {
        var updated = card
        updated.starred.toggle()
        try? LocalStore.shared.upsertInspiration(updated)
        reloadDerivedData()
        selectionHapticTick += 1
    }

    func saveInspiration(_ card: InspirationCard, silent: Bool = false) {
        try? LocalStore.shared.upsertInspiration(card)
        reloadDerivedData()
        if !silent {
            successHapticTick += 1
            showToast("已存入灵感本", icon: "lightbulb.fill")
        }
    }

    func deleteInspiration(_ card: InspirationCard) {
        let backup = card
        try? LocalStore.shared.deleteInspiration(id: card.id)
        reloadDerivedData()
        showToast(
            "已删除灵感「\(card.title)」",
            icon: "trash",
            undoTitle: "撤销",
            onUndo: { [weak self] in
                try? LocalStore.shared.upsertInspiration(backup)
                self?.reloadDerivedData()
            }
        )
    }

    // MARK: - Summaries with Undo

    func deleteSummary(_ record: SummaryRecord) {
        let backup = record
        try? LocalStore.shared.deleteSummary(id: record.id)
        reloadDerivedData()
        showToast(
            "已删除「\(record.chatName)」日报",
            icon: "trash",
            undoTitle: "撤销",
            onUndo: { [weak self] in
                try? LocalStore.shared.insertSummary(backup)
                self?.reloadDerivedData()
            }
        )
    }

    // MARK: - Q&A Sessions Persistence

    func saveQASession(_ session: PersistedQASession) {
        LocalStore.shared.upsertQASession(session)
        qaSessions = LocalStore.shared.listQASessions()
    }

    func deleteQASession(id: String) {
        LocalStore.shared.deleteQASession(id: id)
        qaSessions = LocalStore.shared.listQASessions()
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
