import SwiftUI

// MARK: - Tab 2: 问答 (First-Class Standalone AI Q&A Tab with Persistent Sessions)

struct QATabView: View {
    @EnvironmentObject var model: AppModel
    @State private var activeSessionID: String = UUID().uuidString
    @State private var showingHistory = false
    @State private var panelResetToken = UUID()
    @State private var initialScope: QAScope = .global
    @State private var initialMessages: [PersistedQAMessage] = []

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                QAPanelView(
                    sessionID: activeSessionID,
                    scope: initialScope,
                    initialMessages: initialMessages,
                    allowScopeSwitching: true,
                    onSaveInspiration: { model.saveInspiration($0) },
                    onSessionUpdated: { session in
                        model.saveQASession(session)
                    }
                )
                .id(panelResetToken)
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .navigationTitle("问答")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingHistory = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                            if !model.qaSessions.isEmpty {
                                Text("\(model.qaSessions.count)")
                                    .font(.caption.monospacedDigit())
                            }
                        }
                    }
                    .accessibilityLabel("历史问答")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        startNewSession(scope: .global)
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("新对话")

                    SettingsGearButton()
                }
            }
            .sheet(isPresented: $showingHistory) {
                QAHistorySheet(
                    sessions: model.qaSessions,
                    activeID: activeSessionID,
                    onSelect: { session in
                        loadSession(session)
                    },
                    onDelete: { session in
                        model.deleteQASession(id: session.id)
                        if session.id == activeSessionID {
                            startNewSession(scope: .global)
                        }
                    },
                    onNew: {
                        startNewSession(scope: .global)
                    }
                )
            }
        }
        .onAppear {
            model.reloadDerivedData()
            if let pending = model.pendingQAChat {
                model.pendingQAChat = nil
                startNewSession(scope: .chat(pending))
            } else if initialMessages.isEmpty, let latest = model.qaSessions.first {
                loadSession(latest)
            }
        }
        .onChange(of: model.pendingQAChat) { _, chat in
            guard let chat else { return }
            model.pendingQAChat = nil
            startNewSession(scope: .chat(chat))
        }
    }

    private func startNewSession(scope: QAScope) {
        activeSessionID = UUID().uuidString
        initialScope = scope
        initialMessages = []
        panelResetToken = UUID()
    }

    private func loadSession(_ session: PersistedQASession) {
        activeSessionID = session.id
        initialMessages = session.messages
        if session.scopeKind == "single", let cid = session.chatID,
           let chat = model.chats.first(where: { $0.id == cid }) {
            initialScope = .chat(chat)
        } else if session.scopeKind == "watched" {
            initialScope = .watched(model.watchedChats)
        } else {
            initialScope = .global
        }
        panelResetToken = UUID()
    }
}

// MARK: - Q&A History Drawer Sheet

private struct QAHistorySheet: View {
    let sessions: [PersistedQASession]
    let activeID: String
    let onSelect: (PersistedQASession) -> Void
    let onDelete: (PersistedQASession) -> Void
    let onNew: () -> Void

