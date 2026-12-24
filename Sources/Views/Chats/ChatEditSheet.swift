import SwiftUI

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

