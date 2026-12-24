import SwiftUI

// MARK: - Tab 1: 待办 (Actionable Checklist with AI Inbox, Interactive Filters, Swipe & Undo)

struct TodosView: View {
    @EnvironmentObject var model: AppModel
    @State private var statusFilter: FilterStatus = .open
    @State private var quickFilter: QuickFilter = .none
    @State private var searchText = ""
    @State private var editingTodo: TodoItem?
    @State private var showingNewTodo = false
    @State private var reminderTarget: TodoItem?
    @State private var showInboxExpanded = true

    enum FilterStatus: String, CaseIterable, Identifiable {
        case open = "待处理"
        case done = "已完成"
        case all = "全部"
        var id: String { rawValue }
    }

    enum QuickFilter: Equatable {
        case none
        case highPriority
        case scheduled
    }

    private var highPriorityOpenCount: Int {
        model.todos.filter { $0.status == .open && $0.priority == .high }.count
    }

    private var scheduledCount: Int {
        model.todos.filter { $0.status == .open && $0.remindAt != nil }.count
    }

    private var filteredTodos: [TodoItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.todos.filter { item in
            switch statusFilter {
            case .open:
                guard item.status == .open else { return false }
            case .done:
                guard item.status == .done else { return false }
            case .all:
                break
            }
            if quickFilter == .highPriority && item.priority != .high { return false }
            if quickFilter == .scheduled && item.remindAt == nil { return false }
            if q.isEmpty { return true }
            return item.title.localizedCaseInsensitiveContains(q)
                || item.detail.localizedCaseInsensitiveContains(q)
                || item.chatName.localizedCaseInsensitiveContains(q)
                || item.owner.localizedCaseInsensitiveContains(q)
        }
    }

    private var mainListTodos: [TodoItem] {
        if statusFilter == .open && quickFilter == .none && searchText.isEmpty && !model.unreviewedOpenTodos.isEmpty {
            return filteredTodos.filter { $0.isReviewed }
        }
        return filteredTodos
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()

                List {
                    // Interactive Stat Strip + Status Filter
                    Section {
                        VStack(spacing: 12) {
                            interactiveSummaryStrip
                            filterBar
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }

                    // AI Unreviewed Inbox (Book 4: Let Users Feel in Control)
                    if statusFilter == .open && quickFilter == .none && searchText.isEmpty && !model.unreviewedOpenTodos.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Button {
                                        withAnimation(.snappy) { showInboxExpanded.toggle() }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "sparkles")
                                                .foregroundStyle(WQTheme.accent)
                                            Text("AI 新提取待确认（\(model.unreviewedOpenTodos.count)）")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(.primary)
                                            Image(systemName: showInboxExpanded ? "chevron.up" : "chevron.down")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(WQTheme.textSecondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    Spacer()
                                    Button("全部收入") {
                                        model.confirmAllUnreviewedTodos()
                                    }
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(WQTheme.accent)
                                    .buttonStyle(.plain)
                                }

                                if showInboxExpanded {
                                    ForEach(model.unreviewedOpenTodos) { item in
                                        HStack(alignment: .top, spacing: 10) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(item.title)
                                                    .font(.system(size: 14.5, weight: .medium))
                                                    .foregroundStyle(.primary)
                                                Text(item.chatName + (item.sourceQuote.isEmpty ? "" : " · \(item.sourceQuote)"))
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(WQTheme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                            .onTapGesture { editingTodo = item }

                                            Button {
                                                model.confirmTodo(item)
                                            } label: {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 12, weight: .bold))
                                                    .foregroundStyle(WQTheme.accent)
                                                    .frame(width: 28, height: 28)
                                                    .background(WQTheme.accentSoft)
                                                    .clipShape(Circle())
                                            }
                                            .buttonStyle(.plain)

                                            Button {
                                                model.deleteTodo(item)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(WQTheme.textSecondary)
                                                    .frame(width: 28, height: 28)
                                                    .background(WQTheme.surfaceMuted)
                                                    .clipShape(Circle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.top, 4)
                                    }
                                }
                            }
                            .padding(14)
                            .background(WQTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(WQTheme.accent.opacity(0.32), lineWidth: 0.8)
                            )
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    }

                    // Main Checklist Rows with Native Swipe Actions
                    if mainListTodos.isEmpty && (statusFilter != .open || model.unreviewedOpenTodos.isEmpty) {
                        Section {
                            emptyView
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 12, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    } else if !mainListTodos.isEmpty {
                        Section {
                            ForEach(mainListTodos) { todo in
                                InteractiveTodoRow(
                                    todo: todo,
                                    onToggle: { model.toggleTodo(todo) },
                                    onOpen: { editingTodo = todo }
                                )
                                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        model.toggleTodo(todo)
                                    } label: {
                                        Label(todo.status == .open ? "完成" : "重开",
                                              systemImage: todo.status == .open ? "checkmark.circle.fill" : "arrow.uturn.backward")
                                    }
                                    .tint(WQTheme.accent)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        model.deleteTodo(todo)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                    if todo.status == .open {
                                        Button {
                                            reminderTarget = todo
                                        } label: {
                                            Label("提醒", systemImage: "bell.fill")
                                        }
                                        .tint(WQTheme.amber)
                                    }
                                }
                            }
                        }
                    }