    @Environment(\.dismiss) private var dismiss

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            List {
                if sessions.isEmpty {
                    Text("还没有保存的问答记录")
                        .font(.subheadline)
                        .foregroundStyle(WQTheme.textSecondary)
                } else {
                    ForEach(sessions) { session in
                        Button {
                            onSelect(session)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(session.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(session.chatName ?? (session.scopeKind == "watched" ? "重点关注" : "全部群聊")) · \(session.messages.count) 条对话 · \(Self.fmt.string(from: session.updatedAt))")
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if session.id == activeID {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(WQTheme.accent)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("删除", role: .destructive) {
                                onDelete(session)
                            }
                        }
                    }
                }
            }
            .navigationTitle("历史问答")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("新对话") {
                        onNew()
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Reusable Q&A Panel (Used in QATabView and ChatDetailView)

struct QAPanelView: View {
    let sessionID: String
    let initialScope: QAScope
    var allowScopeSwitching: Bool = true
    let onSaveInspiration: (InspirationCard) -> Void
    var onSessionUpdated: ((PersistedQASession) -> Void)? = nil

    @EnvironmentObject var model: AppModel

    enum ScopeMode: String, CaseIterable, Identifiable {
        case global = "全部群聊"
        case watched = "重点关注"
        case single = "单个群聊"
        var id: String { rawValue }
    }

    @State private var scopeMode: ScopeMode = .global
    @State private var pickedChat: ChatItem?
    @State private var showingChatPicker = false

    @State private var messages: [PersistedQAMessage] = []
    @State private var input = ""
    @State private var asking = false
    @State private var stageText = "正在检索相关记录…"
    @State private var errorText: String?
    @State private var savedCardIDs: Set<UUID> = []
    @State private var activeCitation: QACitation?

    init(sessionID: String = UUID().uuidString,
         scope: QAScope,
         initialMessages: [PersistedQAMessage] = [],
         allowScopeSwitching: Bool = true,
         onSaveInspiration: @escaping (InspirationCard) -> Void,
         onSessionUpdated: ((PersistedQASession) -> Void)? = nil) {
        self.sessionID = sessionID
        self.initialScope = scope
        self.allowScopeSwitching = allowScopeSwitching
        self.onSaveInspiration = onSaveInspiration
        self.onSessionUpdated = onSessionUpdated
        _messages = State(initialValue: initialMessages)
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
                if a.watched != b.watched { return a.watched && !b.watched }
                let aHas = (a.cachedMessageCount > 0 || summaryIDs.contains(a.id))
                let bHas = (b.cachedMessageCount > 0 || summaryIDs.contains(b.id))
                if aHas != bHas { return aHas && !bHas }
                return (a.lastMessageTime?.timeIntervalSince1970 ?? 0) > (b.lastMessageTime?.timeIntervalSince1970 ?? 0)
            }
    }

    private var stats: QAScopeStats {
        QAEngine.scopeStats(scope: activeScope)
    }

    private var humanCoverageHint: String {
        if stats.cachedMessages > 0 || stats.summaries > 0 {
            return "基于「\(activeScope.displayLabel)」本地记录与 \(stats.summaries) 篇日报"
        }
        return "提问时将自动读取「\(activeScope.displayLabel)」近 30 天记录"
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
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(WQTheme.accent)
                                Text(stageText)
                                    .font(.system(size: 13))
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(WQTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
                            .id("thinking")
                        }

                        if let errorText {
                            Text(errorText)
                                .font(.caption)
                                .foregroundStyle(WQTheme.coral)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(WQTheme.coral.opacity(0.08))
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
        .sheet(isPresented: $showingChatPicker) {
            QAChatPickerSheet(chats: preferredChats, selectedID: pickedChat?.id) { chosen in
                pickedChat = chosen
                scopeMode = .single
            }
        }
        .sheet(item: $activeCitation) { citation in
            ChatContextModalSheet(
                chatID: citation.chatID,
                chatName: citation.chatName,
                highlightQuote: citation.quote,
                aroundTime: citation.time
            )
        }
    }

    // MARK: - Scope & Human-Friendly Coverage Header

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
                                        .font(.system(size: 9, weight: .semibold))
                                }
                            }
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6.5)
                            .background(active ? WQTheme.accent.opacity(0.14) : WQTheme.cardBackground)
                            .foregroundStyle(active ? WQTheme.accent : WQTheme.textSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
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
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(WQTheme.accent)
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()
                }
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(WQTheme.accent)
                    .frame(width: 6, height: 6)
                Text(humanCoverageHint)
                    .font(WQFont.micro)
                    .foregroundStyle(WQTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                if !allowScopeSwitching && !messages.isEmpty {
                    Button("清空") {
                        withAnimation { messages.removeAll(); errorText = nil }
                    }
                    .font(.caption)
                    .foregroundStyle(WQTheme.textSecondary)
                }
            }
        }
    }

    // MARK: - Empty Welcome & Starter Prompts

    private var emptyWelcomeView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("问「\(activeScope.displayLabel)」")
                    .font(.system(size: 20, weight: .bold))
                Text("只依据你的真实微信聊天记录、群日报与灵感笔记回答，每条结论都可点击溯源原话。")
                    .font(.system(size: 13.5))
                    .foregroundStyle(WQTheme.textSecondary)
                    .lineSpacing(3.5)
            }
            .padding(.top, 10)
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                ForEach(Array(starterPrompts.enumerated()), id: \.offset) { idx, prompt in
                    Button {
                        Task { await ask(preset: prompt) }
                    } label: {
                        HStack(spacing: 10) {
                            Text(prompt)
                                .font(WQFont.body)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(WQTheme.accent)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if idx < starterPrompts.count - 1 {
                        HairlineDivider(leadingInset: 14)
                    }
                }
            }
            .background(WQTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
        }
    }

    // MARK: - Message Bubbles with Clickable Traceable Citations (Book 4 Rule #3)

    @ViewBuilder
    private func messageRow(_ msg: PersistedQAMessage) -> some View {
        switch msg.role {
        case .user:
            HStack {
                Spacer(minLength: 44)
                Text(msg.text)
                    .font(WQFont.body)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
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
            VStack(alignment: .leading, spacing: 11) {
                if let label = msg.scopeLabel {
                    Text(label)
                        .font(WQFont.meta)
                        .foregroundStyle(WQTheme.accent)
                }

                MarkdownBlocksView(markdown: msg.text)

                // Horizontal Clickable Citation Chips -> Open Original Context!
                if !msg.citations.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("点击溯源原话（\(msg.citations.count)）")
                            .font(WQFont.micro)
                            .foregroundStyle(WQTheme.textSecondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(Array(msg.citations.enumerated()), id: \.element.id) { idx, c in
                                    Button {
                                        activeCitation = c
                                    } label: {
                                        HStack(spacing: 5) {
                                            Text("\(idx + 1)")
                                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                                .foregroundStyle(WQTheme.accent)
                                                .frame(width: 17, height: 17)
                                                .background(WQTheme.accent.opacity(0.14))
                                                .clipShape(Circle())
                                            Text("\(c.sender) · \(c.chatName)")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(WQTheme.surfaceMuted)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                HairlineDivider()

                HStack(spacing: 18) {
                    Button {
                        UIPasteboard.general.string = msg.text
                        model.showToast("已复制回答内容", icon: "doc.on.doc")
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.system(size: 12.5, weight: .medium))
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
                            .font(.system(size: 12.5, weight: .medium))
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
                .font(WQFont.body)
                .lineLimit(1...4)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(WQTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.8))

            Button {
                Task { await ask(preset: nil) }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 40, height: 40)
                    .background(canAsk ? WQTheme.accent : WQTheme.surfaceMuted)
                    .foregroundStyle(canAsk ? WQTheme.onAccent : WQTheme.textSecondary)
                    .clipShape(Circle())
            }
            .disabled(!canAsk)
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var canAsk: Bool {
        !asking && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func ask(preset: String?) async {
        let question = (preset ?? input).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !asking else { return }
        if !model.hasValidLLMConfig {
            model.showToast("请先配置 AI 模型 API Key", icon: "key.fill", isError: true)
            model.openSettings()
            return
        }
        if preset == nil { input = "" }
        errorText = nil

        let priorHistory: [(role: String, content: String)] = messages.suffix(6).map {
            ($0.role == .user ? "user" : "assistant", $0.text)
        }
        let currentScope = activeScope
        messages.append(PersistedQAMessage(role: .user, text: question))
        persistSession(scope: currentScope)
        asking = true
        stageText = "正在检索「\(currentScope.displayLabel)」…"
        defer { asking = false }

        do {
            let client = try DeepSeekClient.fromSettings()
            let answer = try await QAEngine.ask(
                question: question,
                scope: currentScope,
                chats: model.chats,
                history: priorHistory,
                client: client,
                onStage: { stage in
                    Task { @MainActor in
                        self.stageText = stage
                    }
                }
            )
            let originName: String?
            if case .chat(let chat) = currentScope {
                originName = chat.name
            } else {
                originName = answer.citations.first?.chatName
            }
            messages.append(PersistedQAMessage(
                role: .assistant,
                text: answer.text,
                citations: answer.citations,
                suggestedTitle: answer.suggestedTitle,
                originChatName: originName,
                scopeLabel: currentScope.displayLabel
            ))
            persistSession(scope: currentScope)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func persistSession(scope: QAScope) {
        guard let firstUser = messages.first(where: { $0.role == .user }) else { return }
        let title = String(firstUser.text.prefix(24))
        let chatName: String?
        if case .chat(let c) = scope {
            chatName = c.name
        } else {
            chatName = nil
        }
        let session = PersistedQASession(
            id: sessionID,
            title: title,
            scopeKind: scope.scopeKind,
            chatID: scope.chatID,
            chatName: chatName,
            messages: messages,
            updatedAt: Date()
        )
        onSessionUpdated?(session)
    }

    private func saveAsInspiration(_ msg: PersistedQAMessage, title: String) {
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
                            ChatAvatarView(
                                name: chat.name,
                                category: chat.category,
                                isGroup: chat.isGroup,
                                isUnrecognized: chat.isUnrecognized,
                                seed: chat.id,
                                size: 36
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chat.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(chat.watched ? "重点关注 · 随时可问" : "提问时自动读取近 30 天记录")
                                    .font(.caption)
                                    .foregroundStyle(chat.watched ? WQTheme.accent : WQTheme.textSecondary)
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
            .navigationTitle("选择提问群聊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
