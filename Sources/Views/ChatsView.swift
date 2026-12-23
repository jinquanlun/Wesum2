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
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(WQTheme.coral)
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
                    Button("待办 +\(r.createdTodos)") { model.activeTab = 1 }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WQTheme.accent)
                }
                if r.createdInspirations > 0 {
                    Button("灵感 +\(r.createdInspirations)") { model.activeTab = 2 }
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

// MARK: - Minimal WeChat × Fomo Chat Row (Zero Badge Clutter)

private struct MinimalChatRow: View {
    let chat: ChatItem
    let isSelected: Bool
    var showCachedBadge: Bool = true
    var showUnreadDot: Bool = true
    let onToggleSelect: () -> Void
    let onToggleWatch: () -> Void
    let onQuickRename: () -> Void
    let onOpenWorkspace: () -> Void
    let onQuickAnalyze: () -> Void
    let onEdit: () -> Void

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
        if showCachedBadge && chat.cachedMessageCount > 0 {
            parts.append("缓存\(chat.cachedMessageCount)")
        }
        if chat.hasCustomAnalysisConfig {
            parts.append("已定制规则")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggleSelect) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(isSelected ? WQTheme.accent : WQTheme.textSecondary.opacity(0.45))
            }
            .buttonStyle(.plain)

            ChatAvatarView(
                name: chat.name,
                category: chat.category,
                isGroup: chat.isGroup,
                isUnrecognized: chat.isUnrecognized,
                size: 42
            )
            .onTapGesture(perform: onOpenWorkspace)

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 5) {
                    if chat.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(WQTheme.accent)
                    }
                    Text(chat.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    if chat.isUnrecognized {
                        Button("点此命名", action: onQuickRename)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(WQTheme.accent)
                            .buttonStyle(.plain)
                        Text("· \(formatCount(chat.messageCount))")
                            .font(.caption)
                            .foregroundStyle(WQTheme.textSecondary)
                    } else {
                        Text(subtitleLine)
                            .font(.caption)
                            .foregroundStyle(WQTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenWorkspace)

            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 5) {
                    if showUnreadDot && chat.hasNewSinceLastRun {
                        Circle()
                            .fill(WQTheme.accent)
                            .frame(width: 5.5, height: 5.5)
                    }
                    if let t = chat.lastMessageTime {
                        Text(shortTime(t))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(WQTheme.textSecondary)
                    }
                }

                Button(action: onToggleWatch) {
                    Image(systemName: chat.watched ? "star.fill" : "star")
                        .font(.system(size: 13.5))
                        .foregroundStyle(chat.watched ? WQTheme.amber : WQTheme.textSecondary.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isSelected ? WQTheme.accent.opacity(0.05) : Color.clear)
        .contextMenu {
            Button("立即分析此会话", systemImage: "sparkles", action: onQuickAnalyze)
            Button("浏览历史记录与问答", systemImage: "clock.arrow.circlepath", action: onOpenWorkspace)
            Button("单会话自定义配置…", systemImage: "slider.horizontal.3", action: onEdit)
            Button("快速重命名", systemImage: "pencil", action: onQuickRename)
            Button(chat.watched ? "取消重点关注" : "设为重点关注", systemImage: chat.watched ? "star.slash" : "star", action: onToggleWatch)
        }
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

// MARK: - Unified Analysis Sheet

struct UnifiedAnalysisSheet: View {
    let chats: [ChatItem]
    let onCompleted: (UnifiedRunReport) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("autoNotifyTodos") private var autoNotifyTodos = true

    @State private var options = AnalysisOptions.fromDefaults()
    @State private var estimate: PipelineEstimate?
    @State private var estimating = false
    @State private var running = false
    @State private var progress = ""
    @State private var errorText: String?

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
                            Text("分析对象（\(chats.count)）")
                                .font(.caption)
                                .foregroundStyle(WQTheme.textSecondary)
                            Text(chats.map(\.name).joined(separator: "、"))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .rexCard(padding: 14, cornerRadius: 14)

                        // Time Range
                        VStack(alignment: .leading, spacing: 10) {
                            Text("时间范围")
                                .font(.caption)
                                .foregroundStyle(WQTheme.textSecondary)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 8) {
                                ForEach(AnalysisRange.allCases) { r in
                                    let active = (options.range == r)
                                    Button {
                                        options.range = r
                                    } label: {
                                        Text(r.rawValue)
                                            .font(.caption.weight(active ? .semibold : .regular))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(active ? WQTheme.accent : WQTheme.surfaceMuted)
                                            .foregroundStyle(active ? WQTheme.onAccent : .primary)
                                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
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

                            HairlineDivider()
                            HStack {
                                Text("单群条数上限")
                                    .font(.subheadline)
                                Spacer()
                                Picker("条数上限", selection: $options.messageCap) {
                                    ForEach(MessageCapOption.allCases) { cap in
                                        Text(cap.label).tag(cap)
                                    }
                                }
                                .pickerStyle(.menu)
                            }
                        }
                        .rexCard(padding: 14, cornerRadius: 14)

                        // Extraction Modules
                        VStack(alignment: .leading, spacing: 12) {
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
                            HairlineDivider()
                            Toggle("提取待办事项 + 提醒", isOn: $options.wantTodos)
                                .font(.subheadline)
                            HairlineDivider()
                            Toggle("提炼灵感笔记 & 链接", isOn: $options.wantInspirations)
                                .font(.subheadline)
                            HairlineDivider()
                            Toggle(isOn: $options.enableImageOCR) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("离线识别图片文字 (OCR)")
                                        .font(.subheadline)
                                    Text("iPhone 本地处理，不上传原图")
                                        .font(.caption2)
                                        .foregroundStyle(WQTheme.textSecondary)
                                }
                            }
                            HairlineDivider()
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
                        .rexCard(padding: 14, cornerRadius: 14)

                        // Estimate
                        if estimating {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(progress.isEmpty ? "正在检索并清洗消息…" : progress)
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .rexCard(padding: 14, cornerRadius: 14)
                        } else if let est = estimate {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(est.activeChats)/\(est.totalChats) 个活跃会话 · \(est.totalMessages) 条消息" + (est.ocrRecognizedImages > 0 ? " · OCR \(est.ocrRecognizedImages) 图" : ""))
                                    .font(.subheadline.weight(.semibold))
                                if est.cappedChatsCount > 0 {
                                    Text("已自动截取其中 \(est.cappedChatsCount) 个超大群最近的 \(options.messageCap.rawValue) 条。")
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.amber)
                                }
                                Text("将发送约 \(est.totalChars) 字符至 \(activeModelLabel)")
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .rexCard(padding: 14, cornerRadius: 14)
                        }

                        if let errorText {
                            Text(errorText)
                                .font(.caption)
                                .foregroundStyle(WQTheme.coral)
                                .rexCard(padding: 14, cornerRadius: 14)
                        }

                        Button {
                            Task { await execute() }
                        } label: {
                            HStack(spacing: 8) {
                                if running {
                                    ProgressView().tint(WQTheme.onAccent)
                                    Text(progress.isEmpty ? "正在分析…" : progress)
                                } else {
                                    Text(estimate?.totalMessages == 0 ? "该时间段没有可读消息" : "开始分析")
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(canExecute ? WQTheme.accent : WQTheme.surfaceMuted)
                            .foregroundStyle(canExecute ? WQTheme.onAccent : WQTheme.textSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .disabled(!canExecute)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("AI 分析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(running)
                }
            }
            .task(id: "\(options.range.rawValue)-\(options.customStart.timeIntervalSince1970)-\(options.customEnd.timeIntervalSince1970)-\(options.messageCap.rawValue)-\(options.enableImageOCR)") {
                await refreshEstimate()
            }
        }
    }

    private var canExecute: Bool {
        !running && !estimating && options.hasAnyTarget && (estimate?.totalMessages ?? 0) > 0
    }

    private func refreshEstimate() async {
        estimating = true
        errorText = nil
        progress = ""
        let targetChats = chats
        let opts = options
        do {
            let est = try await Task.detached(priority: .userInitiated) {
                try Pipelines.prepareUnified(chats: targetChats, options: opts) { msg in
                    Task { @MainActor in progress = msg }
                }
            }.value
            estimate = est
        } catch {
            errorText = error.localizedDescription
        }
        estimating = false
        progress = ""
    }

    private func execute() async {
        guard let est = estimate else { return }
        running = true
        errorText = nil
        defer { running = false; progress = "" }
        do {
            let client = try DeepSeekClient.fromSettings()
            let report = await Pipelines.runUnified(
                estimate: est,
                client: client,
                autoNotifyTodos: autoNotifyTodos
            ) { msg in
                Task { @MainActor in progress = msg }
            }
            onCompleted(report)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Chat Workspace Sheet

private struct ChatWorkspaceSheet: View {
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
                                    .font(.system(size: 10, weight: .semibold))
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

private struct ChatEditResult {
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

private struct ChatEditSheet: View {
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
                    Toggle("重点关注（首页置顶并缓存）", isOn: $watched)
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
            .navigationTitle("会话自定义配置")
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

// MARK: - Global Chats Tab Custom Configuration Sheet

private struct ChatsConfigSheet: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage("chats_defaultScope") private var defaultScopeRaw = ChatDefaultScope.autoWatched.rawValue
    @AppStorage("chats_sortOrder") private var sortOrderRaw = ChatSortOrder.recent.rawValue
    @AppStorage("chats_showHeroCard") private var showHeroCard = true
    @AppStorage("chats_showCachedBadge") private var showCachedBadge = true
    @AppStorage("chats_showUnreadDot") private var showUnreadDot = true
    @AppStorage("chats_customGroups") private var customGroupsRaw = "投研,AI学习,核心项目"

    @AppStorage("chats_defaultRange") private var defaultRangeRaw = AnalysisRange.incremental.rawValue
    @AppStorage("chats_defaultReportMode") private var defaultReportModeRaw = ReportMode.full.rawValue
    @AppStorage("chats_defaultMessageCap") private var defaultMessageCapRaw = MessageCapOption.cap2000.rawValue
    @AppStorage("chats_defaultEnableOCR") private var defaultEnableOCR = true

    @State private var newGroupDraft = ""

    private var groupList: [String] {
        customGroupsRaw
            .components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("列表显示与排序") {
                    Picker("默认进入视图", selection: $defaultScopeRaw) {
                        ForEach(ChatDefaultScope.allCases) { s in
                            Text(s.rawValue).tag(s.rawValue)
                        }
                    }
                    Picker("排序方式", selection: $sortOrderRaw) {
                        ForEach(ChatSortOrder.allCases) { o in
                            Text(o.rawValue).tag(o.rawValue)
                        }
                    }
                    Toggle("显示顶部概览栏", isOn: $showHeroCard)
                        .tint(WQTheme.accent)
                    Toggle("副标题显示已缓存消息数", isOn: $showCachedBadge)
                        .tint(WQTheme.accent)
                    Toggle("显示未分析新消息绿点", isOn: $showUnreadDot)
                        .tint(WQTheme.accent)
                }

                Section {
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
                        TextField("新增自定义分组（如 家人 / 副业）", text: $newGroupDraft)
                        Button("添加") {
                            addGroup()
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WQTheme.accent)
                        .disabled(newGroupDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text("自定义会话分组")
                } footer: {
                    Text("自定义分组会显示在「全部会话」筛选栏中，长按任意会话即可归类。")
                }

                Section("默认 AI 分析偏好") {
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
                    Picker("默认单群条数上限", selection: $defaultMessageCapRaw) {
                        ForEach(MessageCapOption.allCases) { c in
                            Text(c.label).tag(c.rawValue)
                        }
                    }
                    Toggle("默认开启本地离线 OCR", isOn: $defaultEnableOCR)
                        .tint(WQTheme.accent)
                }
            }
            .navigationTitle("会话自定义配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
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
        let list = groupList.filter { $0 != grp }
        customGroupsRaw = list.joined(separator: ",")
    }
}
