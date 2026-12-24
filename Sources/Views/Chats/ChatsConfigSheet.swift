import SwiftUI

struct ChatsConfigSheet: View {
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
