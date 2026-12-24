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

struct ChatsView: View {
    @EnvironmentObject var model: AppModel

    @AppStorage("chats_defaultScope") private var defaultScopeRaw = ChatDefaultScope.autoWatched.rawValue
    @AppStorage("chats_sortOrder") private var sortOrderRaw = ChatSortOrder.recent.rawValue
    @AppStorage("chats_showHeroCard") private var showHeroCard = true
    @AppStorage("chats_showCachedBadge") private var showCachedBadge = true
    @AppStorage("chats_showUnreadDot") private var showUnreadDot = true
    @AppStorage("chats_customGroups") private var customGroupsRaw = "投研,AI学习,核心项目"

    @State private var scope: Scope = .watched
    @State private var didInitScope = false
    @State private var searchText = ""
    @State private var filter: FilterOption = .all
    @State private var editingChat: ChatItem?
    @State private var renamingChat: ChatItem?
    @State private var renameDraft = ""
    @State private var activeWorkspaceChat: ChatItem?
    @State private var analysisTargets: [ChatItem]?
    @State private var showAnalysisSheet = false
    @State private var showChatsConfig = false
    @State private var lastReport: UnifiedRunReport?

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

                ScrollView {
                    LazyVStack(spacing: 14) {
                        if searchText.isEmpty && showHeroCard {
                            overviewStrip
                        }

                        scopeSwitchRow

                        if scope == .all {
                            categoryBar
                        }

                        if let report = lastReport {
                            reportBanner(report)
                        }

                        if let err = model.loadError {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.danger)
                                Button("重新扫描") {
                                    model.reloadChats(rescanLiveIfNeeded: true)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(WQTheme.brand)
                                .buttonStyle(.plain)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .rexCard(padding: 13, cornerRadius: 14)
                        }
                        if let warn = model.loadWarning {
                            Text(warn)
                                .font(.caption)
                                .foregroundStyle(WQTheme.amber)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .rexCard(padding: 13, cornerRadius: 14)
                        }

                        if visibleChats.isEmpty {
                            emptyPlaceholder
                        } else {
                            // Single crisp WeChat-style grouped list container with inset hairlines
                            LazyVStack(spacing: 0) {
                                ForEach(Array(visibleChats.enumerated()), id: \.element.id) { idx, chat in
                                    MinimalChatRow(
                                        chat: chat,
                                        isSelected: model.selected.contains(chat.id),
                                        showCachedBadge: showCachedBadge,
                                        showUnreadDot: showUnreadDot,
                                        onToggleSelect: { toggleSelection(chat.id) },
                                        onToggleWatch: { model.toggleWatched(chat) },
                                        onQuickRename: {
                                            renameDraft = chat.isCustomNamed ? chat.name : ""
                                            renamingChat = chat
                                        },
                                        onOpenWorkspace: { activeWorkspaceChat = chat },
                                        onQuickAnalyze: {
                                            analysisTargets = [chat]
                                            showAnalysisSheet = true
                                        },
                                        onEdit: { editingChat = chat }
                                    )
                                    if idx < visibleChats.count - 1 {
                                        HairlineDivider(leadingInset: 92)
                                    }
                                }
                            }
                            .background(WQTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(WQTheme.hairline, lineWidth: 0.6)
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
            }
            .safeAreaInset(edge: .bottom) {
                floatingActionBar
            }
            .navigationTitle("会话")
            .settingsToolbarButton()
            .sensoryFeedback(.selection, trigger: scope)
            .sensoryFeedback(.impact(weight: .light), trigger: model.selected.count)
            .searchable(text: $searchText, prompt: "搜索群名、备注或分组")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !model.selected.isEmpty {
                        Button("清空(\(model.selected.count))") {
                            model.selected.removeAll()
                        }
                        .font(.subheadline)
                    }
                    Button {
                        showChatsConfig = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    Button {
                        model.reloadChats(rescanLiveIfNeeded: true)
                    } label: {
                        if model.isSyncingWeChat {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
            .sheet(isPresented: $showChatsConfig) {
                ChatsConfigSheet()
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
                        let list = customGroups + [newGroup]
                        customGroupsRaw = list.joined(separator: ",")
                    }
                }
            }
            .sheet(item: $activeWorkspaceChat) { chat in
                ChatWorkspaceSheet(
                    chat: model.chats.first(where: { $0.id == chat.id }) ?? chat,
                    onRequestRename: { target in
                        activeWorkspaceChat = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            renameDraft = target.isCustomNamed ? target.name : ""
                            renamingChat = target
                        }
                    },
                    onAnalyze: { target in
                        activeWorkspaceChat = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            analysisTargets = [target]
                            showAnalysisSheet = true
                        }
                    }
                )
            }
            .sheet(isPresented: $showAnalysisSheet) {
                UnifiedAnalysisSheet(chats: analysisTargets ?? model.selectedChats) { report in
                    lastReport = report
                    model.selected.removeAll()
                    model.reloadChats()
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

    // MARK: - Minimal Fomo Overview Strip

    private var overviewStrip: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                metricCell(value: "\(model.watchedChats.count)", label: "重点关注", highlight: true)
                verticalDivider
                metricCell(value: "\(model.openTodoCount)", label: "待办事项", highlight: false)
                verticalDivider
                metricCell(value: "\(model.summaries.count)", label: "群聊日报", highlight: false)
            }

            if !model.watchedChats.isEmpty {
                Button {
                    analysisTargets = model.watchedChats
                    showAnalysisSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.subheadline.weight(.semibold))
                        Text("一键分析重点关注 (\(model.watchedChats.count))")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(WQTheme.accent)
                    .foregroundStyle(WQTheme.onAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .rexCard(padding: 14, cornerRadius: 16)
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(WQTheme.hairline)
            .frame(width: 0.5, height: 28)
    }

    private func metricCell(value: String, label: String, highlight: Bool) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(highlight ? WQTheme.accent : .primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(WQTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Clean Segmented Scope Switch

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
                .font(.subheadline.weight(active ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7.5)
                .background(active ? WQTheme.cardBackground : .clear)
                .foregroundStyle(active ? .primary : WQTheme.textSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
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
                .font(.caption.weight(active ? .semibold : .regular))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(active ? WQTheme.accent.opacity(0.14) : Color.clear)
                .foregroundStyle(active ? WQTheme.accent : WQTheme.textSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func reportBanner(_ r: UnifiedRunReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(r.errors.isEmpty ? WQTheme.accent : WQTheme.amber)
                    .frame(width: 7, height: 7)
                Text("分析完成 · 已处理 \(r.processedChats) 个会话")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    withAnimation { lastReport = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WQTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                if r.createdSummaries > 0 {
                    Button("日报 +\(r.createdSummaries)") { model.activeTab = 3 }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WQTheme.accent)
                }
                if r.createdTodos > 0 {
                    Button("待办 +\(r.createdTodos)") { model.activeTab = 2 }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WQTheme.accent)
                }
                if r.createdInspirations > 0 {
                    Button("灵感 +\(r.createdInspirations)") { model.activeTab = 4 }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WQTheme.accent)
                }
                if r.ocrImagesCount > 0 {
                    Text("识图 \(r.ocrImagesCount) 张")
                        .font(.caption)
                        .foregroundStyle(WQTheme.textSecondary)
                }
            }

            if !r.errors.isEmpty {
                Text(r.errors.joined(separator: "\n"))
                    .font(.caption2)
                    .foregroundStyle(WQTheme.coral)
                    .textSelection(.enabled)
            }
        }
        .rexCard(padding: 13, cornerRadius: 14)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: scope == .watched ? "star" : "bubble.left.and.bubble.right")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(WQTheme.textSecondary)

            if model.chats.isEmpty {
                Text("尚未同步微信会话")
                    .font(.subheadline.weight(.semibold))
                Text("点右上角刷新图标直读微信容器，或在「设置」切换账号。")
                    .font(.caption)
                    .foregroundStyle(WQTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("立即扫描") {
                    model.reloadChats(rescanLiveIfNeeded: true)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(WQTheme.accent)
                .foregroundStyle(WQTheme.onAccent)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 4)
            } else if scope == .watched {
                Text("还没有重点关注")
                    .font(.subheadline.weight(.semibold))
                Text("切到「全部会话」点亮常看群聊右侧星标，即可固定在首页。")
                    .font(.caption)
                    .foregroundStyle(WQTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("去全部会话挑选") {
                    withAnimation { scope = .all }
                }
                .font(.subheadline.weight(.semibold))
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

    @ViewBuilder
    private var floatingActionBar: some View {
        if !model.selectedChats.isEmpty {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已选 \(model.selectedChats.count) 个会话")
                        .font(.subheadline.weight(.semibold))
                    Text(model.selectedChats.prefix(2).map(\.name).joined(separator: "、") + (model.selectedChats.count > 2 ? " 等" : ""))
                        .font(.caption2)
                        .foregroundStyle(WQTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    analysisTargets = model.selectedChats
                    showAnalysisSheet = true
                } label: {
                    Text("开始分析")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(WQTheme.accent)
                        .foregroundStyle(WQTheme.onAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(WQTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(WQTheme.hairline, lineWidth: 0.8)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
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

