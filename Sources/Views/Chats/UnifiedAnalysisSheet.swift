import SwiftUI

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

