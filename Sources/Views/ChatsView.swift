import SwiftUI

enum ChatSortOrder: String, CaseIterable, Identifiable {
    case recent = "最近活跃"
    case messageCount = "消息最多"
    case name = "按名称"

    var id: String { rawValue }
}

enum ChatDefaultScope: String, CaseIterable, Identifiable {
    case autoWatched = "优先重点关注"
    case alwaysAll = "始终全部会话"

    var id: String { rawValue }
}

// MARK: - Tab 4: 群聊 (Clean WeChat-Style Data Source with Swipe Actions, On-Demand Selection & Push Detail)

struct ChatsView: View {
    @EnvironmentObject var model: AppModel

    @AppStorage("chats_defaultScope") private var defaultScopeRaw = ChatDefaultScope.autoWatched.rawValue
    @AppStorage("chats_sortOrder") private var sortOrderRaw = ChatSortOrder.recent.rawValue
    @AppStorage("chats_showUnreadDot") private var showUnreadDot = true
    @AppStorage("chats_customGroups") private var customGroupsRaw = "投研,AI学习,核心项目"

    @State private var scope: Scope = .watched
    @State private var didInitScope = false
    @State private var isSelecting = false
    @State private var searchText = ""
    @State private var filter: FilterOption = .all
    @State private var editingChat: ChatItem?
    @State private var renamingChat: ChatItem?
    @State private var renameDraft = ""
    @State private var showSortMenu = false

    enum Scope: String, CaseIterable {
        case watched = "重点关注"
        case all = "全部会话"
    }

    enum FilterOption: Hashable {
        case all
        case customGroup(String)
        case category(ChatCategory)
        case tag(String)
        case hidden

        var title: String {
            switch self {
            case .all: return "全部"
            case .customGroup(let g): return g
            case .category(let c): return c.rawValue
            case .tag(let t): return "#\(t)"
            case .hidden: return "已隐藏"
            }
        }
    }

    private var customGroups: [String] {
        let configured = customGroupsRaw
            .components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let used = model.chats.compactMap(\.customGroup).filter { !$0.isEmpty }
        var seen: Set<String> = []
        return (configured + used).filter { seen.insert($0).inserted }
    }

    private var sortOrder: ChatSortOrder {
        ChatSortOrder(rawValue: sortOrderRaw) ?? .recent
    }

    private var availableTags: [String] {
        Array(Set(model.chats.flatMap(\.tags))).sorted()
    }

