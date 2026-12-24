import SwiftUI
import UIKit

// MARK: - Tab 0: 今日 (Home Daily Digest Feed)

struct SummariesView: View {
    @EnvironmentObject var model: AppModel
    @State private var searchText = ""
    @State private var selectedChatFilter = "全部"
    @State private var navigationPath: [SummaryRecord] = []

    private var chatFilterOptions: [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for r in model.summaries {
            if seen.insert(r.chatName).inserted { names.append(r.chatName) }
        }
        return ["全部"] + names
    }

    private var filteredRecords: [SummaryRecord] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.summaries.filter { rec in
            if selectedChatFilter != "全部" && rec.chatName != selectedChatFilter { return false }
            if q.isEmpty { return true }
            return rec.chatName.localizedCaseInsensitiveContains(q)
                || rec.markdown.localizedCaseInsensitiveContains(q)
                || (rec.digest?.headline.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    private struct DateGroup: Identifiable {
        let id: String
        let title: String
        let records: [SummaryRecord]
    }

    private var groupedRecords: [DateGroup] {
        let cal = Calendar.current
        var today: [SummaryRecord] = []
        var yesterday: [SummaryRecord] = []
        var earlier: [SummaryRecord] = []
        for r in filteredRecords {
            if cal.isDateInToday(r.createdAt) {
                today.append(r)
            } else if cal.isDateInYesterday(r.createdAt) {
                yesterday.append(r)
            } else {
                earlier.append(r)
            }
        }
        var out: [DateGroup] = []
        if !today.isEmpty { out.append(DateGroup(id: "today", title: "今天", records: today)) }
        if !yesterday.isEmpty { out.append(DateGroup(id: "yesterday", title: "昨天", records: yesterday)) }
        if !earlier.isEmpty { out.append(DateGroup(id: "earlier", title: "更早", records: earlier)) }
        return out
    }

    private var todayDateLabel: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f.string(from: Date())
    }

    private var syncStatusText: String {
        if model.isSyncingWeChat { return "正在同步微信…" }
        if let t = model.lastSyncedAt {
            let f = RelativeDateTimeFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.unitsStyle = .short
            return "\(f.localizedString(for: t, relativeTo: Date()))已同步"
        }
        return model.chats.isEmpty ? "尚未同步微信" : "已就绪 · \(model.watchedChats.count) 个重点群"
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                RexBackdrop()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if searchText.isEmpty {
                            todayHeroCard
                        }

                        if let report = model.lastRunReport {
                            runResultBanner(report)
                        }

                        if chatFilterOptions.count > 2 {
                            chatFilterBar
                        }

                        if groupedRecords.isEmpty {
                            emptyState
                        } else {
                            ForEach(groupedRecords) { group in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(group.title)
                                        .font(WQFont.meta)
                                        .foregroundStyle(WQTheme.textSecondary)
                                        .padding(.horizontal, 4)

                                    ForEach(group.records) { rec in
                                        let _ = model.avatarVersion
                                        NavigationLink(value: rec) {
                                            EditorialDigestCard(record: rec)
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button("阅读完整日报", systemImage: "doc.text") {
                                                navigationPath.append(rec)
                                            }
                                            Button("复制 Markdown", systemImage: "doc.on.doc") {
                                                UIPasteboard.general.string = "# \(rec.chatName) (\(rec.windowLabel))\n\n\(rec.markdown)"
                                                model.showToast("已复制 Markdown 日报", icon: "doc.on.doc")
                                            }
                                            if let d = rec.digest {
                                                Button("复制分享版 HTML", systemImage: "chevron.left.forwardslash.chevron.right") {
                                                    UIPasteboard.general.string = d.toHTML(chatName: rec.chatName, windowLabel: rec.windowLabel, msgCount: rec.msgCount, createdAt: rec.createdAt)
                                                    model.showToast("已复制 HTML 日报", icon: "globe")
                                                }
                                            }
                                            Button("删除", systemImage: "trash", role: .destructive) {
                                                model.deleteSummary(rec)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 96)
                }
                .refreshable {
                    model.reloadChats(rescanLiveIfNeeded: true, showSuccessToast: true)
                }
            }
            .navigationTitle("今日")
            .searchable(text: $searchText, prompt: "搜索群名、热点、资源或结论")
            .navigationDestination(for: SummaryRecord.self) { rec in
                SummaryDetailView(record: rec)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        model.reloadChats(rescanLiveIfNeeded: true, showSuccessToast: true)
                    } label: {
                        if model.isSyncingWeChat {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .accessibilityLabel("同步微信")

                    SettingsGearButton()
                }
            }
        }
        .onAppear { model.reloadDerivedData() }
        .onChange(of: model.pendingOpenSummaryID) { _, newID in
            guard let id = newID, let rec = model.summaries.first(where: { $0.id == id }) else { return }
            model.pendingOpenSummaryID = nil
            navigationPath = [rec]
        }
    }

    // MARK: - Today Hero Card (Clear Feedforward + Interactive Metrics)

    private var todayHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(todayDateLabel)
                        .font(WQFont.meta)
                        .foregroundStyle(WQTheme.accent)
                    Text(syncStatusText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(WQTheme.textSecondary)
                }
                Spacer()
                if !model.unreviewedOpenTodos.isEmpty {
                    Button {
                        model.activeTab = MainTab.todos.rawValue
                    } label: {
                        RexBadge(text: "\(model.unreviewedOpenTodos.count) 条新待办", icon: "sparkles", color: WQTheme.amber)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Interactive 3-Column Metrics (Every metric navigates cleanly)
            HStack(spacing: 8) {
                interactiveMetric(
                    value: "\(model.openTodoCount)",
                    label: "待处理待办",
                    tint: model.openTodoCount > 0 ? WQTheme.accent : .primary
                ) {
                    model.activeTab = MainTab.todos.rawValue
                }

                interactiveMetric(
                    value: "\(model.chatsWithNewMessages.count)",
                    label: "待更新群聊",
                    tint: model.chatsWithNewMessages.isEmpty ? .primary : WQTheme.amber
                ) {
                    model.activeTab = MainTab.chats.rawValue
                }

                interactiveMetric(
                    value: "\(model.inspirations.count)",
                    label: "灵感沉淀",
                    tint: .primary
                ) {
                    model.activeTab = MainTab.inspirations.rawValue
                }
            }

            // Primary 1-Tap Action + Custom Options Button
            if !model.hasValidLLMConfig {
                Button {
                    model.openSettings()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                        Text("先配置 AI 模型 API Key")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(WQTheme.accent)
                    .foregroundStyle(WQTheme.onAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            } else if model.watchedChats.isEmpty {
                Button {
                    model.activeTab = MainTab.chats.rawValue
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                        Text(model.chats.isEmpty ? "同步并挑选常看群聊" : "去挑选重点关注群聊")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(WQTheme.accent)
                    .foregroundStyle(WQTheme.onAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                let newCount = model.chatsWithNewMessages.count
                let primaryTitle: String = {
                    if model.analysisJob != nil { return "正在后台更新简报…" }
                    if newCount > 0 { return "一键更新重点关注（\(newCount) 群有新消息）" }
                    return "一键分析重点关注（\(model.watchedChats.count) 群）"
                }()

                HStack(spacing: 8) {
                    Button {
                        var opts = AnalysisOptions.fromDefaults()
                        if newCount == 0 && opts.range == .incremental {
                            opts.range = .day
                        }
                        model.startAnalysis(chats: model.watchedChats, options: opts)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 14, weight: .semibold))
                            Text(primaryTitle)
                                .font(.system(size: 14.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(model.analysisJob != nil ? WQTheme.surfaceMuted : WQTheme.accent)
                        .foregroundStyle(model.analysisJob != nil ? WQTheme.textSecondary : WQTheme.onAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.analysisJob != nil)

                    Button {
                        model.openCustomAnalysis(for: model.watchedChats)
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(WQTheme.accent)
                            .frame(width: 44, height: 44)
                            .background(WQTheme.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.analysisJob != nil)
                    .accessibilityLabel("自定义分析范围与选项")
                }
            }
        }
        .rexCard(padding: 16, cornerRadius: 18)
    }

    private func interactiveMetric(value: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(value)
                    .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(WQTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(WQTheme.surfaceMuted.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Positive Ending Run Report Banner (Book 2 Ch.7 Rule #6)

    private func runResultBanner(_ r: UnifiedRunReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: r.errors.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.errors.isEmpty ? WQTheme.accent : WQTheme.amber)
                Text("本次已提炼 \(r.processedChats) 个群聊")
                    .font(.system(size: 14.5, weight: .semibold))
                Spacer()
                Button {
                    withAnimation { model.lastRunReport = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WQTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                if r.createdSummaries > 0 {
                    Button {
                        if let firstID = r.createdSummaryIDs.first,
                           let rec = model.summaries.first(where: { $0.id == firstID }) {
                            navigationPath.append(rec)
                        }
                        model.lastRunReport = nil
                    } label: {
                        Text("立即阅读新日报 (\(r.createdSummaries))")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6.5)
                            .background(WQTheme.accent)
                            .foregroundStyle(WQTheme.onAccent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if r.createdTodos > 0 {
                    Button("待办 +\(r.createdTodos)") {
                        model.activeTab = MainTab.todos.rawValue
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WQTheme.accent)
                }
                if r.createdInspirations > 0 {
                    Button("灵感 +\(r.createdInspirations)") {
                        model.activeTab = MainTab.inspirations.rawValue
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WQTheme.accent)
                }
            }

            let extras: [String] = [
                r.ocrImagesCount > 0 ? "识图 \(r.ocrImagesCount) 张" : nil,
                r.parsedDocumentsCount > 0 ? "文档 \(r.parsedDocumentsCount) 份" : nil,
                r.fetchedLinksCount > 0 ? "网页 \(r.fetchedLinksCount) 篇" : nil,
                r.skippedLowSignalChats > 0 ? "省流略过 \(r.skippedLowSignalChats) 闲聊群" : nil,
                r.savedCharsEstimate >= 800 ? "压缩约 \(r.savedCharsEstimate / 1000)k 字符" : nil
            ].compactMap { $0 }
            if !extras.isEmpty {
                Text(extras.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(WQTheme.textSecondary)
            }

            if !r.errors.isEmpty {
                Text(r.errors.joined(separator: "\n"))
                    .font(.caption)
                    .foregroundStyle(WQTheme.coral)
                    .textSelection(.enabled)
            }
        }
        .rexCard(padding: 14, cornerRadius: 15)
    }

    private var chatFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chatFilterOptions, id: \.self) { name in
                    let active = (selectedChatFilter == name)
                    Button {
                        withAnimation(.snappy(duration: 0.18)) { selectedChatFilter = name }
                    } label: {
                        Text(name)
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6.5)
                            .background(active ? WQTheme.accent.opacity(0.14) : WQTheme.cardBackground)
                            .foregroundStyle(active ? WQTheme.accent : WQTheme.textSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(active ? WQTheme.accent.opacity(0.3) : WQTheme.hairline, lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sun.max")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(WQTheme.accent)
            Text("今天的群聊简报还空着")
                .font(WQFont.title)
            Text("点上方「一键更新重点关注」，几秒内将冗长群聊提炼为清晰热点、待办与灵感。")
                .font(.system(size: 13.5))
                .foregroundStyle(WQTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 38)
        .rexCard(padding: 20, cornerRadius: 18)
    }
}

// MARK: - Editorial Daily Report Preview Card

struct EditorialDigestCard: View {
    let record: SummaryRecord

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    private func footerSummary(_ d: SummaryDigest) -> String {
        var parts: [String] = []
        if !d.topics.isEmpty { parts.append("\(d.topics.count) 热点") }
        if !d.resources.isEmpty { parts.append("\(d.resources.count) 资源") }
        if !d.decisions.isEmpty { parts.append("\(d.decisions.count) 决策") }
        if let top = d.topSpeakers.first { parts.append("话唠 \(top.name)") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ChatAvatarView(
                    name: record.chatName,
                    category: .group,
                    isGroup: true,
                    seed: record.chatID,
                    size: 34
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(record.chatName)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(record.windowLabel) · \(record.msgCount)条 · \(Self.fmt.string(from: record.createdAt))")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(WQTheme.textSecondary)
                }

                Spacer()

                if let mood = record.digest?.moodTag, !mood.isEmpty {
                    RexBadge(text: mood, color: WQTheme.accent)
                }
            }

            if let d = record.digest {
                Text(d.headline)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(3.5)

                if !d.topics.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(d.topics.prefix(3).enumerated()), id: \.offset) { _, t in
                            HStack(alignment: .top, spacing: 8) {
                                Circle()
                                    .fill(WQTheme.accent)
                                    .frame(width: 5, height: 5)
                                    .padding(.top, 6.5)
                                Text(t.title + ((t.conclusion?.isEmpty == false) ? " — \(t.conclusion!)" : ""))
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(WQTheme.textSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                    }
                }

                let foot = footerSummary(d)
                if !foot.isEmpty {
                    HairlineDivider()
                    HStack {
                        Text(foot)
                            .font(.system(size: 12))
                            .foregroundStyle(WQTheme.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(WQTheme.textSecondary.opacity(0.6))
                    }
                }
            } else {
                MarkdownBlocksView(markdown: String(record.markdown.prefix(220)))
                    .lineLimit(4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .rexCard(padding: 16, cornerRadius: 16)
    }
}

// MARK: - Editorial Daily Report Reader (NavigationLink Push + Sticky Anchors + Cross-Module Actions + Share Image)

struct SummaryDetailView: View {
    let record: SummaryRecord

    @EnvironmentObject var model: AppModel
    @State private var savedKeys: Set<String> = []
    @State private var renderedShareImage: UIImage?
    @State private var showingShareSheet = false

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    private struct SectionAnchor: Identifiable {
        let id: String
        let title: String
    }

    private func anchors(for d: SummaryDigest) -> [SectionAnchor] {
        var list: [SectionAnchor] = []
        if !d.topics.isEmpty { list.append(.init(id: "topics", title: "热点")) }
        if !d.resources.isEmpty { list.append(.init(id: "resources", title: "资源")) }
        if !d.importantMessages.isEmpty { list.append(.init(id: "important", title: "重要")) }
        if !d.decisions.isEmpty { list.append(.init(id: "decisions", title: "决策")) }
        if !d.openQuestions.isEmpty { list.append(.init(id: "open", title: "待确认")) }
        if !d.dialogues.isEmpty { list.append(.init(id: "dialogues", title: "金句")) }
        if !d.qaPairs.isEmpty { list.append(.init(id: "qa", title: "问答")) }
        if !d.topSpeakers.isEmpty || d.nightOwl != nil { list.append(.init(id: "speakers", title: "榜单")) }
        if !d.wordCloud.isEmpty { list.append(.init(id: "words", title: "词云")) }
        return list
    }

    var body: some View {
        ZStack {
            RexBackdrop()

            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    if let d = record.digest {
                        let list = anchors(for: d)
                        if list.count > 2 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(list) { a in
                                        Button {
                                            withAnimation(.snappy(duration: 0.25)) {
                                                proxy.scrollTo(a.id, anchor: .top)
                                            }
                                        } label: {
                                            Text(a.title)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 5.5)
                                                .background(WQTheme.cardBackground)
                                                .foregroundStyle(.primary)
                                                .clipShape(Capsule())
                                                .overlay(Capsule().strokeBorder(WQTheme.hairline, lineWidth: 0.6))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                            }
                            .background(WQTheme.pageBackground)
                            HairlineDivider()
                        }
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if let d = record.digest {
                                structuredDigestContent(d)
                            } else {
                                VStack(alignment: .leading, spacing: 12) {
                                    Text("\(record.windowLabel) · \(record.msgCount) 条消息 · \(Self.fmt.string(from: record.createdAt))")
                                        .font(WQFont.meta)
                                        .foregroundStyle(WQTheme.textSecondary)
                                    HairlineDivider()
                                    MarkdownBlocksView(markdown: record.markdown)
                                }
                                .rexCard(padding: 16, cornerRadius: 16)
                            }

                            // Cross-module CTA: Continue asking AI about this chat
                            if let chat = model.chats.first(where: { $0.id == record.chatID }) {
                                Button {
                                    model.openQA(for: chat)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "bubble.left.and.text.bubble.right.fill")
                                            .foregroundStyle(WQTheme.accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("对这篇日报有疑问？")
                                                .font(.system(size: 14.5, weight: .semibold))
                                                .foregroundStyle(.primary)
                                            Text("基于原文记录继续向 AI 追问「\(record.chatName)」")
                                                .font(.system(size: 12))
                                                .foregroundStyle(WQTheme.textSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(WQTheme.accent)
                                    }
                                    .rexCard(padding: 15, cornerRadius: 16)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(16)
                        .padding(.bottom, 88)
                    }
                }
            }
        }
        .navigationTitle(record.chatName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    if record.digest != nil {
                        Button("生成分享长图", systemImage: "photo") {
                            renderAndShareCardImage()
                        }
                    }
                    Button("复制 Markdown", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = "# \(record.chatName) (\(record.windowLabel))\n\n\(record.markdown)"
                        model.showToast("已复制 Markdown 日报", icon: "doc.on.doc")
                    }
                    if let d = record.digest {
                        Button("复制分享版 HTML", systemImage: "globe") {
                            UIPasteboard.general.string = d.toHTML(chatName: record.chatName, windowLabel: record.windowLabel, msgCount: record.msgCount, createdAt: record.createdAt)
                            model.showToast("已复制独立 HTML 页面代码", icon: "globe")
                        }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .sheet(isPresented: $showingShareSheet) {
            if let img = renderedShareImage {
                ActivityShareSheet(items: [img])
            }
        }
    }

    @MainActor
    private func renderAndShareCardImage() {
        guard let d = record.digest else { return }
        let poster = DigestSharePosterView(record: record, digest: d)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3.0
        if let uiImage = renderer.uiImage {
            renderedShareImage = uiImage
            showingShareSheet = true
        } else {
            model.showToast("生成长图失败，请改用复制分享", icon: "exclamationmark.triangle", isError: true)
        }
    }

    @ViewBuilder
    private func structuredDigestContent(_ d: SummaryDigest) -> some View {
        // 1. Magazine Header
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RexBadge(text: d.moodTag, color: WQTheme.accent)
                Text("\(record.windowLabel) · \(record.msgCount)条" + (d.activeUserCount.map { " · \($0)人发言" } ?? ""))
                    .font(WQFont.meta)
                    .foregroundStyle(WQTheme.textSecondary)
            }

            Text(d.headline)
                .font(.system(size: 20, weight: .bold))
                .lineSpacing(4)

            if let span = d.timeSpan, !span.isEmpty {
                Text("统计时段 \(span)")
                    .font(WQFont.micro)
                    .foregroundStyle(WQTheme.textSecondary)
            } else if let s = record.rangeStart, let e = record.rangeEnd {
                Text("\(Self.fmt.string(from: s)) — \(Self.fmt.string(from: e))")
                    .font(WQFont.micro)
                    .foregroundStyle(WQTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .rexCard(padding: 18, cornerRadius: 16)

        // 2. Topic Heat
        let heatedTopics = d.topics.filter { ($0.heatPercent ?? 0) > 0 }
        if !heatedTopics.isEmpty {
            sectionBlock(title: "话题热度") {
                VStack(spacing: 12) {
                    ForEach(Array(heatedTopics.enumerated()), id: \.offset) { idx, t in
                        HeatProgressBar(
                            title: t.title,
                            percent: t.heatPercent ?? 20,
                            countText: t.mentionCount.map { "\($0)条" },
                            color: idx == 0 ? WQTheme.accent : WQTheme.accent.opacity(max(0.4, 0.85 - Double(idx) * 0.14))
                        )
                    }
                }
                .rexCard(padding: 16, cornerRadius: 16)
            }
        }

        // 3. Hot Topics
        if !d.topics.isEmpty {
            sectionBlock(title: "讨论热点（\(d.topics.count)）") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.topics.enumerated()), id: \.offset) { idx, topic in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(idx + 1).")
                                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                                    .foregroundStyle(WQTheme.accent)
                                Text(topic.title)
                                    .font(WQFont.title)
                                Spacer()
                                if let cat = topic.category, !cat.isEmpty {
                                    Text(cat)
                                        .font(WQFont.micro)
                                        .foregroundStyle(WQTheme.textSecondary)
                                }
                            }

                            Text(topic.detail)
                                .font(WQFont.body)
                                .foregroundStyle(.primary.opacity(0.9))
                                .lineSpacing(4)
                                .textSelection(.enabled)

                            if let conc = topic.conclusion, !conc.isEmpty {
                                HStack(alignment: .top, spacing: 6) {
                                    Text("结论")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(WQTheme.accent)
                                        .padding(.top, 1)
                                    Text(conc)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(.primary)
                                        .lineSpacing(3)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(WQTheme.accentSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }

                            if let quote = topic.quote, !quote.isEmpty {
                                Text("“\(quote)”")
                                    .font(.system(size: 13))
                                    .foregroundStyle(WQTheme.textSecondary)
                                    .lineSpacing(2.5)
                                    .textSelection(.enabled)
                            }

                            if !topic.participants.isEmpty || !topic.keywords.isEmpty {
                                let meta = [
                                    topic.participants.isEmpty ? nil : topic.participants.joined(separator: "、"),
                                    topic.keywords.isEmpty ? nil : topic.keywords.map { "#\($0)" }.joined(separator: " ")
                                ].compactMap { $0 }.joined(separator: "  ·  ")
                                Text(meta)
                                    .font(WQFont.micro)
                                    .foregroundStyle(WQTheme.textSecondary.opacity(0.85))
                            }
                        }
                        .padding(16)
                        if idx < d.topics.count - 1 {
                            HairlineDivider(leadingInset: 16)
                        }
                    }
                }
                .background(WQTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
            }
            .id("topics")
        }

        // 4. Resources (with 1-Tap Save to Inspiration!)
        if !d.resources.isEmpty {
            sectionBlock(title: "实用教程与资源（\(d.resources.count)）") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.resources.enumerated()), id: \.element.id) { idx, r in
                        let saveKey = "res_\(r.id)"
                        let isSaved = savedKeys.contains(saveKey)
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                RexBadge(text: r.type, color: WQTheme.accent)
                                Text(r.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .lineLimit(2)
                                Spacer()
                                Button {
                                    saveResourceAsInspiration(r, key: saveKey)
                                } label: {
                                    Label(isSaved ? "已存" : "存灵感", systemImage: isSaved ? "checkmark.circle.fill" : "plus.circle")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(isSaved ? WQTheme.textSecondary : WQTheme.accent)
                                }
                                .buttonStyle(.plain)
                                .disabled(isSaved)
                            }
                            Text("\(r.sharer)：\(r.summary)")
                                .font(.system(size: 13.5))
                                .foregroundStyle(WQTheme.textSecondary)
                                .lineSpacing(3)
                            ForEach(r.keyPoints, id: \.self) { pt in
                                Text("· \(pt)")
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(.primary.opacity(0.88))
                            }
                            if let u = r.url, let url = URL(string: u) {
                                Link(destination: url) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.up.right")
                                            .font(.caption2.weight(.semibold))
                                        Text(u)
                                            .font(.system(size: 12.5))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(WQTheme.accent)
                                }
                            }
                        }
                        .padding(16)
                        if idx < d.resources.count - 1 {
                            HairlineDivider(leadingInset: 16)
                        }
                    }
                }
                .background(WQTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
            }
            .id("resources")
        }

        // 5. Important Messages
        if !d.importantMessages.isEmpty {
            sectionBlock(title: "重要消息") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.importantMessages.enumerated()), id: \.element.id) { idx, m in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                RexBadge(text: m.kind, color: m.priority == "high" ? WQTheme.coral : WQTheme.amber)
                                Text(m.sender).font(.system(size: 13, weight: .semibold))
                                Spacer()
                                if let tm = m.time, !tm.isEmpty {
                                    Text(tm).font(WQFont.micro).foregroundStyle(WQTheme.textSecondary)
                                }
                            }
                            Text(m.content).font(WQFont.body).lineSpacing(3)
                        }
                        .padding(16)
                        if idx < d.importantMessages.count - 1 {
                            HairlineDivider(leadingInset: 16)
                        }
                    }
                }
                .background(WQTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
            }
            .id("important")
        }

        // 6. Decisions & Open Questions (with 1-Tap Turn to Todo!)
        if !d.decisions.isEmpty {
            sectionBlock(title: "已拍板决策") {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(d.decisions.enumerated()), id: \.offset) { _, dec in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(WQTheme.accent)
                                .padding(.top, 4)
                            Text(dec).font(WQFont.body).lineSpacing(3)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rexCard(padding: 16, cornerRadius: 16)
            }
            .id("decisions")
        }

        if !d.openQuestions.isEmpty {
            sectionBlock(title: "悬而未决") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(d.openQuestions.enumerated()), id: \.offset) { idx, q in
                        let key = "open_\(idx)"
                        let added = savedKeys.contains(key)
                        HStack(alignment: .top, spacing: 8) {
                            Circle().fill(WQTheme.amber).frame(width: 6, height: 6).padding(.top, 7)
                            Text(q).font(WQFont.body).lineSpacing(3)
                            Spacer(minLength: 6)
                            Button {
                                createTodoFromOpenQuestion(q, key: key)
                            } label: {
                                Text(added ? "已转待办" : "转待办")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(added ? WQTheme.textSecondary : WQTheme.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(added ? WQTheme.surfaceMuted : WQTheme.accentSoft)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(added)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rexCard(padding: 16, cornerRadius: 16)
            }
            .id("open")
        }

        // 7. Fun Dialogues / Quotes (with 1-Tap Save to Inspiration!)
        if !d.dialogues.isEmpty {
            sectionBlock(title: "有趣对话与金句") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.dialogues.enumerated()), id: \.element.id) { idx, dq in
                        let key = "dq_\(dq.id)"
                        let saved = savedKeys.contains(key)
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(dq.lines, id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .lineSpacing(2.5)
                            }
                            HStack {
                                Text(dq.highlight)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(WQTheme.accent)
                                Spacer()
                                Button {
                                    saveDialogueAsInspiration(dq, key: key)
                                } label: {
                                    Label(saved ? "已存" : "存金句", systemImage: saved ? "checkmark.circle.fill" : "plus.circle")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(saved ? WQTheme.textSecondary : WQTheme.accent)
                                }
                                .buttonStyle(.plain)
                                .disabled(saved)
                            }
                        }
                        .padding(16)
                        if idx < d.dialogues.count - 1 {
                            HairlineDivider(leadingInset: 16)
                        }
                    }
                }
                .background(WQTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
            }
            .id("dialogues")
        }

        // 8. Q&A Pairs
        if !d.qaPairs.isEmpty {
            sectionBlock(title: "群内问答") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.qaPairs.enumerated()), id: \.element.id) { idx, qa in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Q · \(qa.asker)：\(qa.question)")
                                .font(.system(size: 14.5, weight: .semibold))
                            Text("A · \(qa.responder)：\(qa.answer)")
                                .font(.system(size: 13.5))
                                .foregroundStyle(WQTheme.textSecondary)
                                .lineSpacing(3)
                        }
                        .padding(16)
                        if idx < d.qaPairs.count - 1 {
                            HairlineDivider(leadingInset: 16)
                        }
                    }
                }
                .background(WQTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
            }
            .id("qa")
        }

        // 9. Top Speakers + Night Owl
        if !d.topSpeakers.isEmpty || d.nightOwl != nil {
            VStack(alignment: .leading, spacing: 16) {
                if !d.topSpeakers.isEmpty {
                    sectionBlock(title: "话唠榜") {
                        VStack(spacing: 0) {
                            ForEach(Array(d.topSpeakers.enumerated()), id: \.offset) { idx, sp in
                                HStack(alignment: .center, spacing: 12) {
                                    Text("\(idx + 1)")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .frame(width: 24, height: 24)
                                        .background(idx == 0 ? WQTheme.accent : WQTheme.surfaceMuted)
                                        .foregroundStyle(idx == 0 ? WQTheme.onAccent : WQTheme.textSecondary)
                                        .clipShape(Circle())

                                    VStack(alignment: .leading, spacing: 2) {
                                        let displaySpeaker = sp.name.trimmingCharacters(in: .whitespacesAndNewlines)
                                        Text(displaySpeaker.isEmpty ? "匿名群友" : displaySpeaker)
                                            .font(.system(size: 14.5, weight: .semibold))
                                        let note = (sp.traits + sp.words.map { "“\($0)”" }).joined(separator: " · ")
                                        if !note.isEmpty {
                                            Text(note).font(WQFont.micro).foregroundStyle(WQTheme.textSecondary).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Text("\(sp.count) 条")
                                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(idx == 0 ? WQTheme.accent : WQTheme.textSecondary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                if idx < d.topSpeakers.count - 1 {
                                    HairlineDivider(leadingInset: 52)
                                }
                            }
                        }
                        .background(WQTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
                    }
                }

                if let owl = d.nightOwl {
                    sectionBlock(title: "熬夜冠军 (23:00–06:00)") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("👑 \(owl.name)")
                                    .font(.system(size: 15, weight: .bold))
                                Text(owl.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(WQTheme.amber)
                                Spacer()
                                Text("最晚 \(owl.latestTime) · \(owl.lateCount)条")
                                    .font(WQFont.micro.monospacedDigit())
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                            if !owl.lastMessage.isEmpty {
                                Text("“\(owl.lastMessage)”")
                                    .font(.system(size: 13))
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .rexCard(padding: 16, cornerRadius: 16)
                    }
                }
            }
            .id("speakers")
        }

        // 10. Word Cloud
        if !d.wordCloud.isEmpty {
            sectionBlock(title: "热门词云") {
                WrapFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(d.wordCloud) { item in
                        let w = max(1, min(5, item.weight))
                        let fontSize: CGFloat = 12 + CGFloat(w) * 1.6
                        Text(item.word)
                            .font(.system(size: fontSize, weight: w >= 4 ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background(w >= 4 ? WQTheme.accent.opacity(0.13) : WQTheme.surfaceMuted)
                            .foregroundStyle(w >= 4 ? WQTheme.accent : .primary)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rexCard(padding: 16, cornerRadius: 16)
            }
            .id("words")
        }
    }

    private func saveResourceAsInspiration(_ r: SummaryDigest.ResourceItem, key: String) {
        let contentParts = [r.summary] + r.keyPoints.map { "• \($0)" }
        let card = InspirationCard(
            id: UUID().uuidString,
            chatID: record.chatID,
            chatName: record.chatName,
            title: r.title,
            content: contentParts.joined(separator: "\n"),
            category: "资料/链接",
            tags: [r.type],
            sourceURL: r.url,
            sourceSender: r.sharer,
            sourceQuote: r.summary,
            starred: false,
            msgTime: record.rangeEnd ?? record.createdAt,
            createdAt: Date()
        )
        savedKeys.insert(key)
        model.saveInspiration(card)
    }

    private func saveDialogueAsInspiration(_ dq: SummaryDigest.DialogueQuote, key: String) {
        let card = InspirationCard(
            id: UUID().uuidString,
            chatID: record.chatID,
            chatName: record.chatName,
            title: String(dq.highlight.prefix(24)),
            content: dq.lines.joined(separator: "\n"),
            category: "生活/金句",
            tags: ["金句"],
            sourceURL: nil,
            sourceSender: record.chatName,
            sourceQuote: dq.lines.first ?? dq.highlight,
            starred: false,
            msgTime: record.rangeEnd ?? record.createdAt,
            createdAt: Date()
        )
        savedKeys.insert(key)
        model.saveInspiration(card)
    }

    private func createTodoFromOpenQuestion(_ q: String, key: String) {
        let item = TodoItem(
            id: UUID().uuidString,
            chatID: record.chatID,
            chatName: record.chatName,
            title: String(q.prefix(32)),
            detail: q,
            owner: "我",
            priority: .medium,
            status: .open,
            dueAt: nil,
            remindAt: nil,
            notificationID: nil,
            sourceSender: "群日报 · 悬而未决",
            sourceQuote: q,
            msgTime: record.rangeEnd ?? record.createdAt,
            isReviewed: true,
            createdAt: Date()
        )
        savedKeys.insert(key)
        model.updateTodo(item)
        model.successHapticTick += 1
        model.showToast("已转为待办事项", icon: "checklist")
    }

    private func sectionBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(WQFont.meta)
                .foregroundStyle(WQTheme.textSecondary)
                .padding(.horizontal, 4)
            content()
        }
    }
}

// MARK: - Editorial Magazine Share Poster (Book 3 Reflective Level)

private struct DigestSharePosterView: View {
    let record: SummaryRecord
    let digest: SummaryDigest

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("WESUM · 群聊日报")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(Color(red: 0.027, green: 0.757, blue: 0.376))
                Spacer()
                Text(Self.fmt.string(from: record.createdAt))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.gray)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(record.chatName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.gray)
                Text(digest.headline)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(Color.black)
                    .lineSpacing(4)
                Text("\(digest.moodTag) · \(record.windowLabel) · \(record.msgCount) 条消息" + (digest.activeUserCount.map { " · \($0) 人发言" } ?? ""))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.gray)
            }

            Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)

            if !digest.topics.isEmpty {
                VStack(alignment: .leading, spacing: 11) {
                    Text("核心热点")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(red: 0.027, green: 0.757, blue: 0.376))
                    ForEach(Array(digest.topics.prefix(4).enumerated()), id: \.offset) { idx, t in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(idx + 1). \(t.title)")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.black)
                            Text(t.conclusion ?? t.detail)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color.black.opacity(0.72))
                                .lineLimit(3)
                                .lineSpacing(2.5)
                        }
                    }
                }
            }

            if !digest.decisions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已拍板决策")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(red: 0.027, green: 0.757, blue: 0.376))
                    ForEach(Array(digest.decisions.prefix(3).enumerated()), id: \.offset) { _, dec in
                        Text("✓ \(dec)")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.black.opacity(0.82))
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.027, green: 0.757, blue: 0.376).opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let owl = digest.nightOwl {
                HStack {
                    Text("👑 熬夜冠军：\(owl.name)（\(owl.latestTime)）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.75))
                    Spacer()
                }
            }

            Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)

            HStack {
                Text("Generated locally by Wesum")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gray)
                Spacer()
            }
        }
        .padding(24)
        .frame(width: 390)
        .background(Color.white)
    }
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
