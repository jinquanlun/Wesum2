import SwiftUI

enum InspirationsMode: String, CaseIterable {
    case cards = "灵感本"
    case qa = "AI 问答"
}

struct InspirationsView: View {
    @EnvironmentObject var model: AppModel
    @State private var mode: InspirationsMode = .cards
    @State private var searchText = ""
    @State private var selectedCategory = "全部"
    @State private var starredOnly = false
    @State private var editingCard: InspirationCard?
    @State private var showingNewNote = false
    @State private var toastText: String?

    private var categories: [String] {
        let existing = Set(model.inspirations.map(\.category))
        let configured = Pipelines.inspirationCategories()
        let merged = configured + existing.filter { !configured.contains($0) }.sorted()
        return ["全部"] + merged
    }

    private var filteredCards: [InspirationCard] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.inspirations.filter { card in
            if starredOnly && !card.starred { return false }
            if selectedCategory != "全部" && card.category != selectedCategory { return false }
            if q.isEmpty { return true }
            return card.title.localizedCaseInsensitiveContains(q)
                || card.content.localizedCaseInsensitiveContains(q)
                || card.chatName.localizedCaseInsensitiveContains(q)
                || card.tags.contains(where: { $0.localizedCaseInsensitiveContains(q) })
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                VStack(spacing: 0) {
                    modeSwitchRow
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 6)

                    if mode == .cards {
                        cardsScrollView
                            .searchable(text: $searchText, prompt: "搜索观点、链接或标签")
                    } else {
                        QAPanelView(scope: .global, allowScopeSwitching: true, onSaveInspiration: { model.saveInspiration($0) })
                            .padding(.horizontal, 16)
                            .padding(.top, 6)
                    }
                }
            }
            .navigationTitle(mode == .cards ? "灵感" : "AI 问答")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if mode == .cards {
                        Button {
                            starredOnly.toggle()
                        } label: {
                            Image(systemName: starredOnly ? "star.fill" : "star")
                                .foregroundStyle(starredOnly ? WQTheme.amber : .primary)
                        }
                        Button {
                            showingNewNote = true
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
            }
            .sheet(isPresented: $showingNewNote) {
                InspirationEditorSheet(card: nil, categories: Pipelines.inspirationCategories()) { card in
                    model.saveInspiration(card)
                }
            }
            .sheet(item: $editingCard) { card in
                InspirationEditorSheet(card: card, categories: Pipelines.inspirationCategories()) { updated in
                    model.saveInspiration(updated)
                }
            }
        }
        .onAppear { model.reloadDerivedData() }
    }

    private var modeSwitchRow: some View {
        HStack(spacing: 4) {
            ForEach(InspirationsMode.allCases, id: \.self) { m in
                let active = (mode == m)
                Button {
                    withAnimation(.snappy(duration: 0.18)) { mode = m }
                } label: {
                    Text(m.rawValue)
                        .font(.subheadline.weight(active ? .semibold : .regular))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(active ? WQTheme.cardBackground : .clear)
                        .foregroundStyle(active ? .primary : WQTheme.textSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(WQTheme.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var cardsScrollView: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                categoryBar

                if let toastText {
                    Text(toastText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WQTheme.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .rexCard(padding: 11, cornerRadius: 12)
                }

                if filteredCards.isEmpty {
                    emptyState
                } else {
                    ForEach(filteredCards) { card in
                        EditorialInspirationCard(
                            card: card,
                            onToggleStar: { model.toggleInspirationStar(card) },
                            onEdit: { editingCard = card },
                            onCopy: {
                                UIPasteboard.general.string = Self.formatMarkdown(card)
                                toastText = "已复制「\(card.title)」"
                            },
                            onDelete: { model.deleteInspiration(card) }
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(categories, id: \.self) { cat in
                    let active = (selectedCategory == cat)
                    Button {
                        withAnimation(.snappy(duration: 0.18)) { selectedCategory = cat }
                    } label: {
                        Text(cat)
                            .font(.caption.weight(active ? .semibold : .regular))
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
            Image(systemName: "lightbulb")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(WQTheme.textSecondary)
            Text("还没有灵感笔记")
                .font(.subheadline.weight(.semibold))
            Text("在「会话」页一键分析，精彩洞见与分享链接会自动沉淀于此；也可以点右上角 + 手动记录。")
                .font(.caption)
                .foregroundStyle(WQTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .rexCard(padding: 18, cornerRadius: 16)
    }

    private static func formatMarkdown(_ c: InspirationCard) -> String {
        var lines = ["### \(c.title)", "", c.content]
        if !c.tags.isEmpty { lines.append("\n标签：" + c.tags.map { "#\($0)" }.joined(separator: " ")) }
        if let u = c.sourceURL { lines.append("链接：\(u)") }
        lines.append("来源：\(c.chatName)")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Clean Editorial Inspiration Card

private struct EditorialInspirationCard: View {
    let card: InspirationCard
    let onToggleStar: () -> Void
    let onEdit: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Calm eyebrow
            HStack(spacing: 6) {
                Text(card.category)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WQTheme.accent)
                Text("· \(card.chatName)")
                    .font(.caption)
                    .foregroundStyle(WQTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                Text(Self.dateFmt.string(from: card.msgTime ?? card.createdAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(WQTheme.textSecondary)
                Button(action: onToggleStar) {
                    Image(systemName: card.starred ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundStyle(card.starred ? WQTheme.amber : WQTheme.textSecondary.opacity(0.4))
                }
                .buttonStyle(.plain)
            }

            Text(card.title)
                .font(.system(size: 16.5, weight: .semibold))
                .foregroundStyle(.primary)

            Text(card.content)
                .font(.subheadline)
                .foregroundStyle(.primary.opacity(0.86))
                .lineSpacing(4)
                .textSelection(.enabled)

            if let urlStr = card.sourceURL, let url = URL(string: urlStr) {
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.right")
                            .font(.caption2.weight(.semibold))
                        Text(urlStr)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(WQTheme.surfaceMuted)
                    .foregroundStyle(WQTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }

            if !card.sourceQuote.isEmpty {
                DisclosureGroup("原话摘录 · \(card.sourceSender.isEmpty ? "群友" : card.sourceSender)") {
                    Text(card.sourceQuote)
                        .font(.caption)
                        .foregroundStyle(WQTheme.textSecondary)
                        .padding(.top, 4)
                        .textSelection(.enabled)
                }
                .font(.caption)
                .tint(WQTheme.textSecondary)
            }

            HairlineDivider()

            HStack(spacing: 8) {
                if !card.tags.isEmpty {
                    Text(card.tags.map { "#\($0)" }.joined(separator: "  "))
                        .font(.caption2)
                        .foregroundStyle(WQTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("编辑", action: onEdit)
                    .font(.caption)
                    .foregroundStyle(WQTheme.textSecondary)
                    .buttonStyle(.plain)
                Button("复制", action: onCopy)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WQTheme.accent)
                    .buttonStyle(.plain)
            }
        }
        .rexCard(padding: 16, cornerRadius: 16)
        .contextMenu {
            Button("编辑", systemImage: "pencil", action: onEdit)
            Button("复制 Markdown", systemImage: "doc.on.doc", action: onCopy)
            Button(card.starred ? "取消收藏" : "收藏", systemImage: "star", action: onToggleStar)
            Button("删除", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

private struct InspirationEditorSheet: View {
    let existing: InspirationCard?
    let categories: [String]
    let onSave: (InspirationCard) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var content: String
    @State private var category: String
    @State private var tagsText: String
    @State private var urlText: String

    init(card: InspirationCard?, categories: [String], onSave: @escaping (InspirationCard) -> Void) {
        self.existing = card
        self.categories = categories
        self.onSave = onSave
        _title = State(initialValue: card?.title ?? "")
        _content = State(initialValue: card?.content ?? "")
        _category = State(initialValue: card?.category ?? categories.first ?? "随想")
        _tagsText = State(initialValue: card?.tags.joined(separator: ", ") ?? "")
        _urlText = State(initialValue: card?.sourceURL ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("标题", text: $title)
                TextField("核心想法 / 笔记", text: $content, axis: .vertical)
                    .lineLimit(4...9)
                Picker("分类", selection: $category) {
                    ForEach(Array(Set(categories + [category])).sorted(), id: \.self) { Text($0).tag($0) }
                }
                TextField("标签（逗号分隔）", text: $tagsText)
                TextField("相关链接（http... 可选）", text: $urlText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .navigationTitle(existing == nil ? "记录灵感" : "编辑灵感")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                        let u = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let card = InspirationCard(
                            id: existing?.id ?? UUID().uuidString,
                            chatID: existing?.chatID ?? "manual",
                            chatName: existing?.chatName ?? "手动记录",
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            content: content.trimmingCharacters(in: .whitespacesAndNewlines),
                            category: category,
                            tags: tags,
                            sourceURL: u.hasPrefix("http") ? u : nil,
                            sourceSender: existing?.sourceSender ?? "我",
                            sourceQuote: existing?.sourceQuote ?? "",
                            starred: existing?.starred ?? false,
                            msgTime: existing?.msgTime ?? Date(),
                            createdAt: existing?.createdAt ?? Date()
                        )
                        onSave(card)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
