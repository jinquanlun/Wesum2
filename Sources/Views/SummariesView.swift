import SwiftUI

struct SummariesView: View {
    @EnvironmentObject var model: AppModel
    @State private var searchText = ""
    @State private var selectedChatFilter = "全部"
    @State private var activeRecord: SummaryRecord?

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

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                ScrollView {
                    LazyVStack(spacing: 12) {
                        if chatFilterOptions.count > 2 {
                            chatFilterBar
                        }

                        if filteredRecords.isEmpty {
                            emptyState
                        } else {
                            ForEach(filteredRecords) { rec in
                                EditorialDigestCard(
                                    record: rec,
                                    onOpen: { activeRecord = rec },
                                    onDelete: { model.deleteSummary(rec) }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("日报")
            .settingsToolbarButton()
            .searchable(text: $searchText, prompt: "搜索群名、议题、资源或结论")
            .sheet(item: $activeRecord) { rec in
                SummaryDetailSheet(record: rec)
            }
        }
        .onAppear { model.reloadDerivedData() }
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
                            .font(.caption.weight(active ? .semibold : .regular))
                            .lineLimit(1)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(active ? WQTheme.accent.opacity(0.14) : Color.clear)
                            .foregroundStyle(active ? WQTheme.accent : WQTheme.textSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(WQTheme.textSecondary)
            Text("还没有群聊日报")
                .font(.subheadline.weight(.semibold))
            Text("在「会话」页勾选聊天或一键分析，即可生成结构化群聊日报。")
                .font(.caption)
                .foregroundStyle(WQTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button("去会话页选择并分析") {
                model.activeTab = 0
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 8.5)
            .background(WQTheme.brand)
            .foregroundStyle(WQTheme.onAccent)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .rexCard(padding: 18, cornerRadius: 16)
    }
}

// MARK: - Editorial Daily Report Preview Card

private struct EditorialDigestCard: View {
    let record: SummaryRecord
    let onOpen: () -> Void
    let onDelete: () -> Void

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    private func footerSummary(_ d: SummaryDigest) -> String {
        var parts: [String] = []
        if !d.topics.isEmpty { parts.append("\(d.topics.count) 热点") }
        if !d.resources.isEmpty { parts.append("\(d.resources.count) 资源") }
        if !d.qaPairs.isEmpty { parts.append("\(d.qaPairs.count) 问答") }
        if !d.decisions.isEmpty { parts.append("\(d.decisions.count) 决策") }
        if let top = d.topSpeakers.first { parts.append("话唠 \(top.name)") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 11) {
                // Clean header line
                HStack(spacing: 8) {
                    Text(record.chatName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let mood = record.digest?.moodTag, !mood.isEmpty {
                        Text(mood)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(WQTheme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(WQTheme.accent.opacity(0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Spacer()
                    Text(Self.fmt.string(from: record.createdAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(WQTheme.textSecondary)
                }

                if let d = record.digest {
                    Text(d.headline)
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(3)

                    if !d.topics.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(d.topics.prefix(3).enumerated()), id: \.offset) { _, t in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(WQTheme.accent)
                                        .frame(width: 4.5, height: 4.5)
                                        .padding(.top, 6)
                                    Text(t.title + ((t.conclusion?.isEmpty == false) ? " — \(t.conclusion!)" : ""))
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }

                    HairlineDivider()

                    HStack {
                        Text("\(record.windowLabel) · \(record.msgCount)条")
                            .font(.caption2)
                            .foregroundStyle(WQTheme.textSecondary)
                        Spacer()
                        let foot = footerSummary(d)
                        if !foot.isEmpty {
                            Text(foot)
                                .font(.caption2)
                                .foregroundStyle(WQTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                } else {
                    MarkdownBlocksView(markdown: String(record.markdown.prefix(240)))
                        .lineLimit(4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .rexCard(padding: 16, cornerRadius: 16)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("阅读完整日报", systemImage: "doc.text", action: onOpen)
            Button("复制 Markdown", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = "# \(record.chatName) (\(record.windowLabel))\n\n\(record.markdown)"
            }
            if let d = record.digest {
                Button("复制 HTML 日报", systemImage: "chevron.left.forwardslash.chevron.right") {
                    UIPasteboard.general.string = d.toHTML(chatName: record.chatName, windowLabel: record.windowLabel, msgCount: record.msgCount, createdAt: record.createdAt)
                }
            }
            Button("删除", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Editorial Daily Report Reader

struct SummaryDetailSheet: View {
    let record: SummaryRecord
    @Environment(\.dismiss) private var dismiss
    @State private var copiedLabel: String?

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let copiedLabel {
                            Text(copiedLabel)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(WQTheme.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .rexCard(padding: 11, cornerRadius: 12)
                        }

                        if let d = record.digest {
                            structuredDigestContent(d)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("\(record.windowLabel) · \(record.msgCount) 条消息 · \(Self.fmt.string(from: record.createdAt))")
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.textSecondary)
                                HairlineDivider()
                                MarkdownBlocksView(markdown: record.markdown)
                            }
                            .rexCard(padding: 16, cornerRadius: 16)
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle(record.chatName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("复制 Markdown", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = "# \(record.chatName) (\(record.windowLabel))\n\n\(record.markdown)"
                            copiedLabel = "已复制 Markdown 日报"
                        }
                        if let d = record.digest {
                            Button("复制分享版 HTML", systemImage: "globe") {
                                UIPasteboard.general.string = d.toHTML(chatName: record.chatName, windowLabel: record.windowLabel, msgCount: record.msgCount, createdAt: record.createdAt)
                                copiedLabel = "已复制独立 HTML 页面代码"
                            }
                        }
                    } label: {
                        Text("复制")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: "# \(record.chatName) (\(record.windowLabel))\n\n\(record.markdown)") {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func structuredDigestContent(_ d: SummaryDigest) -> some View {
        // 1. Magazine Header
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(d.moodTag)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WQTheme.accent)
                Text("· \(record.windowLabel) · \(record.msgCount)条" + (d.activeUserCount.map { " · \($0)人发言" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(WQTheme.textSecondary)
            }

            Text(d.headline)
                .font(.system(size: 20, weight: .bold))
                .lineSpacing(3.5)

            if let span = d.timeSpan, !span.isEmpty {
                Text("统计时段 \(span)")
                    .font(.caption2)
                    .foregroundStyle(WQTheme.textSecondary)
            } else if let s = record.rangeStart, let e = record.rangeEnd {
                Text("\(Self.fmt.string(from: s)) — \(Self.fmt.string(from: e))")
                    .font(.caption2)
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

        // 3. Hot Topics (Single Clean Card Separated by Hairlines)
        if !d.topics.isEmpty {
            sectionBlock(title: "讨论热点（\(d.topics.count)）") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.topics.enumerated()), id: \.offset) { idx, topic in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(idx + 1).")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(WQTheme.accent)
                                Text(topic.title)
                                    .font(.system(size: 16, weight: .semibold))
                                Spacer()
                                if let cat = topic.category, !cat.isEmpty {
                                    Text(cat)
                                        .font(.caption2)
                                        .foregroundStyle(WQTheme.textSecondary)
                                }
                            }

                            Text(topic.detail)
                                .font(.subheadline)
                                .foregroundStyle(.primary.opacity(0.88))
                                .lineSpacing(4)
                                .textSelection(.enabled)

                            if let conc = topic.conclusion, !conc.isEmpty {
                                HStack(alignment: .top, spacing: 6) {
                                    Text("结论")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(WQTheme.accent)
                                        .padding(.top, 1)
                                    Text(conc)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(WQTheme.accent.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }

                            if let quote = topic.quote, !quote.isEmpty {
                                Text("“\(quote)”")
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.textSecondary)
                                    .textSelection(.enabled)
                            }

                            if !topic.participants.isEmpty || !topic.keywords.isEmpty {
                                let meta = [
                                    topic.participants.isEmpty ? nil : topic.participants.joined(separator: "、"),
                                    topic.keywords.isEmpty ? nil : topic.keywords.map { "#\($0)" }.joined(separator: " ")
                                ].compactMap { $0 }.joined(separator: "  ·  ")
                                Text(meta)
                                    .font(.caption2)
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
        }

        // 4. Tutorials & Resource Shares
        if !d.resources.isEmpty {
            sectionBlock(title: "实用教程与资源（\(d.resources.count)）") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.resources.enumerated()), id: \.element.id) { idx, r in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(r.type)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(WQTheme.accent)
                                Text(r.title)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(r.sharer)
                                    .font(.caption2)
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                            Text(r.summary)
                                .font(.caption)
                                .foregroundStyle(WQTheme.textSecondary)
                            ForEach(r.keyPoints, id: \.self) { pt in
                                Text("· \(pt)")
                                    .font(.caption)
                                    .foregroundStyle(.primary.opacity(0.86))
                            }
                            if let u = r.url, let url = URL(string: u) {
                                Link(destination: url) {
                                    Text(u)
                                        .font(.caption)
                                        .foregroundStyle(WQTheme.accent)
                                        .lineLimit(1)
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
        }

        // 5. Important Messages
        if !d.importantMessages.isEmpty {
            sectionBlock(title: "重要消息") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.importantMessages.enumerated()), id: \.element.id) { idx, m in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(m.kind)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(m.priority == "high" ? WQTheme.coral : WQTheme.amber)
                                Text(m.sender).font(.caption.weight(.semibold))
                                Spacer()
                                if let tm = m.time, !tm.isEmpty {
                                    Text(tm).font(.caption2).foregroundStyle(WQTheme.textSecondary)
                                }
                            }
                            Text(m.content).font(.subheadline)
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
        }

        // 6. Decisions & Open Questions
        if !d.decisions.isEmpty {
            sectionBlock(title: "已拍板决策") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(d.decisions.enumerated()), id: \.offset) { _, dec in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(WQTheme.accent)
                                .padding(.top, 3)
                            Text(dec).font(.subheadline)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rexCard(padding: 16, cornerRadius: 16)
            }
        }

        if !d.openQuestions.isEmpty {
            sectionBlock(title: "悬而未决") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(d.openQuestions.enumerated()), id: \.offset) { _, q in
                        HStack(alignment: .top, spacing: 8) {
                            Circle().fill(WQTheme.amber).frame(width: 5, height: 5).padding(.top, 7)
                            Text(q).font(.subheadline)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rexCard(padding: 16, cornerRadius: 16)
            }
        }

        // 7. Fun Dialogues / Quotes
        if !d.dialogues.isEmpty {
            sectionBlock(title: "有趣对话与金句") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.dialogues.enumerated()), id: \.element.id) { idx, dq in
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(dq.lines, id: \.self) { line in
                                Text(line)
                                    .font(.caption)
                                    .foregroundStyle(.primary.opacity(0.9))
                            }
                            Text(dq.highlight)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(WQTheme.accent)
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
        }

        // 8. Q&A Pairs
        if !d.qaPairs.isEmpty {
            sectionBlock(title: "群内问答") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.qaPairs.enumerated()), id: \.element.id) { idx, qa in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Q · \(qa.asker)：\(qa.question)")
                                .font(.subheadline.weight(.medium))
                            Text("A · \(qa.responder)：\(qa.answer)")
                                .font(.caption)
                                .foregroundStyle(WQTheme.textSecondary)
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
        }

        // 9. Top Speakers Leaderboard (话唠榜)
        if !d.topSpeakers.isEmpty {
            sectionBlock(title: "话唠榜") {
                VStack(spacing: 0) {
                    ForEach(Array(d.topSpeakers.enumerated()), id: \.offset) { idx, sp in
                        HStack(alignment: .center, spacing: 12) {
                            Text("\(idx + 1)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .frame(width: 22, height: 22)
                                .background(idx == 0 ? WQTheme.accent : WQTheme.surfaceMuted)
                                .foregroundStyle(idx == 0 ? WQTheme.onAccent : WQTheme.textSecondary)
                                .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                let displaySpeaker = sp.name.trimmingCharacters(in: .whitespacesAndNewlines)
                                Text(displaySpeaker.isEmpty ? "匿名群友" : displaySpeaker)
                                    .font(.subheadline.weight(.semibold))
                                let note = (sp.traits + sp.words.map { "“\($0)”" }).joined(separator: " · ")
                                if !note.isEmpty {
                                    Text(note).font(.caption2).foregroundStyle(WQTheme.textSecondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            Text("\(sp.count) 条")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(idx == 0 ? WQTheme.accent : WQTheme.textSecondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        if idx < d.topSpeakers.count - 1 {
                            HairlineDivider(leadingInset: 50)
                        }
                    }
                }
                .background(WQTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
            }
        }

        // 10. Night Owl Champion
        if let owl = d.nightOwl {
            sectionBlock(title: "熬夜冠军 (23:00–06:00)") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("👑 \(owl.name)")
                            .font(.subheadline.weight(.bold))
                        Text(owl.title)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(WQTheme.amber)
                        Spacer()
                        Text("最晚 \(owl.latestTime) · \(owl.lateCount)条")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(WQTheme.textSecondary)
                    }
                    if !owl.lastMessage.isEmpty {
                        Text("“\(owl.lastMessage)”")
                            .font(.caption)
                            .foregroundStyle(WQTheme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rexCard(padding: 16, cornerRadius: 16)
            }
        }

        // 11. Word Cloud
        if !d.wordCloud.isEmpty {
            sectionBlock(title: "热门词云") {
                WrapFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(d.wordCloud) { item in
                        let w = max(1, min(5, item.weight))
                        let fontSize: CGFloat = 11.5 + CGFloat(w) * 1.6
                        Text(item.word)
                            .font(.system(size: fontSize, weight: w >= 4 ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(w >= 4 ? WQTheme.accent.opacity(0.13) : WQTheme.surfaceMuted)
                            .foregroundStyle(w >= 4 ? WQTheme.accent : .primary)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rexCard(padding: 16, cornerRadius: 16)
            }
        }
    }

    private func sectionBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(WQTheme.textSecondary)
                .padding(.horizontal, 4)
            content()
        }
    }
}
