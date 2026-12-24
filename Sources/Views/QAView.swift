import SwiftUI


/// First-class top-level tab for global / watched / single-chat AI Q&A.
struct QATabView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()
                QAPanelView(
                    scope: .global,
                    allowScopeSwitching: true,
                    onSaveInspiration: { model.saveInspiration($0) }
                )
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .navigationTitle("问答")
            .settingsToolbarButton()
        }
    }
}

struct QAMessage: Identifiable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
    var citations: [QACitation] = []
    var suggestedTitle: String?
    var originChatName: String?
    var scopeLabel: String?
}

/// Minimalist WeChat × Fomo Q&A interface with interactive scope switching (All / Watched / Single Chat),
/// live local-index visibility, multi-turn memory, starter prompts, and expandable original-quote citations.
struct QAPanelView: View {
    let initialScope: QAScope
    var allowScopeSwitching: Bool = true
    let onSaveInspiration: (InspirationCard) -> Void

    @EnvironmentObject var model: AppModel

    enum ScopeMode: String, CaseIterable, Identifiable {
        case global = "全部会话"
        case watched = "重点关注"
        case single = "单个会话"
        var id: String { rawValue }
    }

    @State private var scopeMode: ScopeMode = .global
    @State private var pickedChat: ChatItem?
    @State private var showingChatPicker = false

    @State private var messages: [QAMessage] = []
    @State private var input = ""
    @State private var asking = false
    @State private var errorText: String?
    @State private var lastQuestion: String?
    @State private var savedCardIDs: Set<UUID> = []
    @State private var copiedID: UUID?
    @State private var expandedCitations: Set<UUID> = []

    init(scope: QAScope, allowScopeSwitching: Bool = true, onSaveInspiration: @escaping (InspirationCard) -> Void) {
        self.initialScope = scope
        self.allowScopeSwitching = allowScopeSwitching
        self.onSaveInspiration = onSaveInspiration
        switch scope {
        case .global:
            _scopeMode = State(initialValue: .global)
            _pickedChat = State(initialValue: nil)
        case .watched:
            _scopeMode = State(initialValue: .watched)
            _pickedChat = State(initialValue: nil)
        case .chat(let c):
            _scopeMode = State(initialValue: .single)
            _pickedChat = State(initialValue: c)
        }
    }

    private var activeScope: QAScope {
        if !allowScopeSwitching { return initialScope }
        switch scopeMode {
        case .global:
            return .global
        case .watched:
            return .watched(model.watchedChats)
        case .single:
            if let c = pickedChat { return .chat(c) }
            if let first = preferredChats.first { return .chat(first) }
            return .global
        }
    }

    private var preferredChats: [ChatItem] {
        let summaryIDs = Set(model.summaries.map(\.chatID))
        return model.chats
            .filter { !$0.hidden }
            .sorted { a, b in
                let aHas = (a.cachedMessageCount > 0 || summaryIDs.contains(a.id))
                let bHas = (b.cachedMessageCount > 0 || summaryIDs.contains(b.id))
                if aHas != bHas { return aHas && !bHas }
                if a.watched != b.watched { return a.watched && !b.watched }
                return (a.lastMessageTime?.timeIntervalSince1970 ?? 0) > (b.lastMessageTime?.timeIntervalSince1970 ?? 0)
            }
    }

    private var stats: QAScopeStats {
        QAEngine.scopeStats(scope: activeScope)
    }

