import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    var isPresentedAsSheet: Bool = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var model: AppModel
    @AppStorage("appAppearance") private var appAppearanceRaw = AppAppearance.system.rawValue
    @AppStorage("autoNotifyTodos") private var autoNotifyTodos = true
    @AppStorage("inspirationCategories") private var inspirationCategories = Pipelines.defaultInspirationCategories.joined(separator: ",")

    @State private var profiles: [LLMProfile] = LLMConfigStore.loadProfiles()
    @State private var activeProfileID: String = LLMConfigStore.activeProfileID
    @State private var editingProfile: LLMProfile?
    @State private var addingProfile = false

    @State private var importing = false
    @State private var status = ""
    @State private var diag = ""
    @State private var testing = false
    @State private var scanning = false
    @State private var wcStatus: WeChatAccess.Status?
    @State private var selectedAccountID = UserDefaults.standard.string(forKey: WeChatAccess.selectedAccountKey) ?? ""
    @State private var notifStatusText = "检查中…"
    @State private var statusIsError = false
    @State private var statusToken = 0
    @State private var confirmClearSnapshot = false
    @State private var confirmClearAnalysis = false
    @State private var pendingDeleteProfile: LLMProfile?

    private var activeProfile: LLMProfile {
        profiles.first(where: { $0.id == activeProfileID }) ?? profiles[0]
    }

    var body: some View {
        Form {
                // 1. Appearance (White+Green / Black+Green)
                Section("外观风格") {
                    Picker("主题模式", selection: $appAppearanceRaw) {
                        ForEach(AppAppearance.allCases) { mode in
                            Text(mode.rawValue).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("浅色为清透白绿，深色为极简黑绿（WeChat / Fomo 风格）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // 2. Generic Custom LLM Configuration
                Section {
                    ForEach(profiles) { profile in
                        let isActive = (profile.id == activeProfileID)
                        let hasKey = !LLMConfigStore.apiKey(for: profile).isEmpty || profile.isLocalEndpoint
                        HStack(spacing: 10) {
                            Button {
                                activeProfileID = profile.id
                                LLMConfigStore.setActiveProfileID(profile.id)
                                showStatus("已切换当前模型：\(profile.name)（\(profile.model)）")
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isActive ? WQTheme.accent : Color.secondary.opacity(0.45))
                                        .font(.system(size: 19))
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(profile.name)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.primary)
                                            if !hasKey {
                                                RexBadge(text: "未填 Key", color: WQTheme.amber)
                                            }
                                            if !profile.supportsJSONMode {
                                                RexBadge(text: "兼容文本JSON", color: .secondary)
                                            }
                                        }
                                        Text("\(profile.model.isEmpty ? "未设模型" : profile.model) · \(shortHost(profile.baseURL))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Button {
                                editingProfile = profile
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.subheadline)
                                    .foregroundStyle(WQTheme.accent)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                        }
                        .swipeActions(edge: .trailing) {
                            if profiles.count > 1 {
                                Button("删除", role: .destructive) {
                                    pendingDeleteProfile = profile
                                }
                            }
                        }
                    }

                    Button {
                        addingProfile = true
                    } label: {
                        Label("添加自定义模型 / 服务商", systemImage: "plus.circle.fill")
                            .foregroundStyle(WQTheme.accent)
                    }

                    Button {
                        Task { await testActiveModel() }
                    } label: {
                        HStack {
                            Label(testing ? "正在测试 \(activeProfile.name)…" : "测试当前模型连接", systemImage: "bolt.horizontal.circle")
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing)
                } header: {
                    Text("AI 模型配置（支持任意 OpenAI 兼容接口）")
                } footer: {
                    Text("支持 DeepSeek、OpenAI、Gemini、OpenRouter、硅基流动、火山方舟、通义千问、本地 Ollama 或任意自建 /v1 中转。每个会话也可以在「会话设置」里单独指定模型。")
                }

                // 3. WeChat Direct Data Access
                Section("微信数据（直接读取，无需导出）") {
                    if let wcStatus {
                        if wcStatus.buildPatched {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("当前系统版本（\(wcStatus.buildString)）暂不支持默认直读通道")
                                    .foregroundStyle(WQTheme.danger).font(.caption.weight(.medium))
                                Text("可先打开下方「诊断 / 自检」查看连接状态，或使用「手动导入文件」继续生成日报。")
                                    .foregroundStyle(.secondary).font(.caption)
                            }
                        } else if wcStatus.appGroup == nil {
                            Text("签名缺少 App Group（build \(wcStatus.buildString)）。请用 AltStore/SideStore/Impactor 重新签名安装。")
                                .foregroundStyle(WQTheme.coral).font(.caption)
                        } else if wcStatus.apps.isEmpty {
                            Text("没找到已安装的微信（build \(wcStatus.buildString)）。")
                                .foregroundStyle(WQTheme.amber).font(.caption)
                        } else {
                            Text("微信：\(wcStatus.apps.joined(separator: ", "))；build \(wcStatus.buildString)；\(wcStatus.dbFound ? "找到 \(wcStatus.accounts.count) 个账号数据库" : "容器可访问，但数据库没找到")")
                                .foregroundStyle(wcStatus.dbFound ? Color.secondary : WQTheme.amber).font(.caption)
                        }
                        if wcStatus.accounts.count > 1 {
                            Picker("切换微信账号", selection: $selectedAccountID) {
                                ForEach(wcStatus.accounts) { acc in
                                    Text(acc.label).tag(acc.id)
                                }
                            }
                            .onChange(of: selectedAccountID) { oldID, newID in
                                guard !oldID.isEmpty, !newID.isEmpty, newID != Snapshot.liveAccount?.id else { return }
                                UserDefaults.standard.set(newID, forKey: WeChatAccess.selectedAccountKey)
                                Task { await scanLive(preferredAccountID: newID) }
                            }
                        }
                    }
                    Button(scanning ? "扫描中…" : "扫描微信（直接读取）") {
                        Task { await scanLive(preferredAccountID: selectedAccountID.isEmpty ? nil : selectedAccountID) }
                    }
                    .disabled(scanning)
                    Text(Snapshot.exists
                         ? (Snapshot.isLive ? "当前数据：\(Snapshot.liveAccount?.label ?? "本次直接扫描")" : "当前数据：之前导入的文件，\(Snapshot.importedAt?.formatted() ?? "未知")")
                         : "还没有数据")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("清除微信本地副本", role: .destructive) {
                        confirmClearSnapshot = true
                    }
                }

                Section("备用：手动导入文件") {
                    Text("只在「扫描微信」失败时使用（支持多选 sqlite/wal/shm 或 zip 包）。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("导入微信数据库文件…") { importing = true }
                }

                Section("待办通知与灵感分类") {
                    HStack {
                        Text("本地通知权限")
                        Spacer()
                        Text(notifStatusText).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("申请 / 刷新通知权限") {
                        Task {
                            _ = await NotificationManager.requestPermissionIfNeeded()
                            await refreshNotifStatus()
                        }
                    }
                    Toggle("提取待办时自动设到期提醒", isOn: $autoNotifyTodos)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("灵感分类标签（逗号分隔）").font(.caption).foregroundStyle(.secondary)
                        TextField("技术/AI,产品/设计,...", text: $inspirationCategories)
                            .font(.subheadline)
                    }
                }

                Section("本地缓存与分析记录") {
                    HStack {
                        Text("已缓存关注群清洗消息")
                        Spacer()
                        Text("\(LocalStore.shared.totalCachedMessageCount()) 条")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("仅清理本地消息与图片OCR缓存") {
                        do {
                            try LocalStore.shared.clearCachedMessagesOnly()
                            model.reloadChats()
                            status = "已清理本地消息与OCR缓存（待办/灵感/总结保留）"
                        } catch {
                            status = error.localizedDescription
                        }
                    }
                    Button("清空已生成的待办 / 灵感 / 总结与水位线", role: .destructive) {
                        confirmClearAnalysis = true
                    }
                }

                Section("诊断") {
                    NavigationLink("打开诊断 / 自检页（访问策略、备份恢复状态）") { DiagnosticsView() }
                    Button("生成诊断（只含结构/字段/压缩统计，不含聊天内容）") {
                        let wcDetail = wcStatus?.detail ?? "（还没扫描过，先点上面的「扫描微信」）"
                        diag = "-- WeChat access --\n\(wcDetail)\n\n-- DB schema --\n\(ChatRepo.diagnostics())"
                    }
                    if !diag.isEmpty {
                        Text(diag).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Button("复制诊断") { UIPasteboard.general.string = diag; showStatus("已复制诊断信息") }
                    }
                }

            }
            .navigationTitle("设置")
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                if !status.isEmpty {
                    TopStatusBanner(text: status, isError: statusIsError) {
                        withAnimation(.snappy(duration: 0.2)) { status = "" }
                    }
                }
            }
            .confirmationDialog("清除微信本地副本？", isPresented: $confirmClearSnapshot, titleVisibility: .visible) {
                Button("清除副本", role: .destructive) {
                    Snapshot.clear()
                    model.chats = []
                    model.selected = []
                    showStatus("已清除微信副本（待办、灵感与日报仍保留）")
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将移除本机临时读取的微信数据库副本及当前勾选状态；已生成的待办、灵感与日报不受影响。")
            }
            .confirmationDialog("清空全部历史分析记录？", isPresented: $confirmClearAnalysis, titleVisibility: .visible) {
                Button("确认清空", role: .destructive) {
                    do {
                        try LocalStore.shared.clearAnalysisData(includeWatermarks: true)
                        model.reloadDerivedData()
                        model.reloadChats()
                        showStatus("已清空全部历史分析记录与增量水位线")
                    } catch {
                        showStatus(error.localizedDescription, isError: true)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此操作不可撤销，会删除所有已生成的待办、灵感、群聊日报及增量分析进度。")
            }
            .confirmationDialog(
                "删除模型配置「\(pendingDeleteProfile?.name ?? "")」？",
                isPresented: Binding(get: { pendingDeleteProfile != nil }, set: { if !$0 { pendingDeleteProfile = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除配置", role: .destructive) {
                    if let target = pendingDeleteProfile {
                        LLMConfigStore.delete(id: target.id)
                        reloadProfiles()
                        showStatus("已删除模型配置「\(target.name)」")
                    }
                    pendingDeleteProfile = nil
                }
                Button("取消", role: .cancel) { pendingDeleteProfile = nil }
            } message: {
                Text("删除后需重新填写 API 地址与密钥才能恢复该配置。")
            }
            .onChange(of: status) { _, newVal in
                guard !newVal.isEmpty else { return }
                let captured = statusToken
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3.2))
                    if statusToken == captured {
                        withAnimation(.snappy(duration: 0.2)) { status = "" }
                    }
                }
            }
            .sensoryFeedback(.success, trigger: statusToken)
            .sheet(item: $editingProfile) { profile in
                LLMProfileEditorSheet(
                    existing: profile,
                    canDelete: profiles.count > 1,
                    onSave: { updated, key, setActive in
                        LLMConfigStore.upsert(updated, apiKey: key)
                        if setActive { LLMConfigStore.setActiveProfileID(updated.id) }
                        reloadProfiles()
                        showStatus("已保存模型配置「\(updated.name)」")
                    },
                    onDelete: {
                        LLMConfigStore.delete(id: profile.id)
                        reloadProfiles()
                    }
                )
            }
            .sheet(isPresented: $addingProfile) {
                LLMProfileEditorSheet(
                    existing: nil,
                    canDelete: false,
                    onSave: { created, key, setActive in
                        LLMConfigStore.upsert(created, apiKey: key)
                        if setActive { LLMConfigStore.setActiveProfileID(created.id) }
                        reloadProfiles()
                        showStatus("已添加模型配置「\(created.name)」")
                    },
                    onDelete: {}
                )
            }
            .task {
                reloadProfiles()
                await refreshNotifStatus()
                if wcStatus == nil {
                    let s = await Task.detached(priority: .utility) { WeChatAccess.checkStatus() }.value
                    wcStatus = s
                    if selectedAccountID.isEmpty, let active = s.activeAccountID {
                        selectedAccountID = active
                    }
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    do {
                        let n = try Snapshot.importFiles(urls)
                        showStatus("已导入 \(n) 个文件")
                        model.reloadChats()
                    } catch {
                        showStatus(error.localizedDescription, isError: true)
                    }
                case .failure(let error):
                    showStatus(error.localizedDescription, isError: true)
                }
            }
    }

    private func showStatus(_ message: String, isError: Bool = false) {
        statusIsError = isError
        statusToken += 1
        withAnimation(.snappy(duration: 0.2)) {
            status = message
        }
    }

    private func reloadProfiles() {
        profiles = LLMConfigStore.loadProfiles()
        activeProfileID = LLMConfigStore.activeProfileID
    }

    private func shortHost(_ raw: String) -> String {
        URL(string: raw)?.host ?? raw
    }

    private func refreshNotifStatus() async {
        let s = await NotificationManager.authorizationStatus()
        switch s {
        case .authorized: notifStatusText = "已允许"
        case .provisional: notifStatusText = "临时允许"
        case .ephemeral: notifStatusText = "临时"
        case .denied: notifStatusText = "已拒绝（需去系统设置开启）"
        case .notDetermined: notifStatusText = "未申请"
        @unknown default: notifStatusText = "未知"
        }
    }

    private func scanLive(preferredAccountID: String? = nil) async {
        scanning = true
        status = ""
        defer { scanning = false }
        let checked = await Task.detached(priority: .userInitiated) { WeChatAccess.checkStatus() }.value
        wcStatus = checked
        let targetID = preferredAccountID ?? checked.activeAccountID
        if let targetID { selectedAccountID = targetID }
        do {
            let n = try await Task.detached(priority: .userInitiated) { try Snapshot.scanLive(preferredAccountID: targetID) }.value
            status = "扫描完成（\(Snapshot.liveAccount?.accountHash.prefix(8) ?? "")），读到 \(n) 个数据库文件"
            model.reloadChats()
        } catch {
            status = error.localizedDescription
        }
    }

    private func testActiveModel() async {
        testing = true
        defer { testing = false }
        do {
            let client = try DeepSeekClient.fromProfile(activeProfile)
            let reply = try await client.chat([["role": "user", "content": "回复一个字：好"]], temperature: 0)
            status = "\(activeProfile.name) 连接成功：\(reply.prefix(40))"
        } catch {
            status = "\(activeProfile.name) 连接失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - Generic Custom LLM Profile Editor Sheet

struct LLMProfileEditorSheet: View {
    let existing: LLMProfile?
    let canDelete: Bool
    let onSave: (LLMProfile, String, Bool) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var baseURL: String
    @State private var modelID: String
    @State private var apiKey: String
    @State private var showKey = false
    @State private var temperature: Double
    @State private var maxTokens: Int
    @State private var supportsJSONMode: Bool
    @State private var customHeadersText: String
    @State private var setAsActive: Bool

    @State private var fetchedModels: [String] = []
    @State private var fetchingModels = false
    @State private var testing = false
    @State private var feedback = ""

    private let maxTokenChoices = [0, 4096, 8192, 16384]

    init(existing: LLMProfile?,
         canDelete: Bool,
         onSave: @escaping (LLMProfile, String, Bool) -> Void,
         onDelete: @escaping () -> Void) {
        self.existing = existing
        self.canDelete = canDelete
        self.onSave = onSave
        self.onDelete = onDelete

        let p = existing ?? LLMProfile(name: "新模型配置", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini")
        _name = State(initialValue: p.name)
        _baseURL = State(initialValue: p.baseURL)
        _modelID = State(initialValue: p.model)
        _apiKey = State(initialValue: existing.map { LLMConfigStore.apiKey(for: $0) } ?? "")
        _temperature = State(initialValue: p.temperature)
        _maxTokens = State(initialValue: p.maxTokens)
        _supportsJSONMode = State(initialValue: p.supportsJSONMode)
        let hdrLines = p.customHeaders.sorted(by: { $0.key < $1.key }).map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        _customHeadersText = State(initialValue: hdrLines)
        _setAsActive = State(initialValue: existing == nil || existing?.id == LLMConfigStore.activeProfileID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("一键填入常见服务商") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(LLMPreset.all) { preset in
                                Button {
                                    applyPreset(preset)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(preset.name)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.primary)
                                        Text(preset.defaultModel.isEmpty ? "自定义" : preset.defaultModel)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(WQTheme.surfaceMuted)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("基本参数（OpenAI /v1 协议）") {
                    TextField("配置名称（如 OpenRouter / 豆包）", text: $name)
                    TextField("Base URL（如 https://api.openai.com/v1）", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    HStack {
                        if showKey {
                            TextField("API Key（本地模型可留空）", text: $apiKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("API Key（本地模型可留空）", text: $apiKey)
                        }
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack {
                        TextField("模型 ID（如 gpt-4o-mini）", text: $modelID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            Task { await loadModels() }
                        } label: {
                            if fetchingModels {
                                ProgressView()
                            } else {
                                Text("拉取模型")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(WQTheme.accent)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(fetchingModels)
                    }

                    if !fetchedModels.isEmpty {
                        Picker("从接口选择模型 (\(fetchedModels.count))", selection: $modelID) {
                            ForEach(fetchedModels, id: \.self) { m in
                                Text(m).tag(m)
                            }
                        }
                    }
                }

                Section("高级参数") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("默认温度 (Temperature)")
                            Spacer()
                            Text(String(format: "%.2f", temperature))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $temperature, in: 0...1.2, step: 0.05)
                            .tint(WQTheme.accent)
                    }

                    Picker("最大输出 Token", selection: $maxTokens) {
                        Text("不限制（由服务商默认）").tag(0)
                        ForEach(maxTokenChoices.filter { $0 > 0 }, id: \.self) { n in
                            Text("\(n)").tag(n)
                        }
                    }

                    Toggle(isOn: $supportsJSONMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("发送 response_format: json_object")
                            Text("推理模型（如 R1 / o1）或部分代理不支持时请关闭，App 仍会自动解析 JSON")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(WQTheme.accent)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("自定义请求头（可选，每行 Key: Value）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("HTTP-Referer: https://example.com", text: $customHeadersText, axis: .vertical)
                            .font(.system(.caption, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .lineLimit(2...4)
                    }

                    Toggle("保存后设为当前默认模型", isOn: $setAsActive)
                        .tint(WQTheme.accent)
                }

                Section {
                    Button {
                        Task { await testDraft() }
                    } label: {
                        HStack {
                            Label(testing ? "测试连接中…" : "测试此配置连接", systemImage: "bolt.fill")
                                .foregroundStyle(WQTheme.accent)
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing)

                    if !feedback.isEmpty {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(feedback.contains("成功") || feedback.contains("拉取到") ? WQTheme.accent : WQTheme.coral)
                    }
                }

                if canDelete {
                    Section {
                        Button("删除此模型配置", role: .destructive) {
                            onDelete()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "添加模型配置" : "编辑模型配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let profile = buildDraftProfile()
                        onSave(profile, apiKey, setAsActive)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func applyPreset(_ preset: LLMPreset) {
        name = preset.name
        baseURL = preset.baseURL
        if !preset.defaultModel.isEmpty { modelID = preset.defaultModel }
        supportsJSONMode = preset.supportsJSONMode
        feedback = preset.note
    }

    private func parseHeaders() -> [String: String] {
        var out: [String: String] = [:]
        for raw in customHeadersText.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if !k.isEmpty && !v.isEmpty { out[k] = v }
        }
        return out
    }

    private func buildDraftProfile() -> LLMProfile {
        LLMProfile(
            id: existing?.id ?? UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: modelID.trimmingCharacters(in: .whitespacesAndNewlines),
            temperature: temperature,
            maxTokens: maxTokens,
            supportsJSONMode: supportsJSONMode,
            customHeaders: parseHeaders()
        )
    }

    private func loadModels() async {
        fetchingModels = true
        feedback = ""
        defer { fetchingModels = false }
        do {
            var p = buildDraftProfile()
            if p.model.isEmpty { p.model = "placeholder" }
            let client = try DeepSeekClient.fromProfile(p, apiKey: apiKey)
            let models = try await client.fetchModels()
            fetchedModels = models
            if modelID.isEmpty, let first = models.first { modelID = first }
            feedback = "拉取到 \(models.count) 个可用模型"
        } catch {
            feedback = "拉取失败：\(error.localizedDescription)"
        }
    }

    private func testDraft() async {
        testing = true
        feedback = ""
        defer { testing = false }
        do {
            let client = try DeepSeekClient.fromProfile(buildDraftProfile(), apiKey: apiKey)
            let reply = try await client.chat([["role": "user", "content": "回复一个字：好"]], temperature: 0)
            feedback = "连接成功：\(reply.prefix(40))"
        } catch {
            feedback = "连接失败：\(error.localizedDescription)"
        }
    }
}
