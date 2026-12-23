import Foundation
import WeChatData
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var activeTab: Int = 0
    @Published var chats: [ChatItem] = []
    @Published var selected: Set<String> = []
    @Published var loadError: String?
    @Published var loadWarning: String?
    @Published var isSyncingWeChat = false

    @Published var todos: [TodoItem] = []
    @Published var inspirations: [InspirationCard] = []
    @Published var summaries: [SummaryRecord] = []

    var selectedChats: [ChatItem] {
        chats.filter { selected.contains($0.id) }
    }

    var watchedChats: [ChatItem] {
        chats.filter { $0.watched && !$0.hidden }
    }

    var openTodoCount: Int {
        todos.filter { $0.status == .open }.count
    }

    func reloadDerivedData() {
        todos = LocalStore.shared.listTodos()
        inspirations = LocalStore.shared.listInspirations()
        summaries = LocalStore.shared.listSummaries()
    }

    func loadCachedChatsImmediately() {
        let cached = LocalStore.shared.loadCachedChats(accountID: Snapshot.currentAccountKey)
        if !cached.isEmpty && chats.isEmpty {
            chats = cached
        }
        reloadDerivedData()
    }

    func reloadChats(rescanLiveIfNeeded: Bool = false) {
        Task {
            if rescanLiveIfNeeded { isSyncingWeChat = true }
            defer { isSyncingWeChat = false }
            do {
                let res = try await Task.detached(priority: .userInitiated) { () -> (chats: [ChatItem], warning: String?) in
                    if rescanLiveIfNeeded || !Snapshot.exists {
                        try? Snapshot.scanLive()
                    }
                    return try ChatRepo.listChats()
                }.value
                chats = res.chats
                loadWarning = res.warning
                selected = selected.intersection(Set(res.chats.map(\.id)))
                loadError = nil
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
        }
    }

    /// Instant in-memory + SQLite update without re-scanning 1,100+ SQLite tables.
    func toggleWatched(_ chat: ChatItem) {
        saveChatMeta(
            chatID: chat.id,
            customName: chat.isCustomNamed ? chat.name : nil,
            customCategory: chat.category.rawValue,
            customGroup: chat.customGroup,
            customPrompt: chat.customPrompt,
            reportMode: chat.reportMode,
            modelProfileID: chat.modelProfileID,
            watched: !chat.watched,
            pinned: chat.pinned,
            hidden: chat.hidden
        )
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

    func toggleTodo(_ item: TodoItem) {
        var updated = item
        updated.status = (item.status == .open) ? .done : .open
        if updated.status == .done {
            NotificationManager.cancelReminder(notificationID: updated.notificationID)
            updated.notificationID = nil
            updated.remindAt = nil
        }
        try? LocalStore.shared.upsertTodo(updated)
        reloadDerivedData()
    }

    func updateTodo(_ item: TodoItem) {
        try? LocalStore.shared.upsertTodo(item)
        reloadDerivedData()
    }

    func deleteTodo(_ item: TodoItem) {
        NotificationManager.cancelReminder(notificationID: item.notificationID)
        try? LocalStore.shared.deleteTodo(id: item.id)
        reloadDerivedData()
    }

    func toggleInspirationStar(_ card: InspirationCard) {
        var updated = card
        updated.starred.toggle()
        try? LocalStore.shared.upsertInspiration(updated)
        reloadDerivedData()
    }

    func saveInspiration(_ card: InspirationCard) {
        try? LocalStore.shared.upsertInspiration(card)
        reloadDerivedData()
    }

    func deleteInspiration(_ card: InspirationCard) {
        try? LocalStore.shared.deleteInspiration(id: card.id)
        reloadDerivedData()
    }

    func deleteSummary(_ record: SummaryRecord) {
        try? LocalStore.shared.deleteSummary(id: record.id)
        reloadDerivedData()
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
