import SwiftUI

struct ChatWorkspaceSheet: View {
    let chat: ChatItem
    let onRequestRename: (ChatItem) -> Void
    let onAnalyze: (ChatItem) -> Void

    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    enum HistoryWindow: String, CaseIterable, Identifiable {
        case d14 = "14天"
        case d30 = "30天"
        case d90 = "90天"
        case d180 = "半年"
        case all = "全部"
        case pickDate = "指定日期"
        var id: String { rawValue }
    }

    @State private var tab = 0
    @State private var historyWindow: HistoryWindow = .d30
    @State private var pickedDate: Date = Calendar.current.date(byAdding: .day, value: -45, to: Date()) ?? Date()
    @State private var fetchLimit: Int = 200
    @State private var keyword = ""
    @State private var messages: [Msg] = []
    @State private var loading = true
    @State private var runningOCR = false
    @State private var error: String?
    @State private var showingQA = false

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yy-MM-dd HH:mm"
        return f
    }()

    private var chatSummaries: [SummaryRecord] {
        model.summaries.filter { $0.chatID == chat.id }
    }

    private var chatTodos: [TodoItem] {
        model.todos.filter { $0.chatID == chat.id }
    }

    private var displayedMessages: [Msg] {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return messages }
        return messages.filter {
            $0.text.localizedCaseInsensitiveContains(q) || $0.sender.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                VStack(spacing: 0) {
                    Picker("视图", selection: $tab) {
                        Text("记录").tag(0)
                        Text("日报 (\(chatSummaries.count))").tag(1)
                        Text("待办 (\(chatTodos.count))").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                    if tab == 0 {
                        historyToolbar
                    }

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if tab == 0 {
                                messagesSection
                            } else if tab == 1 {
                                if chatSummaries.isEmpty {
                                    Text("该会话还没有生成过日报")
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.textSecondary)
                                        .padding()
                                } else {
                                    ForEach(chatSummaries) { rec in
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack {
                                                Text(rec.windowLabel)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(WQTheme.accent)
                                                Spacer()
                                                Text(Self.fmt.string(from: rec.createdAt))
                                                    .font(.caption2)
                                                    .foregroundStyle(WQTheme.textSecondary)
                                            }
                                            if let d = rec.digest {
                                                Text(d.headline).font(.subheadline.weight(.bold))
                                            }
                                            MarkdownBlocksView(markdown: rec.markdown)
                                        }
                                        .rexCard(padding: 14, cornerRadius: 14)
                                    }
                                }
                            } else {
                                if chatTodos.isEmpty {
                                    Text("该会话还没有提取出待办")
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.textSecondary)
                                        .padding()
                                } else {
                                    ForEach(chatTodos) { t in
                                        HStack(alignment: .top, spacing: 10) {
                                            Image(systemName: t.status == .done ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(t.status == .done ? WQTheme.accent : WQTheme.textSecondary)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(t.title).font(.subheadline.weight(.medium))
                                                if !t.sourceQuote.isEmpty {
                                                    Text(t.sourceQuote).font(.caption2).foregroundStyle(WQTheme.textSecondary)
                                                }
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .rexCard(padding: 13, cornerRadius: 14)
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle(chat.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                    Button {
                        onRequestRename(chat)
                    } label: {
                        Image(systemName: "pencil")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Task { await runManualOCR() }
                    } label: {
                        if runningOCR { ProgressView() } else { Image(systemName: "text.viewfinder") }
                    }
                    Button {
                        showingQA = true
                    } label: {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                    }
                    Button("分析") { onAnalyze(chat) }
                        .fontWeight(.semibold)
                }
            }
            .task(id: "\(historyWindow.rawValue)-\(pickedDate.timeIntervalSince1970)-\(fetchLimit)") {
                await loadMessages()
            }
            .sheet(isPresented: $showingQA) {
                NavigationStack {
                    QAPanelView(scope: .chat(chat), allowScopeSwitching: false, onSaveInspiration: { model.saveInspiration($0) })
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(WQTheme.pageBackground)
                        .navigationTitle("问「\(chat.name)」")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { showingQA = false }
                            }
                        }
                }
            }
        }
    }

    private var historyToolbar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(HistoryWindow.allCases) { w in
                        let active = (historyWindow == w)
                        Button {
                            fetchLimit = 200
                            historyWindow = w
                        } label: {
                            Text(w.rawValue)
                                .font(.caption.weight(active ? .semibold : .regular))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5.5)
                                .background(active ? WQTheme.accent : WQTheme.surfaceMuted)
                                .foregroundStyle(active ? WQTheme.onAccent : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 10) {
                if historyWindow == .pickDate {
                    DatePicker("日期", selection: $pickedDate, in: ...Date(), displayedComponents: [.date])
                        .font(.caption)
                }
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(WQTheme.textSecondary)
                    TextField("搜索消息…", text: $keyword)
                        .font(.caption)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(WQTheme.surfaceMuted)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private var messagesSection: some View {
        if loading {
            HStack { ProgressView(); Text("正在读取历史记录…").font(.caption) }.padding()
        } else if let error {
            Text(error).font(.caption).foregroundStyle(WQTheme.coral).rexCard(padding: 13, cornerRadius: 14)
        } else if displayedMessages.isEmpty {
            Text("该时间段没有匹配消息（可切换上方 90天 / 半年 / 全部 / 指定日期）")
                .font(.caption)
                .foregroundStyle(WQTheme.textSecondary)
                .padding()
        } else {
            if messages.count >= fetchLimit {
                Button {
                    fetchLimit += 300
                } label: {
                    Text("已显示最近 \(messages.count) 条 · 加载更早记录 (+300)")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(WQTheme.accent.opacity(0.11))
                        .foregroundStyle(WQTheme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            LazyVStack(spacing: 0) {
                ForEach(Array(displayedMessages.enumerated()), id: \.element.id) { idx, m in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(m.sender)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(m.isSelf ? WQTheme.accent : .primary)
                            if m.text.hasPrefix("[图片文字:") {
                                Text("OCR")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(WQTheme.teal)
                            }
                            Spacer()
                            Text(Self.fmt.string(from: m.time))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(WQTheme.textSecondary)
                        }
                        Text(m.text)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                        if let u = m.extractedURL, let url = URL(string: u) {
                            Link(destination: url) {
                                Text(u)
                                    .font(.caption2)
                                    .foregroundStyle(WQTheme.accent)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    if idx < displayedMessages.count - 1 {
                        HairlineDivider(leadingInset: 14)
                    }
                }
            }
            .background(WQTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
        }
    }

    private func currentDateWindow() -> (since: Date?, until: Date?) {
        switch historyWindow {
        case .d14: return (Date().addingTimeInterval(-14 * 86_400), nil)
        case .d30: return (Date().addingTimeInterval(-30 * 86_400), nil)
        case .d90: return (Date().addingTimeInterval(-90 * 86_400), nil)
        case .d180: return (Date().addingTimeInterval(-180 * 86_400), nil)
        case .all: return (nil, nil)
        case .pickDate:
            let start = Calendar.current.startOfDay(for: pickedDate)
            let end = Calendar.current.date(byAdding: .day, value: 7, to: start)
            return (start, end)
        }
    }

    private func loadMessages() async {
        loading = true
        error = nil
        let target = chat
        let (since, until) = currentDateWindow()
        let limit = fetchLimit
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try ChatRepo.messages(
                    for: target,
                    since: since,
                    until: until,
                    limitLatest: limit,
                    forLLM: false,
                    cacheLoaded: true
                )
            }.value
            messages = loaded
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func runManualOCR() async {
        runningOCR = true
        let target = chat
        let (since, until) = currentDateWindow()
        _ = await Task.detached(priority: .userInitiated) {
            try? Snapshot.ensureAvailable()
            return ChatRepo.enrichImagesWithOCR(for: target, since: since, until: until, maxImages: 30)
        }.value
        await loadMessages()
        runningOCR = false
    }
}

// MARK: - Full Per-Chat Custom Configuration Sheet