    private var starterPrompts: [String] {
        switch activeScope {
        case .chat:
            return [
                "这个群最近讨论最多的话题和结论是什么？",
                "群里最近分享过哪些工具、教程或链接？",
                "有没有提到需要跟进的事项或风险提醒？"
            ]
        case .watched, .global:
            return [
                "最近大家讨论最多的话题是什么？",
                "最近群里推荐过哪些好用的工具或链接？",
                "帮我汇总一下最近提到的重要结论和待办"
            ]
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            scopeHeader
                .padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if messages.isEmpty {
                            emptyWelcomeView
                        } else {
                            ForEach(messages) { msg in
                                messageRow(msg).id(msg.id)
                            }
                        }

                        if asking {
                            HStack(spacing: 9) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在检索「\(activeScope.displayLabel)」并请求 \(LLMConfigStore.activeProfile.name)…")
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(WQTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
                            .id("thinking")
                        }

                        if let errorText {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(errorText)
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.danger)
                                if let q = lastQuestion, !asking {
                                    Button("重试上一问") {
                                        Task { await ask(preset: q) }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(WQTheme.brand)
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(WQTheme.danger.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(.vertical, 6)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last {
                        withAnimation(.snappy) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .onChange(of: asking) { _, isAsking in
                    if isAsking {
                        withAnimation(.snappy) { proxy.scrollTo("thinking", anchor: .bottom) }
                    }
                }
            }

            composerBar
        }
        .sensoryFeedback(.success, trigger: savedCardIDs.count)
        .sheet(isPresented: $showingChatPicker) {
            QAChatPickerSheet(chats: preferredChats, selectedID: pickedChat?.id) { chosen in
                pickedChat = chosen
                scopeMode = .single
            }
        }
    }

    // MARK: - Clear Scope & Data Coverage Header

    private var scopeHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            if allowScopeSwitching {
                HStack(spacing: 6) {
                    ForEach(ScopeMode.allCases) { m in
                        let active = (scopeMode == m)
                        Button {
                            if m == .single {
                                if pickedChat == nil { showingChatPicker = true }
                                scopeMode = .single
                            } else {
                                scopeMode = m
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if m == .single, let c = pickedChat, active {
                                    Text(c.name)
                                        .lineLimit(1)
                                } else {
                                    Text(m.rawValue)
                                }
                                if m == .single {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                            }
                            .font(.caption.weight(active ? .semibold : .regular))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(active ? WQTheme.accent.opacity(0.14) : WQTheme.cardBackground)
                            .foregroundStyle(active ? WQTheme.accent : WQTheme.textSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(active ? WQTheme.accent.opacity(0.35) : WQTheme.hairline, lineWidth: 0.6)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    if scopeMode == .single && pickedChat != nil {
                        Button {
                            showingChatPicker = true
                        } label: {
                            Text("换群")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(WQTheme.accent)
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    if !messages.isEmpty {
                        Button("新对话") {
                            withAnimation {
                                messages.removeAll()
                                errorText = nil
        lastQuestion = nil
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(WQTheme.textSecondary)
                        .buttonStyle(.plain)
                    }
                }
            }

            // Transparent local index coverage line
            HStack(spacing: 6) {
                Circle()
                    .fill(stats.cachedMessages + stats.summaries > 0 ? WQTheme.accent : WQTheme.amber)
                    .frame(width: 6, height: 6)
                Text("当前范围：\(activeScope.displayLabel) · \(stats.cachedMessages) 条缓存 · \(stats.summaries) 篇日报")
                    .font(.caption2)
                    .foregroundStyle(WQTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                if !allowScopeSwitching && !messages.isEmpty {
                    Button("清空") {
                        withAnimation { messages.removeAll(); errorText = nil }
                    }
                    .font(.caption2)
                    .foregroundStyle(WQTheme.textSecondary)
                }
            }
        }
    }

    // MARK: - Empty Welcome & Starter Prompts

    private var emptyWelcomeView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("问「\(activeScope.displayLabel)」")
                    .font(.system(size: 18, weight: .bold))
                Text("只根据已缓存的聊天原文、群日报与灵感笔记回答，不编造外部信息；支持连续追问。")
                    .font(.caption)
                    .foregroundStyle(WQTheme.textSecondary)
                    .lineSpacing(3)
            }
            .padding(.top, 8)
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                ForEach(Array(starterPrompts.enumerated()), id: \.offset) { idx, prompt in
                    Button {
                        Task { await ask(preset: prompt) }
                    } label: {
                        HStack(spacing: 10) {
                            Text(prompt)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(WQTheme.accent)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if idx < starterPrompts.count - 1 {
                        HairlineDivider(leadingInset: 14)
                    }
                }
            }
            .background(WQTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
        }
    }

    // MARK: - Message Bubbles

    @ViewBuilder
    private func messageRow(_ msg: QAMessage) -> some View {
        switch msg.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(msg.text)
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(WQTheme.accent)
                    .foregroundStyle(WQTheme.onAccent)
                    .clipShape(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 16,
                            bottomLeadingRadius: 16,
                            bottomTrailingRadius: 4,
                            topTrailingRadius: 16,
                            style: .continuous
                        )
                    )
            }

        case .assistant:
            VStack(alignment: .leading, spacing: 10) {
                if let label = msg.scopeLabel {
                    Text(label)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(WQTheme.accent)
                }

                MarkdownBlocksView(markdown: msg.text)

                if !msg.citations.isEmpty {
                    let isOpen = expandedCitations.contains(msg.id)
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            withAnimation(.snappy(duration: 0.18)) {
                                if isOpen { expandedCitations.remove(msg.id) }
                                else { expandedCitations.insert(msg.id) }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "doc.text.magnifyingglass")
                                    .font(.caption2)
                                Text("参考来源 (\(msg.citations.count))")
                                    .font(.caption2.weight(.medium))
                                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 11))
                            }
                            .foregroundStyle(WQTheme.textSecondary)
                        }
                        .buttonStyle(.plain)

                        if isOpen {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(msg.citations) { c in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(c.chatName) · \(c.sender)")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(c.quote)
                                            .font(.caption2)
                                            .foregroundStyle(WQTheme.textSecondary)
                                            .lineLimit(2)
                                    }
                                    .padding(9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(WQTheme.surfaceMuted)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                    }
                }

                HairlineDivider()

                HStack(spacing: 16) {
                    Button {
                        UIPasteboard.general.string = msg.text
                        copiedID = msg.id
                    } label: {
                        Label(copiedID == msg.id ? "已复制" : "复制",
                              systemImage: copiedID == msg.id ? "checkmark" : "doc.on.doc")
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(WQTheme.textSecondary)

                    let saved = savedCardIDs.contains(msg.id)
                    let title = (msg.suggestedTitle?.isEmpty == false)
                        ? msg.suggestedTitle!
                        : String(msg.text.prefix(18)).replacingOccurrences(of: "\n", with: " ")
                    Button {
                        saveAsInspiration(msg, title: title)
                    } label: {
                        Label(saved ? "已存为灵感" : "存为灵感",
                              systemImage: saved ? "checkmark.circle.fill" : "plus.circle")
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(saved ? WQTheme.textSecondary : WQTheme.accent)
                    .disabled(saved)

                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .rexCard(padding: 15, cornerRadius: 16)
        }
    }

    // MARK: - Clean Bottom Composer

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("向「\(activeScope.displayLabel)」提问…", text: $input, axis: .vertical)
                .font(.subheadline)
                .lineLimit(1...4)
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(WQTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.8))

            Button {
                Task { await ask(preset: nil) }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.subheadline.weight(.bold))
                    .frame(width: 38, height: 38)
                    .background(canAsk ? WQTheme.accent : WQTheme.surfaceMuted)
                    .foregroundStyle(canAsk ? WQTheme.onAccent : WQTheme.textSecondary)
                    .clipShape(Circle())
            }
            .disabled(!canAsk)
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var canAsk: Bool {
        !asking && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func ask(preset: String?) async {
        let question = (preset ?? input).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !asking else { return }
        if preset == nil { input = "" }
        errorText = nil
            lastQuestion = question
        let priorHistory: [(role: String, content: String)] = messages.suffix(6).map {
            ($0.role == .user ? "user" : "assistant", $0.text)
        }
        let currentScope = activeScope
        messages.append(QAMessage(role: .user, text: question))
        asking = true
        defer { asking = false }

        do {
            let client = try DeepSeekClient.fromSettings()
            let answer = try await QAEngine.ask(
                question: question,
                scope: currentScope,
                chats: model.chats,
                history: priorHistory,
                client: client
            )
            let originName: String?
            if case .chat(let chat) = currentScope {
                originName = chat.name
            } else {
                originName = answer.citations.first?.chatName
            }
            messages.append(QAMessage(
                role: .assistant,
                text: answer.text,
                citations: answer.citations,
                suggestedTitle: answer.suggestedTitle,
                originChatName: originName,
                scopeLabel: currentScope.displayLabel
            ))
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func saveAsInspiration(_ msg: QAMessage, title: String) {
        let card = InspirationCard(
            id: UUID().uuidString,
            chatID: activeScope.chatID ?? "qa",
            chatName: msg.originChatName ?? activeScope.displayLabel,
            title: title,
            content: msg.text,
            category: "AI 问答",
            tags: ["AI问答"],
            sourceURL: nil,
            sourceSender: "AI 问答",
            sourceQuote: msg.citations.first?.quote ?? "",
            starred: false,
            msgTime: Date(),
            createdAt: Date()
        )
        onSaveInspiration(card)
        savedCardIDs.insert(msg.id)
    }
}

// MARK: - Single Chat Picker for Q&A Scope

private struct QAChatPickerSheet: View {
    let chats: [ChatItem]
    let selectedID: String?
    let onPick: (ChatItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [ChatItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return chats }
        return chats.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.customGroup?.localizedCaseInsensitiveContains(q) ?? false) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { chat in
                    Button {
                        onPick(chat)
                        dismiss()
                    } label: {
                        HStack(spacing: 11) {
                            ChatAvatarView(name: chat.name, category: chat.category, isGroup: chat.isGroup, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chat.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(chat.cachedMessageCount > 0 ? "已缓存 \(chat.cachedMessageCount) 条" : "尚未缓存（可先在会话页打开或分析）")
                                    .font(.caption2)
                                    .foregroundStyle(chat.cachedMessageCount > 0 ? WQTheme.accent : WQTheme.textSecondary)
                            }
                            Spacer()
                            if chat.id == selectedID {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(WQTheme.accent)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索群名或联系人")
            .navigationTitle("选择提问范围")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
