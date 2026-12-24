import SwiftUI

struct TodosView: View {
    @EnvironmentObject var model: AppModel
    @State private var statusFilter: FilterStatus = .open
    @State private var searchText = ""
    @State private var editingTodo: TodoItem?
    @State private var showQuickSync = false

    enum FilterStatus: String, CaseIterable, Identifiable {
        case open = "待处理"
        case done = "已完成"
        case all = "全部"
        var id: String { rawValue }
    }

    private var filteredTodos: [TodoItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.todos.filter { item in
            switch statusFilter {
            case .open: guard item.status == .open else { return false }
            case .done: guard item.status == .done else { return false }
            case .all: break
            }
            if q.isEmpty { return true }
            return item.title.localizedCaseInsensitiveContains(q)
                || item.detail.localizedCaseInsensitiveContains(q)
                || item.chatName.localizedCaseInsensitiveContains(q)
        }
    }

    private var highPriorityOpenCount: Int {
        model.todos.filter { $0.status == .open && $0.priority == .high }.count
    }

    private var scheduledCount: Int {
        model.todos.filter { $0.status == .open && $0.remindAt != nil }.count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                ScrollView {
                    LazyVStack(spacing: 14) {
                        summaryStrip
                        filterBar

                        if filteredTodos.isEmpty {
                            emptyView
                        } else {
                            // Clean Things 3 × WeChat grouped checklist surface
                            LazyVStack(spacing: 0) {
                                ForEach(Array(filteredTodos.enumerated()), id: \.element.id) { idx, todo in
                                    MinimalTodoRow(
                                        todo: todo,
                                        onToggle: { model.toggleTodo(todo) },
                                        onOpen: { editingTodo = todo },
                                        onDelete: { model.deleteTodo(todo) }
                                    )
                                    if idx < filteredTodos.count - 1 {
                                        HairlineDivider(leadingInset: 48)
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
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("待办")
            .settingsToolbarButton()
            .sensoryFeedback(.selection, trigger: statusFilter)
            .searchable(text: $searchText, prompt: "搜索待办、责任人或来源群")
            .toolbar {
                if !model.watchedChats.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showQuickSync = true
                        } label: {
                            Image(systemName: "sparkles")
                        }
                    }
                }
            }
            .sheet(item: $editingTodo) { todo in
                TodoDetailSheet(todo: todo,
                                onSave: { model.updateTodo($0) },
                                onDelete: { model.deleteTodo(todo) })
            }
            .sheet(isPresented: $showQuickSync) {
                UnifiedAnalysisSheet(chats: model.watchedChats) { _ in
                    model.reloadChats()
                }
            }
        }
        .onAppear { model.reloadDerivedData() }
    }

    private var summaryStrip: some View {
        HStack(spacing: 0) {
            statCell(value: "\(model.openTodoCount)", label: "待处理", color: WQTheme.accent)
            Rectangle().fill(WQTheme.hairline).frame(width: 0.5, height: 26)
            statCell(value: "\(highPriorityOpenCount)", label: "高优紧急", color: highPriorityOpenCount > 0 ? WQTheme.coral : .primary)
            Rectangle().fill(WQTheme.hairline).frame(width: 0.5, height: 26)
            statCell(value: "\(scheduledCount)", label: "已设提醒", color: .primary)
        }
        .rexCard(padding: 14, cornerRadius: 16)
    }

    private func statCell(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(WQTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            ForEach(FilterStatus.allCases) { f in
                let active = (statusFilter == f)
                Button {
                    withAnimation(.snappy(duration: 0.18)) { statusFilter = f }
                } label: {
                    Text(f.rawValue)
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

    private var emptyTitle: String {
        if model.todos.isEmpty { return "还没有提取过待办" }
        return statusFilter == .open ? "待办已全部清空" : "暂无记录"
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(WQTheme.accent)
            Text(emptyTitle)
                .font(.subheadline.weight(.semibold))
            Text("在「会话」页一键分析，AI 会自动提取需要跟进的事项。")
                .font(.caption)
                .foregroundStyle(WQTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button("去会话页分析") {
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

private struct MinimalTodoRow: View {
    let todo: TodoItem
    let onToggle: () -> Void
    let onOpen: () -> Void
    let onDelete: () -> Void

    private static let dueFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f
    }()

    private var metaLine: String {
        var parts = [todo.chatName]
        if !todo.owner.isEmpty && todo.owner != "我" { parts.append(todo.owner) }
        if let due = todo.dueAt { parts.append("截止 \(Self.dueFmt.string(from: due))") }
        if let rem = todo.remindAt { parts.append("提醒 \(Self.dueFmt.string(from: rem))") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: todo.status == .done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(
                        todo.status == .done
                            ? WQTheme.accent
                            : (todo.priority == .high ? WQTheme.coral : WQTheme.textSecondary.opacity(0.5))
                    )
            }
            .buttonStyle(.plain)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    if todo.priority == .high && todo.status == .open {
                        Circle()
                            .fill(WQTheme.coral)
                            .frame(width: 6, height: 6)
                    }
                    Text(todo.title)
                        .font(.system(size: 15.5, weight: .medium))
                        .strikethrough(todo.status == .done)
                        .foregroundStyle(todo.status == .done ? WQTheme.textSecondary : .primary)
                }

                if !todo.detail.isEmpty {
                    Text(todo.detail)
                        .font(.caption)
                        .foregroundStyle(WQTheme.textSecondary)
                        .lineLimit(2)
                }

                Text(metaLine)
                    .font(.caption2)
                    .foregroundStyle(WQTheme.textSecondary.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .contextMenu {
            Button(todo.status == .open ? "标记已完成" : "重新打开", systemImage: "checkmark.circle", action: onToggle)
            Button("编辑 / 查看上下文 / 设提醒", systemImage: "pencil", action: onOpen)
            Button("删除", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

private struct TodoDetailSheet: View {
    @State var todo: TodoItem
    let onSave: (TodoItem) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var enableReminder: Bool
    @State private var remindDate: Date
    @State private var contextMessages: [Msg] = []

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    init(todo: TodoItem, onSave: @escaping (TodoItem) -> Void, onDelete: @escaping () -> Void) {
        _todo = State(initialValue: todo)
        self.onSave = onSave
        self.onDelete = onDelete
        _enableReminder = State(initialValue: todo.remindAt != nil)
        _remindDate = State(initialValue: todo.remindAt ?? todo.dueAt ?? Date().addingTimeInterval(3600))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("标题与详情") {
                    TextField("待办标题", text: $todo.title)
                    TextField("补充说明", text: $todo.detail, axis: .vertical)
                        .lineLimit(2...5)
                    Picker("优先级", selection: $todo.priority) {
                        ForEach(TodoPriority.allCases, id: \.self) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    TextField("责任人", text: $todo.owner)
                }

                Section("本地通知提醒") {
                    Toggle("到期推送通知", isOn: $enableReminder)
                        .tint(WQTheme.accent)
                    if enableReminder {
                        DatePicker("提醒时间", selection: $remindDate, in: Date()...)
                    }
                }

                Section("原话出处（\(todo.chatName)）") {
                    if !todo.sourceQuote.isEmpty {
                        Text("\(todo.sourceSender.isEmpty ? "" : "\(todo.sourceSender)：")\(todo.sourceQuote)")
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                    if !contextMessages.isEmpty {
                        DisclosureGroup("展开前后聊天上下文（\(contextMessages.count) 条）") {
                            ForEach(contextMessages) { m in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(m.sender) · \(Self.timeFmt.string(from: m.time))")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(m.text).font(.caption)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .font(.caption)
                    }
                }

                Section {
                    Button("删除此待办", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .navigationTitle("待办详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            var updated = todo
                            if enableReminder {
                                let nid = await NotificationManager.scheduleReminder(for: updated, at: remindDate)
                                updated.remindAt = remindDate
                                updated.notificationID = nid
                            } else {
                                NotificationManager.cancelReminder(notificationID: updated.notificationID)
                                updated.remindAt = nil
                                updated.notificationID = nil
                            }
                            onSave(updated)
                            dismiss()
                        }
                    }
                }
            }
            .task {
                if let t = todo.msgTime {
                    let msgs = LocalStore.shared.loadCachedMessages(
                        accountID: Snapshot.currentAccountKey,
                        chatID: todo.chatID,
                        since: t.addingTimeInterval(-1800),
                        until: t.addingTimeInterval(1800)
                    )
                    contextMessages = Array(msgs.prefix(15))
                }
            }
        }
    }
}