    private var isSearchingAllFallback: Bool {
        scope == .watched && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var visibleChats: [ChatItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = model.chats.filter { chat in
            if scope == .watched && q.isEmpty {
                return chat.watched && !chat.hidden
            }
            let matchFilter: Bool
            switch filter {
            case .all: matchFilter = !chat.hidden
            case .customGroup(let g): matchFilter = !chat.hidden && chat.customGroup == g
            case .category(let c): matchFilter = !chat.hidden && chat.category == c
            case .tag(let t): matchFilter = !chat.hidden && chat.tags.contains(t)
            case .hidden: matchFilter = chat.hidden
            }
            guard matchFilter else { return false }
            if q.isEmpty { return true }
            return chat.name.localizedCaseInsensitiveContains(q)
                || chat.resolvedName.localizedCaseInsensitiveContains(q)
                || (chat.customGroup?.localizedCaseInsensitiveContains(q) ?? false)
                || chat.tags.contains(where: { $0.localizedCaseInsensitiveContains(q) })
        }

        return filtered.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned && !b.pinned }
            if scope == .all && a.watched != b.watched && sortOrder == .recent {
                return a.watched && !b.watched
            }
            switch sortOrder {
            case .recent:
                let ta = a.lastMessageTime?.timeIntervalSince1970 ?? 0
                let tb = b.lastMessageTime?.timeIntervalSince1970 ?? 0
                if ta != tb { return ta > tb }
                return a.messageCount > b.messageCount
            case .messageCount:
                if a.messageCount != b.messageCount { return a.messageCount > b.messageCount }
                return (a.lastMessageTime?.timeIntervalSince1970 ?? 0) > (b.lastMessageTime?.timeIntervalSince1970 ?? 0)
            case .name:
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                List {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            scopeSwitchRow

                            if isSearchingAllFallback {
                                HStack(spacing: 6) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.caption2)
                                        .foregroundStyle(WQTheme.accent)
                                    Text("正在全部会话中搜索「\(searchText.trimmingCharacters(in: .whitespacesAndNewlines))」")
                                        .font(WQFont.micro)
                                        .foregroundStyle(WQTheme.textSecondary)
                                }
                                .padding(.horizontal, 4)
                            } else if scope == .all {
                                categoryBar
                            }

                            if let err = model.loadError {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.coral)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .rexCard(padding: 12, cornerRadius: 12)
                            }
                            if let warn = model.loadWarning {
                                Text(warn)
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.amber)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .rexCard(padding: 12, cornerRadius: 12)
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }

                    if visibleChats.isEmpty {
                        Section {
                            emptyPlaceholder
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 12, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    } else {
                        Section {
                            ForEach(visibleChats) { chat in
                                Group {
                                    let _ = model.avatarVersion
                                    if isSelecting {
                                        Button {
                                            toggleSelection(chat.id)
                                        } label: {
                                            CleanChatRow(
                                                chat: chat,
                                                isSelecting: true,
                                                isSelected: model.selected.contains(chat.id),
                                                showUnreadDot: showUnreadDot
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        NavigationLink(value: chat.id) {
                                            CleanChatRow(
                                                chat: chat,
                                                isSelecting: false,
                                                isSelected: false,
                                                showUnreadDot: showUnreadDot
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        model.toggleWatched(chat)
                                    } label: {
                                        Label(chat.watched ? "取消关注" : "重点关注",
                                              systemImage: chat.watched ? "star.slash" : "star.fill")
                                    }
                                    .tint(WQTheme.amber)

                                    Button {
                                        model.togglePinned(chat)
                                    } label: {
                                        Label(chat.pinned ? "取消置顶" : "置顶",
                                              systemImage: chat.pinned ? "pin.slash" : "pin.fill")
                                    }
                                    .tint(WQTheme.teal)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button {
                                        model.startAnalysis(chats: [chat])
                                    } label: {
                                        Label("立即分析", systemImage: "sparkles")
                                    }
                                    .tint(WQTheme.accent)

                                    Button {
                                        editingChat = chat
                                    } label: {
                                        Label("群配置", systemImage: "slider.horizontal.3")
                                    }
                                    .tint(WQTheme.slate)
                                }
                                .contextMenu {
                                    Button("立即分析（默认偏好）", systemImage: "sparkles") {
                                        model.startAnalysis(chats: [chat])
                                    }
                                    Button("自定义范围分析…", systemImage: "calendar.badge.clock") {
                                        model.openCustomAnalysis(for: [chat])
                                    }
                                    Button("群专属配置（模型/提示词/分组）…", systemImage: "slider.horizontal.3") {
                                        editingChat = chat
                                    }
                                    Button("快速重命名", systemImage: "pencil") {
                                        renameDraft = chat.isCustomNamed ? chat.name : ""
                                        renamingChat = chat
                                    }
                                    Button(chat.watched ? "取消重点关注" : "设为重点关注",
                                           systemImage: chat.watched ? "star.slash" : "star") {
                                        model.toggleWatched(chat)
                                    }
                                }
                            }
                        } header: {
                            if !isSelecting && !visibleChats.isEmpty {
                                HStack {
                                    Text("右滑关注/置顶 · 左滑分析/配置")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(WQTheme.textSecondary)
                                        .textCase(nil)
                                    Spacer()
                                }
                                .padding(.horizontal, 4)
                            }
                        }
                    }

                    Color.clear
                        .frame(height: 92)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable {
                    model.reloadChats(rescanLiveIfNeeded: true, showSuccessToast: true)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting && !model.selectedChats.isEmpty {
                    floatingBatchBar
                }
            }
            .navigationTitle("群聊")
            .searchable(text: $searchText, prompt: "搜索群名、备注或分组")
            .navigationDestination(for: String.self) { chatID in
                if let chat = model.chats.first(where: { $0.id == chatID }) {
                    ChatDetailView(
                        chatID: chat.id,
                        availableGroups: customGroups,
                        onAddCustomGroup: { newGroup in
                            if !customGroups.contains(newGroup) {
                                customGroupsRaw = (customGroups + [newGroup]).joined(separator: ",")
                            }
                        }
                    )
                }
            }
            .navigationDestination(for: SummaryRecord.self) { rec in
                SummaryDetailView(record: rec)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isSelecting ? "完成" : "多选") {
                        withAnimation(.snappy(duration: 0.2)) {
                            isSelecting.toggle()
                            if !isSelecting { model.selected.removeAll() }
                        }
                    }
                    .font(.subheadline.weight(isSelecting ? .semibold : .regular))
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("排序方式", selection: $sortOrderRaw) {
                            ForEach(ChatSortOrder.allCases) { o in
                                Text(o.rawValue).tag(o.rawValue)
                            }
                        }
                        Divider()
                        Button("同步最新微信会话", systemImage: "arrow.clockwise") {
                            model.reloadChats(rescanLiveIfNeeded: true, showSuccessToast: true)
                        }
                    } label: {
                        if model.isSyncingWeChat {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                    }
                    .accessibilityLabel("排序与同步")

                    SettingsGearButton()
                }
            }
            .alert("自定义会话名称", isPresented: Binding(
                get: { renamingChat != nil },
                set: { if !$0 { renamingChat = nil } }
            )) {
                TextField("输入好记的名称（留空恢复默认）", text: $renameDraft)
                Button("保存") {
                    if let target = renamingChat {
                        model.quickRename(chat: target, newName: renameDraft)
                    }
                    renamingChat = nil
                }
                if renamingChat?.isCustomNamed == true {
                    Button("恢复默认名称") {
                        if let target = renamingChat {
                            model.quickRename(chat: target, newName: "")
                        }
                        renamingChat = nil
                    }
                }
                Button("取消", role: .cancel) { renamingChat = nil }
            } message: {
                if let c = renamingChat {
                    Text("原始识别名：\(c.resolvedName)")
                }
            }
            .sheet(item: $editingChat) { chat in
                ChatEditSheet(chat: chat, availableGroups: customGroups) { result in
                    model.saveChatMeta(
                        chatID: chat.id,
                        customName: result.customName,
                        customCategory: result.category.rawValue,
                        customGroup: result.customGroup,
                        customPrompt: result.customPrompt,
                        reportMode: result.reportMode,
                        modelProfileID: result.modelProfileID,
                        watched: result.watched,
                        pinned: result.pinned,
                        hidden: result.hidden
                    )
                    if let newGroup = result.customGroup, !newGroup.isEmpty, !customGroups.contains(newGroup) {
                        customGroupsRaw = (customGroups + [newGroup]).joined(separator: ",")
                    }
                    model.showToast("已保存「\(result.customName ?? chat.resolvedName)」配置", icon: "checkmark.circle.fill")
                }
            }
            .onChange(of: model.chats) { _, newChats in
                if !didInitScope && !newChats.isEmpty {
                    didInitScope = true
                    let pref = ChatDefaultScope(rawValue: defaultScopeRaw) ?? .autoWatched
                    scope = (pref == .alwaysAll) ? .all : (newChats.contains(where: \.watched) ? .watched : .all)
                }
            }
            .onAppear {
                if !didInitScope && !model.chats.isEmpty {
                    didInitScope = true
                    let pref = ChatDefaultScope(rawValue: defaultScopeRaw) ?? .autoWatched
                    scope = (pref == .alwaysAll) ? .all : (model.chats.contains(where: \.watched) ? .watched : .all)
                }
            }
        }
    }

    // MARK: - Subviews

    private var scopeSwitchRow: some View {
        HStack(spacing: 4) {
            scopeSegment(.watched, title: "重点关注 \(model.watchedChats.count)")
            scopeSegment(.all, title: "全部会话 \(model.chats.filter { !$0.hidden }.count)")
        }
        .padding(3)
        .background(WQTheme.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func scopeSegment(_ target: Scope, title: String) -> some View {
        let active = (scope == target)
        return Button {
            withAnimation(.snappy(duration: 0.18)) { scope = target }
        } label: {
            Text(title)
                .font(.system(size: 14, weight: active ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7.5)
                .background(active ? WQTheme.cardBackground : .clear)
                .foregroundStyle(active ? .primary : WQTheme.textSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip(.all)
                ForEach(customGroups, id: \.self) { grp in
                    filterChip(.customGroup(grp))
                }
                ForEach(ChatCategory.allCases) { cat in
                    filterChip(.category(cat))
                }
                ForEach(availableTags, id: \.self) { tag in
                    filterChip(.tag(tag))
                }
                filterChip(.hidden)
            }
        }
    }

    private func filterChip(_ opt: FilterOption) -> some View {
        let active = (filter == opt)
        return Button {
            filter = opt
        } label: {
            Text(opt.title)
                .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(active ? WQTheme.accent.opacity(0.14) : WQTheme.cardBackground)
                .foregroundStyle(active ? WQTheme.accent : WQTheme.textSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .strokeBorder(active ? WQTheme.accent.opacity(0.3) : WQTheme.hairline, lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: scope == .watched ? "star" : "person.2")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(WQTheme.textSecondary)

            if model.chats.isEmpty {
                Text("尚未同步微信会话")
                    .font(WQFont.title)
                Text("下拉刷新或点击下方按钮读取微信容器，也可以在「设置」中切换账号或手动导入。")
                    .font(.system(size: 13.5))
                    .foregroundStyle(WQTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("立即同步微信") {
                    model.reloadChats(rescanLiveIfNeeded: true, showSuccessToast: true)
                }
                .font(.system(size: 14.5, weight: .semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(WQTheme.accent)
                .foregroundStyle(WQTheme.onAccent)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .padding(.top, 4)
            } else if scope == .watched {
                Text("还没有重点关注群聊")
                    .font(WQFont.title)
                Text("切到「全部会话」，右滑任意常看群聊即可一键加入重点关注。")
                    .font(.system(size: 13.5))
                    .foregroundStyle(WQTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("去全部会话挑选") {
                    withAnimation { scope = .all }
                }
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(WQTheme.accent)
                .padding(.top, 2)
            } else {
                Text("没有匹配的会话")
                    .font(.subheadline)
                    .foregroundStyle(WQTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .rexCard(padding: 18, cornerRadius: 16)
    }

    private var floatingBatchBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选 \(model.selectedChats.count) 个会话")
                    .font(.system(size: 14.5, weight: .semibold))
                Text(model.selectedChats.prefix(2).map(\.name).joined(separator: "、") + (model.selectedChats.count > 2 ? " 等" : ""))
                    .font(WQFont.micro)
                    .foregroundStyle(WQTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                let targets = model.selectedChats
                isSelecting = false
                model.openCustomAnalysis(for: targets)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WQTheme.accent)
                    .frame(width: 38, height: 38)
                    .background(WQTheme.accentSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                let targets = model.selectedChats
                isSelecting = false
                model.startAnalysis(chats: targets)
            } label: {
                Text("一键分析")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(WQTheme.accent)
                    .foregroundStyle(WQTheme.onAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WQTheme.hairline, lineWidth: 0.8)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func toggleSelection(_ id: String) {
        withAnimation(.snappy(duration: 0.16)) {
            if model.selected.contains(id) {
                model.selected.remove(id)
            } else {
                model.selected.insert(id)
            }
        }
    }
}

// MARK: - Clean WeChat-Style Chat Row (Zero Competing Controls, Zero Jargon)

private struct CleanChatRow: View {
    let chat: ChatItem
    let isSelecting: Bool
    let isSelected: Bool
    let showUnreadDot: Bool

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()

    private var subtitleLine: String {
        var parts: [String] = []
        if let grp = chat.customGroup, !grp.isEmpty {
            parts.append(grp)
        } else if !chat.isUnrecognized {
            parts.append(chat.category.rawValue)
        }
        parts.append(formatCount(chat.messageCount))
        if chat.hasCustomAnalysisConfig {
            parts.append("已定制规则")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21))
                    .foregroundStyle(isSelected ? WQTheme.accent : WQTheme.textSecondary.opacity(0.45))
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }

            ChatAvatarView(
                name: chat.name,
                category: chat.category,
                isGroup: chat.isGroup,
                isUnrecognized: chat.isUnrecognized,
                seed: chat.id,
                size: 44
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if chat.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(WQTheme.accent)
                    }
                    Text(chat.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Text(chat.isUnrecognized ? "未识别群聊 · 点击进入后可重命名" : subtitleLine)
                    .font(.system(size: 12.5))
                    .foregroundStyle(chat.isUnrecognized ? WQTheme.accent : WQTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 5) {
                    if showUnreadDot && chat.hasNewSinceLastRun {
                        Circle()
                            .fill(WQTheme.accent)
                            .frame(width: 6, height: 6)
                    }
                    if let t = chat.lastMessageTime {
                        Text(shortTime(t))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(WQTheme.textSecondary)
                    }
                }

                if chat.watched {
                    Image(systemName: "star.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(WQTheme.amber)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isSelected ? WQTheme.accentSoft : WQTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(isSelected ? WQTheme.accent.opacity(0.4) : WQTheme.hairline, lineWidth: 0.6)
        )
    }

    private func formatCount(_ n: Int) -> String {
        if n >= 10_000 {
            return String(format: "%.1fw条", Double(n) / 10_000.0)
        }
        return "\(n)条"
    }

    private func shortTime(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            return f.string(from: date)
        }
        return Self.dateFmt.string(from: date)
    }
}

// MARK: - Single Chat Detail View (NavigationLink Push, 4 Segments Including Q&A, Interactive Todos, Clean 2-Button Toolbar)

struct ChatDetailView: View {
    let chatID: String
    let availableGroups: [String]
    let onAddCustomGroup: (String) -> Void

    @EnvironmentObject var model: AppModel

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
    @State private var showingEditSheet = false
    @State private var showingRenameAlert = false
    @State private var renameDraft = ""
    @State private var editingTodo: TodoItem?

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 EEEE"
        return f
    }()

    private var chat: ChatItem? {
        model.chats.first(where: { $0.id == chatID })
    }

    private var chatSummaries: [SummaryRecord] {
        model.summaries.filter { $0.chatID == chatID }
    }

    private var chatTodos: [TodoItem] {
        model.todos.filter { $0.chatID == chatID }
    }

    private var displayedMessages: [Msg] {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return messages }
        return messages.filter {
            $0.text.localizedCaseInsensitiveContains(q) || $0.sender.localizedCaseInsensitiveContains(q)
        }
    }

    private struct DayBucket: Identifiable {
        let id: String
        let title: String
        let msgs: [Msg]
    }

    private var groupedMessages: [DayBucket] {
        var buckets: [DayBucket] = []
        var curKey = ""
        var curMsgs: [Msg] = []
        for m in displayedMessages {
            let key = Self.dayFmt.string(from: m.time)
            if key != curKey {
                if !curMsgs.isEmpty {
                    buckets.append(DayBucket(id: curKey, title: curKey, msgs: curMsgs))
                }
                curKey = key
                curMsgs = [m]
            } else {
                curMsgs.append(m)
            }
        }
        if !curMsgs.isEmpty {
            buckets.append(DayBucket(id: curKey, title: curKey, msgs: curMsgs))
        }
        return buckets
    }

    var body: some View {
        ZStack {
            RexBackdrop()

            if let chat {
                VStack(spacing: 0) {
                    Picker("视图", selection: $tab) {
                        Text("记录").tag(0)
                        Text("日报(\(chatSummaries.count))").tag(1)
                        Text("待办(\(chatTodos.count))").tag(2)
                        Text("问本群").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                    if tab == 3 {
                        QAPanelView(
                            sessionID: "chat_\(chat.id)",
                            scope: .chat(chat),
                            allowScopeSwitching: false,
                            onSaveInspiration: { model.saveInspiration($0) },
                            onSessionUpdated: { model.saveQASession($0) }
                        )
                        .padding(.horizontal, 16)
                    } else {
                        if tab == 0 {
                            historyToolbar
                        }

                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                if tab == 0 {
                                    messagesSection
                                } else if tab == 1 {
                                    if chatSummaries.isEmpty {
                                        Text("该会话还没有生成过日报，点击右上角「分析」即可生成。")
                                            .font(.subheadline)
                                            .foregroundStyle(WQTheme.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 32)
                                            .rexCard(padding: 16, cornerRadius: 16)
                                    } else {
                                        ForEach(chatSummaries) { rec in
                                            NavigationLink(value: rec) {
                                                EditorialDigestCard(record: rec)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                } else {
                                    if chatTodos.isEmpty {
                                        Text("该会话还没有提取出待办。")
                                            .font(.subheadline)
                                            .foregroundStyle(WQTheme.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 32)
                                            .rexCard(padding: 16, cornerRadius: 16)
                                    } else {
                                        // Real interactive checkable todos (Fixes False Affordance!)
                                        ForEach(chatTodos) { t in
                                            InteractiveTodoRow(
                                                todo: t,
                                                onToggle: { model.toggleTodo(t) },
                                                onOpen: { editingTodo = t }
                                            )
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .padding(.bottom, 92)
                        }
                    }
                }
                .navigationTitle(chat.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("分析") {
                            model.openCustomAnalysis(for: [chat])
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WQTheme.accent)

                        Menu {
                            Button("立即分析（按默认偏好）", systemImage: "sparkles") {
                                model.startAnalysis(chats: [chat])
                            }
                            Button("群专属配置（模型/提示词/分组）…", systemImage: "slider.horizontal.3") {
                                showingEditSheet = true
                            }
                            Button("自定义会话名称", systemImage: "pencil") {
                                renameDraft = chat.isCustomNamed ? chat.name : ""
                                showingRenameAlert = true
                            }
                            Button(runningOCR ? "正在识别图片文字…" : "识别本段图片文字 (OCR)", systemImage: "text.viewfinder") {
                                Task { await runManualOCR(chat: chat) }
                            }
                            .disabled(runningOCR)
                            Divider()
                            Button(chat.watched ? "取消重点关注" : "加入重点关注",
                                   systemImage: chat.watched ? "star.slash" : "star") {
                                model.toggleWatched(chat)
                            }
                            Button(chat.pinned ? "取消置顶" : "置顶该会话",
                                   systemImage: chat.pinned ? "pin.slash" : "pin") {
                                model.togglePinned(chat)
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
                .task(id: "\(historyWindow.rawValue)-\(pickedDate.timeIntervalSince1970)-\(fetchLimit)") {
                    await loadMessages(chat: chat)
                }
                .sheet(isPresented: $showingEditSheet) {
                    ChatEditSheet(chat: chat, availableGroups: availableGroups) { result in
                        model.saveChatMeta(
                            chatID: chat.id,
                            customName: result.customName,
                            customCategory: result.category.rawValue,
                            customGroup: result.customGroup,
                            customPrompt: result.customPrompt,
                            reportMode: result.reportMode,
                            modelProfileID: result.modelProfileID,
                            watched: result.watched,
                            pinned: result.pinned,
                            hidden: result.hidden
                        )
                        if let g = result.customGroup, !g.isEmpty {
                            onAddCustomGroup(g)
                        }
                        model.showToast("已保存群专属配置", icon: "checkmark.circle.fill")
                    }
                }
                .sheet(item: $editingTodo) { todo in
                    TodoDetailSheet(
                        todo: todo,
                        onSave: { model.updateTodo($0) },
                        onDelete: { model.deleteTodo(todo) }
                    )
                }
                .alert("自定义会话名称", isPresented: $showingRenameAlert) {
                    TextField("输入好记的名称（留空恢复默认）", text: $renameDraft)
                    Button("保存") {
                        model.quickRename(chat: chat, newName: renameDraft)
                    }
                    if chat.isCustomNamed {
                        Button("恢复默认名称") {
                            model.quickRename(chat: chat, newName: "")
                        }
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("原始识别名：\(chat.resolvedName)")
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
                                .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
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
                    TextField("搜索发言人或消息内容…", text: $keyword)
                        .font(.system(size: 13.5))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7.5)
                .background(WQTheme.surfaceMuted)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private var messagesSection: some View {
        if loading {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在读取历史记录…").font(.caption).foregroundStyle(WQTheme.textSecondary)
            }
            .padding()
        } else if let error {
            Text(error).font(.caption).foregroundStyle(WQTheme.coral).rexCard(padding: 14, cornerRadius: 14)
        } else if groupedMessages.isEmpty {
            Text("该时间段没有匹配消息（可切换上方 90天 / 半年 / 全部 / 指定日期）")
                .font(.subheadline)
                .foregroundStyle(WQTheme.textSecondary)
                .padding()
        } else {
            if messages.count >= fetchLimit {
                Button {
                    fetchLimit += 300
                } label: {
                    Text("已显示最近 \(messages.count) 条 · 加载更早记录 (+300)")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(WQTheme.accentSoft)
                        .foregroundStyle(WQTheme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            ForEach(groupedMessages) { bucket in
                VStack(alignment: .leading, spacing: 8) {
                    Text(bucket.title)
                        .font(WQFont.micro)
                        .foregroundStyle(WQTheme.textSecondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)

                    VStack(spacing: 8) {
                        ForEach(bucket.msgs) { m in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(m.sender)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(m.isSelf ? WQTheme.accent : .primary)
                                    if m.text.hasPrefix("[图片文字:") {
                                        RexBadge(text: "识图", color: WQTheme.teal)
                                    }
                                    Spacer()
                                    Text(Self.timeFmt.string(from: m.time))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(WQTheme.textSecondary)
                                }
                                Text(m.text)
                                    .font(WQFont.body)
                                    .foregroundStyle(.primary)
                                    .lineSpacing(3)
                                    .textSelection(.enabled)
                                if let u = m.extractedURL, let url = URL(string: u) {
                                    Link(destination: url) {
                                        Text(u)
                                            .font(.caption)
                                            .foregroundStyle(WQTheme.accent)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .background(m.isSelf ? WQTheme.accentSoft : WQTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(m.isSelf ? WQTheme.accent.opacity(0.2) : WQTheme.hairline, lineWidth: 0.6)
                            )
                        }
                    }
                }
            }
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

    private func loadMessages(chat: ChatItem) async {
        loading = true
        error = nil
        let (since, until) = currentDateWindow()
        let limit = fetchLimit
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try ChatRepo.messages(
                    for: chat,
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

    private func runManualOCR(chat: ChatItem) async {
        runningOCR = true
        let (since, until) = currentDateWindow()
        let count = await Task.detached(priority: .userInitiated) {
            try? Snapshot.ensureAvailable()
            return ChatRepo.enrichImagesWithOCR(for: chat, since: since, until: until, maxImages: 30)
        }.value
        await loadMessages(chat: chat)
        runningOCR = false
        model.showToast(count > 0 ? "已识别 \(count) 张图片中的文字" : "本时段没有新的可识别图片", icon: "text.viewfinder")
    }
}

// MARK: - Streamlined Custom Analysis Sheet (Progressive Disclosure + Non-Blocking Handoff)

struct UnifiedAnalysisSheet: View {
    let chats: [ChatItem]

    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var options = AnalysisOptions.fromDefaults()
    @State private var showAdvanced = false
    @State private var estimate: PipelineEstimate?
    @State private var estimating = false

    private let primaryRanges: [AnalysisRange] = [.incremental, .day, .week, .custom]
    private let secondaryRanges: [AnalysisRange] = [.threeDays, .month, .quarter, .halfYear, .allHistory]

    private var activeModelLabel: String {
        let p = LLMConfigStore.activeProfile
        return "\(p.name) · \(p.model)"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Target chats
                        VStack(alignment: .leading, spacing: 5) {
                            Text("分析对象（\(chats.count) 个群聊）")
                                .font(WQFont.meta)
                                .foregroundStyle(WQTheme.textSecondary)
                            Text(chats.map(\.name).joined(separator: "、"))
                                .font(.system(size: 15, weight: .semibold))
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .rexCard(padding: 15, cornerRadius: 15)

                        // Time Range (4 High-Frequency Pills + More Menu)
                        VStack(alignment: .leading, spacing: 11) {
                            HStack {
                                Text("时间范围")
                                    .font(WQFont.meta)
                                    .foregroundStyle(WQTheme.textSecondary)
                                Spacer()
                                Menu {
                                    ForEach(secondaryRanges) { r in
                                        Button(r.rawValue) { options.range = r }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(secondaryRanges.contains(options.range) ? options.range.rawValue : "更多区间")
                                        Image(systemName: "chevron.down").font(.caption2)
                                    }
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(WQTheme.accent)
                                }
                            }

                            HStack(spacing: 7) {
                                ForEach(primaryRanges) { r in
                                    let active = (options.range == r)
                                    Button {
                                        options.range = r
                                    } label: {
                                        Text(r.rawValue)
                                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                            .background(active ? WQTheme.accent : WQTheme.surfaceMuted)
                                            .foregroundStyle(active ? WQTheme.onAccent : .primary)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if options.range == .custom {
                                HairlineDivider()
                                DatePicker("起始日期", selection: $options.customStart, in: ...Date(), displayedComponents: [.date])
                                    .font(.subheadline)
                                DatePicker("结束日期", selection: $options.customEnd, in: ...Date(), displayedComponents: [.date])
                                    .font(.subheadline)
                            }
                        }
                        .rexCard(padding: 15, cornerRadius: 15)

                        // Progressive Disclosure: Advanced Options Collapsed by Default
                        DisclosureGroup(isExpanded: $showAdvanced) {
                            VStack(alignment: .leading, spacing: 12) {
                                HairlineDivider().padding(.top, 6)
                                Toggle("群聊日报总结", isOn: $options.wantSummary)
                                    .font(.subheadline)
                                if options.wantSummary {
                                    Picker("日报模式", selection: $options.reportMode) {
                                        ForEach(ReportMode.allCases) { m in
                                            Text(m.rawValue).tag(m)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                }
                                Toggle("提取待办事项 + 提醒", isOn: $options.wantTodos)
                                    .font(.subheadline)
                                Toggle("提炼灵感笔记 & 链接", isOn: $options.wantInspirations)
                                    .font(.subheadline)
                                Toggle(isOn: $options.enableImageOCR) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("离线识别图片文字 (OCR)")
                                            .font(.subheadline)
                                        Text("iPhone 本地处理，不上传原图")
                                            .font(.caption2)
                                            .foregroundStyle(WQTheme.textSecondary)
                                    }
                                }
                                Toggle(isOn: $options.enableDocumentParse) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("离线读取 PDF / Word / Excel 文档")
                                            .font(.subheadline)
                                        Text("提取已下载微信文档正文并本地缓存")
                                            .font(.caption2)
                                            .foregroundStyle(WQTheme.textSecondary)
                                    }
                                }
                                Toggle(isOn: $options.enableLinkFetch) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("抓取网页 / 公众号链接正文")
                                            .font(.subheadline)
                                        Text("联网提取分享链接核心段落（单群最多 4 篇）")
                                            .font(.caption2)
                                            .foregroundStyle(WQTheme.textSecondary)
                                    }
                                }
                                Toggle(isOn: $options.enableTokenSaver) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("智能省 Token 模式")
                                            .font(.subheadline)
                                        Text("去水词、本地词云、压缩时间与提示词缓存")
                                            .font(.caption2)
                                            .foregroundStyle(WQTheme.textSecondary)
                                    }
                                }
                                HStack {
                                    Text("单群条数上限").font(.subheadline)
                                    Spacer()
                                    Picker("条数上限", selection: $options.messageCap) {
                                        ForEach(MessageCapOption.allCases) { cap in
                                            Text(cap.label).tag(cap)
                                        }
                                    }
                                    .pickerStyle(.menu)
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("临时补充指令（可选）")
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.textSecondary)
                                    TextField("例如：重点整理提到的工具链接和价格", text: $options.extraInstruction, axis: .vertical)
                                        .font(.subheadline)
                                        .lineLimit(1...3)
                                        .padding(10)
                                        .background(WQTheme.surfaceMuted)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                            .tint(WQTheme.accent)
                        } label: {
                            HStack {
                                Text("高级选项")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(options.reportMode.shortLabel) · \(options.enableImageOCR ? "含识图" : "纯文本")")
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                        }
                        .tint(WQTheme.textSecondary)
                        .rexCard(padding: 15, cornerRadius: 15)

                        // Fast Instant Preview Estimate (No Blocking OCR during preview!)
                        VStack(alignment: .leading, spacing: 5) {
                            if estimating {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("正在预估消息量…")
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.textSecondary)
                                }
                            } else if let est = estimate {
                                Text("\(est.activeChats)/\(est.totalChats) 个有消息 · 共 \(est.totalMessages) 条")
                                    .font(.system(size: 14.5, weight: .semibold))
                                if est.cappedChatsCount > 0 {
                                    Text("其中 \(est.cappedChatsCount) 个大群将截取最近 \(options.messageCap.rawValue) 条。")
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.amber)
                                }
                                Text("预计发送约 \(est.totalChars) 字符至 \(activeModelLabel) · 后台运行不锁屏")
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .rexCard(padding: 15, cornerRadius: 15)

                        Button {
                            let opts = options
                            let targetChats = chats
                            dismiss()
                            model.startAnalysis(chats: targetChats, options: opts)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                Text(estimate?.totalMessages == 0 ? "该时段没有可读消息" : "开始后台分析")
                            }
                            .font(.system(size: 15.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(canStart ? WQTheme.accent : WQTheme.surfaceMuted)
                            .foregroundStyle(canStart ? WQTheme.onAccent : WQTheme.textSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canStart)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("自定义分析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: "\(options.range.rawValue)-\(options.customStart.timeIntervalSince1970)-\(options.customEnd.timeIntervalSince1970)-\(options.messageCap.rawValue)-\(options.enableTokenSaver)") {
                await refreshQuickEstimate()
            }
        }
    }

    private var canStart: Bool {
        options.hasAnyTarget && (estimate == nil || (estimate?.totalMessages ?? 0) > 0)
    }

    private func refreshQuickEstimate() async {
        estimating = true
        let targetChats = chats
        let opts = options
        let est = await Task.detached(priority: .userInitiated) {
            try? Pipelines.prepareUnified(chats: targetChats, options: opts, skipOCR: true)
        }.value
        estimate = est
        estimating = false
    }
}

// MARK: - Per-Chat Custom Configuration Sheet

struct ChatEditResult {
    let customName: String?
    let category: ChatCategory
    let customGroup: String?
    let customPrompt: String?
    let reportMode: String?
    let modelProfileID: String?
    let watched: Bool
    let pinned: Bool
    let hidden: Bool
}

struct ChatEditSheet: View {
    let chat: ChatItem
    let availableGroups: [String]
    let onSave: (ChatEditResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var nameText: String
    @State private var category: ChatCategory
    @State private var selectedGroup: String
    @State private var newGroupText = ""
    @State private var customPrompt: String
    @State private var reportMode: String
    @State private var modelProfileID: String
    @State private var watched: Bool
    @State private var pinned: Bool
    @State private var hidden: Bool

    private let profiles: [LLMProfile] = LLMConfigStore.loadProfiles()

    private static let promptTemplates: [(label: String, text: String)] = [
        ("投研标的", "重点提取提到的股票/可转债/基金代码、仓位操作、核心逻辑与风险提示。"),
        ("AI 与工具", "重点提取分享的 AI 工具、GitHub 项目、教程步骤、提示词技巧与实测评价。"),
        ("工作项目", "重点聚焦需求结论、排期节点、分工责任人、阻塞风险与待办。"),
        ("吃瓜金句", "重点提炼最热话题脉络、神回复金句与话唠榜点评，语言轻松风趣。")
    ]

    init(chat: ChatItem, availableGroups: [String], onSave: @escaping (ChatEditResult) -> Void) {
        self.chat = chat
        self.availableGroups = availableGroups
        self.onSave = onSave
        _nameText = State(initialValue: chat.name)
        _category = State(initialValue: chat.category)
        _selectedGroup = State(initialValue: chat.customGroup ?? "")
        _customPrompt = State(initialValue: chat.customPrompt ?? "")
        _reportMode = State(initialValue: chat.reportMode ?? "")
        _modelProfileID = State(initialValue: chat.modelProfileID ?? "")
        _watched = State(initialValue: chat.watched)
        _pinned = State(initialValue: chat.pinned)
        _hidden = State(initialValue: chat.hidden)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("自定义显示名称") {
                    Text("自动识别名：\(chat.resolvedName)").font(.caption).foregroundStyle(.secondary)
                    TextField("输入自定义名称", text: $nameText)
                    Button("恢复自动识别名") { nameText = chat.resolvedName }.font(.caption)
                }

                Section("关注、分类与自定义分组") {
                    Toggle("重点关注（参与首页一键更新）", isOn: $watched)
                        .tint(WQTheme.accent)
                    Picker("系统分类", selection: $category) {
                        ForEach(ChatCategory.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("自定义分组", selection: $selectedGroup) {
                        Text("未分组").tag("")
                        ForEach(availableGroups, id: \.self) { g in
                            Text(g).tag(g)
                        }
                    }
                    TextField("或输入新分组名（保存时自动创建）", text: $newGroupText)
                    Toggle("固定在最前", isOn: $pinned)
                        .tint(WQTheme.accent)
                    Toggle("隐藏此会话", isOn: $hidden)
                }

                Section {
                    Picker("专属日报模式", selection: $reportMode) {
                        Text("跟随默认设置").tag("")
                        ForEach(ReportMode.allCases) { m in
                            Text(m.rawValue).tag(m.rawValue)
                        }
                    }

                    Picker("专属 AI 模型", selection: $modelProfileID) {
                        Text("跟随全局默认模型").tag("")
                        ForEach(profiles) { p in
                            Text("\(p.name) (\(p.model))").tag(p.id)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("专属分析提示词")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Self.promptTemplates, id: \.label) { tpl in
                                    Button(tpl.label) {
                                        customPrompt = tpl.text
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(WQTheme.accent.opacity(0.12))
                                    .foregroundStyle(WQTheme.accent)
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        TextField("例如：只总结产品评审决策与接口变更…", text: $customPrompt, axis: .vertical)
                            .lineLimit(3...6)
                    }
                } header: {
                    Text("单会话专属 AI 规则")
                } footer: {
                    Text("可为不同群单独指定模型、日报详略与分析侧重点。")
                }
            }
            .navigationTitle("群专属配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let trimmedName = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let custom = (trimmedName.isEmpty || trimmedName == chat.resolvedName) ? nil : trimmedName
                        let typedGroup = newGroupText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalGroup = !typedGroup.isEmpty ? typedGroup : (selectedGroup.isEmpty ? nil : selectedGroup)
                        let finalPrompt = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(ChatEditResult(
                            customName: custom,
                            category: category,
                            customGroup: finalGroup,
                            customPrompt: finalPrompt.isEmpty ? nil : finalPrompt,
                            reportMode: reportMode.isEmpty ? nil : reportMode,
                            modelProfileID: modelProfileID.isEmpty ? nil : modelProfileID,
                            watched: watched,
                            pinned: pinned,
                            hidden: hidden
                        ))
                        dismiss()
                    }
                }
            }
        }
    }
}
