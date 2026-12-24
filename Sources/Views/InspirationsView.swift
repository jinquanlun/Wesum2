import SwiftUI

// MARK: - Tab 3: 灵感 (Pure Editorial Knowledge Cards — Q&A Now Has Its Own First-Class Tab)

struct InspirationsView: View {
    @EnvironmentObject var model: AppModel
    @State private var searchText = ""
    @State private var selectedCategory = "全部"
    @State private var starredOnly = false
    @State private var editingCard: InspirationCard?
    @State private var showingNewNote = false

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

                List {
                    Section {
                        categoryBar
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }

                    if filteredCards.isEmpty {
                        Section {
                            emptyState
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 12, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    } else {
                        Section {
                            ForEach(filteredCards) { card in
                                EditorialInspirationCard(
                                    card: card,
                                    onToggleStar: { model.toggleInspirationStar(card) },
                                    onEdit: { editingCard = card },
                                    onCopy: {
                                        UIPasteboard.general.string = Self.formatMarkdown(card)
                                        model.showToast("已复制「\(card.title)」", icon: "doc.on.doc")
                                    },
                                    onDelete: { model.deleteInspiration(card) }
                                )
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        model.toggleInspirationStar(card)
                                    } label: {
                                        Label(card.starred ? "取消收藏" : "收藏",
                                              systemImage: card.starred ? "star.slash" : "star.fill")
                                    }
                                    .tint(WQTheme.amber)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        model.deleteInspiration(card)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }

                    Color.clear
                        .frame(height: 84)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("灵感")
            .searchable(text: $searchText, prompt: "搜索观点、链接或标签")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.snappy) { starredOnly.toggle() }
                    } label: {
                        Image(systemName: starredOnly ? "star.fill" : "star")
                            .foregroundStyle(starredOnly ? WQTheme.amber : .primary)
                    }
                    .accessibilityLabel("只看收藏")

                    Button {
                        showingNewNote = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("记录灵感")

                    SettingsGearButton()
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

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(categories, id: \.self) { cat in
                    let active = (selectedCategory == cat)
                    Button {
                        withAnimation(.snappy(duration: 0.18)) { selectedCategory = cat }
                    } label: {
                        Text(cat)
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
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
        VStack(spacing: 10) {
            Image(systemName: starredOnly ? "star" : "lightbulb")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(WQTheme.textSecondary)
            Text(starredOnly ? "还没有收藏的灵感" : "还没有灵感笔记")
                .font(WQFont.title)
            Text("在「今日」页一键更新，或阅读日报/问答时点「存为灵感」，精彩洞见与分享链接都会沉淀在这里。")
                .font(.system(size: 13.5))
                .foregroundStyle(WQTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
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

// MARK: - Editorial Inspiration Card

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
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                RexBadge(text: card.category, color: WQTheme.accent)
                Text(card.chatName)
                    .font(WQFont.meta)
                    .foregroundStyle(WQTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                Text(Self.dateFmt.string(from: card.msgTime ?? card.createdAt))
                    .font(WQFont.micro.monospacedDigit())
                    .foregroundStyle(WQTheme.textSecondary)
                Button(action: onToggleStar) {
                    Image(systemName: card.starred ? "star.fill" : "star")
                        .font(.system(size: 15))
                        .foregroundStyle(card.starred ? WQTheme.amber : WQTheme.textSecondary.opacity(0.45))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Text(card.title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.primary)

            Text(card.content)
                .font(WQFont.body)
                .foregroundStyle(.primary.opacity(0.88))
                .lineSpacing(4)
                .textSelection(.enabled)

            if let urlStr = card.sourceURL, let url = URL(string: urlStr) {
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                        Text(urlStr)
                            .font(.system(size: 13))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(WQTheme.surfaceMuted)
                    .foregroundStyle(WQTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            if !card.sourceQuote.isEmpty {
                DisclosureGroup("原话摘录 · \(card.sourceSender.isEmpty ? "群友" : card.sourceSender)") {
                    Text(card.sourceQuote)
                        .font(.system(size: 13))
                        .foregroundStyle(WQTheme.textSecondary)
                        .lineSpacing(3)
                        .padding(.top, 4)
                        .textSelection(.enabled)
                }
                .font(.system(size: 13))
                .tint(WQTheme.textSecondary)
            }

            HairlineDivider()

            HStack(spacing: 12) {
                if !card.tags.isEmpty {
                    Text(card.tags.map { "#\($0)" }.joined(separator: "  "))
                        .font(WQFont.micro)
                        .foregroundStyle(WQTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("编辑", action: onEdit)
                    .font(.system(size: 13))
                    .foregroundStyle(WQTheme.textSecondary)
                    .buttonStyle(.plain)
                Button("复制", action: onCopy)
                    .font(.system(size: 13, weight: .semibold))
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