                    // Bottom breathing room for floating pills
                    Color.clear
                        .frame(height: 84)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("待办")
            .searchable(text: $searchText, prompt: "搜索待办、责任人或来源群")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showingNewTodo = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建待办")

                    SettingsGearButton()
                }
            }
            .sheet(item: $editingTodo) { todo in
                TodoDetailSheet(
                    todo: todo,
                    onSave: { model.updateTodo($0) },
                    onDelete: { model.deleteTodo(todo) }
                )
            }
            .sheet(isPresented: $showingNewTodo) {
                NewTodoSheet { newItem in
                    model.updateTodo(newItem)
                    model.successHapticTick += 1
                    model.showToast("已新建待办", icon: "checkmark.circle.fill")
                }
            }
            .confirmationDialog(
                "设置快捷提醒",
                isPresented: Binding(
                    get: { reminderTarget != nil },
                    set: { if !$0 { reminderTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = reminderTarget {
                    Button("1 小时后") {
                        model.scheduleQuickReminder(for: target, at: Date().addingTimeInterval(3600))
                        reminderTarget = nil
                    }
                    Button("今晚 20:00") {
                        let cal = Calendar.current
                        var d = cal.date(bySettingHour: 20, minute: 0, second: 0, of: Date()) ?? Date().addingTimeInterval(7200)
                        if d <= Date() { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
                        model.scheduleQuickReminder(for: target, at: d)
                        reminderTarget = nil
                    }
                    Button("明早 09:00") {
                        let cal = Calendar.current
                        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date()
                        let d = cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
                        model.scheduleQuickReminder(for: target, at: d)
                        reminderTarget = nil
                    }
                    Button("自定义时间…") {
                        editingTodo = target
                        reminderTarget = nil
                    }
                    Button("取消", role: .cancel) { reminderTarget = nil }
                }
            }
        }
        .onAppear { model.reloadDerivedData() }
    }

    // MARK: - Interactive Stat Filter Strip (No False Affordance)

    private var interactiveSummaryStrip: some View {
        HStack(spacing: 8) {
            statFilterButton(
                value: "\(model.openTodoCount)",
                label: "待处理",
                color: WQTheme.accent,
                active: statusFilter == .open && quickFilter == .none
            ) {
                withAnimation(.snappy(duration: 0.18)) {
                    statusFilter = .open
                    quickFilter = .none
                }
            }

            statFilterButton(
                value: "\(highPriorityOpenCount)",
                label: "高优紧急",
                color: highPriorityOpenCount > 0 ? WQTheme.coral : .primary,
                active: quickFilter == .highPriority
            ) {
                withAnimation(.snappy(duration: 0.18)) {
                    statusFilter = .open
                    quickFilter = (quickFilter == .highPriority) ? .none : .highPriority
                }
            }

            statFilterButton(
                value: "\(scheduledCount)",
                label: "已设提醒",
                color: .primary,
                active: quickFilter == .scheduled
            ) {
                withAnimation(.snappy(duration: 0.18)) {
                    statusFilter = .open
                    quickFilter = (quickFilter == .scheduled) ? .none : .scheduled
                }
            }
        }
    }

    private func statFilterButton(value: String, label: String, color: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(value)
                    .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(color)
                Text(label)
                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? .primary : WQTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(WQTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(active ? WQTheme.accent.opacity(0.65) : WQTheme.hairline, lineWidth: active ? 1.2 : 0.6)
            )
        }
        .buttonStyle(.plain)
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            ForEach(FilterStatus.allCases) { f in
                let active = (statusFilter == f)
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        statusFilter = f
                        if f != .open { quickFilter = .none }
                    }
                } label: {
                    Text(f.rawValue)
                        .font(.system(size: 14, weight: active ? .semibold : .regular))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7.5)
                        .background(active ? WQTheme.cardBackground : .clear)
                        .foregroundStyle(active ? .primary : WQTheme.textSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(WQTheme.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(WQTheme.accent)
            Text(quickFilter != .none ? "当前筛选下没有待办" : (statusFilter == .open ? "待办已全部清空" : "暂无记录"))
                .font(WQFont.title)
            Text(quickFilter != .none ? "点上方卡片可取消筛选。" : "在「今日」页一键更新，AI 会自动提取需要跟进的事项；也可以点右上角 + 手动记录。")
                .font(.system(size: 13.5))
                .foregroundStyle(WQTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .rexCard(padding: 18, cornerRadius: 16)
    }
}

// MARK: - Reusable Interactive Todo Row (Shared by TodosView & ChatDetailView!)

struct InteractiveTodoRow: View {
    let todo: TodoItem
    let onToggle: () -> Void
    let onOpen: () -> Void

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
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(
                        todo.status == .done
                            ? WQTheme.accent
                            : (todo.priority == .high ? WQTheme.coral : WQTheme.textSecondary.opacity(0.55))
                    )
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4.5) {
                HStack(alignment: .center, spacing: 6) {
                    if todo.priority == .high && todo.status == .open {
                        Circle()
                            .fill(WQTheme.coral)
                            .frame(width: 6.5, height: 6.5)
                    }
                    Text(todo.title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .strikethrough(todo.status == .done)
                        .foregroundStyle(todo.status == .done ? WQTheme.textSecondary : .primary)
                }

                if !todo.detail.isEmpty {
                    Text(todo.detail)
                        .font(.system(size: 13))
                        .foregroundStyle(WQTheme.textSecondary)
                        .lineLimit(2)
                        .lineSpacing(2)
                }

                Text(metaLine)
                    .font(WQFont.micro)
                    .foregroundStyle(WQTheme.textSecondary.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(WQTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(WQTheme.hairline, lineWidth: 0.6)
        )
    }
}

// MARK: - Manual New Todo Sheet

private struct NewTodoSheet: View {
    let onCreate: (TodoItem) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var detail = ""
    @State private var priority: TodoPriority = .medium
    @State private var owner = "我"
    @State private var enableReminder = false
    @State private var remindDate = Date().addingTimeInterval(3600)

    var body: some View {
        NavigationStack {
            Form {
                Section("事项内容") {
                    TextField("需要跟进什么？", text: $title)
                    TextField("补充细节（可选）", text: $detail, axis: .vertical)
                        .lineLimit(2...4)
                    Picker("优先级", selection: $priority) {
                        ForEach(TodoPriority.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    TextField("责任人", text: $owner)
                }

                Section("本地通知提醒") {
                    Toggle("到期推送通知", isOn: $enableReminder)
                        .tint(WQTheme.accent)
                    if enableReminder {
                        DatePicker("提醒时间", selection: $remindDate, in: Date()...)
                    }
                }
            }
            .navigationTitle("新建待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            var item = TodoItem(
                                id: UUID().uuidString,
                                chatID: "manual",
                                chatName: "手动记录",
                                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                detail: detail.trimmingCharacters(in: .whitespacesAndNewlines),
                                owner: owner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "我" : owner,
                                priority: priority,
                                status: .open,
                                dueAt: enableReminder ? remindDate : nil,
                                remindAt: nil,
                                notificationID: nil,
                                sourceSender: "我",
                                sourceQuote: "",
                                msgTime: Date(),
                                isReviewed: true,
                                createdAt: Date()
                            )
                            if enableReminder {
                                let nid = await NotificationManager.scheduleReminder(for: item, at: remindDate)
                                item.remindAt = remindDate
                                item.notificationID = nid
                            }
                            onCreate(item)
                            dismiss()
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Todo Detail Sheet (With Full Context Modal)

struct TodoDetailSheet: View {
    @State var todo: TodoItem
    let onSave: (TodoItem) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var enableReminder: Bool
    @State private var remindDate: Date
    @State private var showingContextSheet = false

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

                if todo.chatID != "manual" {
                    Section("原话出处（\(todo.chatName)）") {
                        if !todo.sourceQuote.isEmpty {
                            Text("\(todo.sourceSender.isEmpty ? "" : "\(todo.sourceSender)：")\(todo.sourceQuote)")
                                .font(.system(size: 13.5))
                                .textSelection(.enabled)
                        }
                        Button {
                            showingContextSheet = true
                        } label: {
                            Label("查看前后聊天上下文", systemImage: "text.bubble")
                                .foregroundStyle(WQTheme.accent)
                        }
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
            .sheet(isPresented: $showingContextSheet) {
                ChatContextModalSheet(
                    chatID: todo.chatID,
                    chatName: todo.chatName,
                    highlightQuote: todo.sourceQuote,
                    aroundTime: todo.msgTime
                )
            }
        }
    }
}
