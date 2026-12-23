import Foundation
import WeChatData

enum AnalysisRange: String, CaseIterable, Identifiable {
    case incremental = "仅新消息"
    case day = "24 小时"
    case threeDays = "3 天"
    case week = "7 天"
    case month = "30 天"
    case quarter = "90 天"
    case halfYear = "半年"
    case allHistory = "全部历史"
    case custom = "自定义日期"

    var id: String { rawValue }

    var sinceDate: Date? {
        let days: Double
        switch self {
        case .incremental, .allHistory, .custom: return nil
        case .day: days = 1
        case .threeDays: days = 3
        case .week: days = 7
        case .month: days = 30
        case .quarter: days = 90
        case .halfYear: days = 180
        }
        return Date().addingTimeInterval(-days * 86_400)
    }
}

enum MessageCapOption: Int, CaseIterable, Identifiable {
    case cap800 = 800
    case cap2000 = 2000
    case cap5000 = 5000
    case unlimited = 0

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .cap800: return "最多 800 条/群"
        case .cap2000: return "最多 2000 条/群"
        case .cap5000: return "最多 5000 条/群"
        case .unlimited: return "不限条数"
        }
    }
}

struct AnalysisOptions: Equatable {
    var wantSummary: Bool = true
    var wantTodos: Bool = true
    var wantInspirations: Bool = true
    var enableImageOCR: Bool = true
    var range: AnalysisRange = .incremental
    var reportMode: ReportMode = .full
    var customStart: Date = Calendar.current.date(byAdding: .day, value: -60, to: Date()) ?? Date()
    var customEnd: Date = Date()
    var messageCap: MessageCapOption = .cap2000
    var extraInstruction: String = ""

    static func fromDefaults() -> AnalysisOptions {
        let d = UserDefaults.standard
        var opts = AnalysisOptions()
        if let rawRange = d.string(forKey: "chats_defaultRange"), let r = AnalysisRange(rawValue: rawRange) {
            opts.range = r
        }
        if let rawMode = d.string(forKey: "chats_defaultReportMode"), let m = ReportMode(rawValue: rawMode) {
            opts.reportMode = m
        }
        if d.object(forKey: "chats_defaultMessageCap") != nil,
           let cap = MessageCapOption(rawValue: d.integer(forKey: "chats_defaultMessageCap")) {
            opts.messageCap = cap
        }
        if d.object(forKey: "chats_defaultEnableOCR") != nil {
            opts.enableImageOCR = d.bool(forKey: "chats_defaultEnableOCR")
        }
        return opts
    }

    var hasAnyTarget: Bool { wantSummary || wantTodos || wantInspirations }

    var effectiveWindowLabel: String {
        if range == .custom {
            let f = DateFormatter()
            f.dateFormat = "yy/MM/dd"
            return "\(f.string(from: customStart))-\(f.string(from: customEnd))"
        }
        return range.rawValue
    }
}

struct PipelineEstimate {
    let options: AnalysisOptions
    let totalChats: Int
    let activeChats: Int
    let totalMessages: Int
    let totalChars: Int
    let ocrRecognizedImages: Int
    let cappedChatsCount: Int
    let perChat: [(chat: ChatItem, msgs: [Msg])]
}

struct UnifiedRunReport {
    var processedChats: Int = 0
    var skippedEmptyChats: Int = 0
    var createdSummaries: Int = 0
    var createdTodos: Int = 0
    var createdInspirations: Int = 0
    var scheduledNotifications: Int = 0
    var ocrImagesCount: Int = 0
    var errors: [String] = []
}

// MARK: - Deterministic Local Chat Analytics (Zero-Hallucination Stats)

struct ChatSessionStats {
    let totalMessages: Int
    let activeUserCount: Int
    let timeSpan: String
    let topSpeakers: [SummaryDigest.SpeakerStat]
    let nightOwl: SummaryDigest.NightOwl?

    private static func cleanSpeakerName(_ raw: String) -> String {
        let invisible: Set<UnicodeScalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}",
            "\u{FEFF}", "\u{3164}", "\u{115F}", "\u{1160}", "\u{00A0}", "\u{2800}"
        ]
        let filtered = String(raw.unicodeScalars.filter { scalar in
            !invisible.contains(scalar) && !CharacterSet.controlCharacters.contains(scalar)
        }).trimmingCharacters(in: .whitespacesAndNewlines)
        return filtered.isEmpty ? "匿名群友" : filtered
    }

    static func compute(from msgs: [Msg], maxSpeakers: Int = 5) -> ChatSessionStats {
        guard !msgs.isEmpty else {
            return ChatSessionStats(totalMessages: 0, activeUserCount: 0, timeSpan: "", topSpeakers: [], nightOwl: nil)
        }

        var counts: [String: Int] = [:]
        for m in msgs {
            let name = cleanSpeakerName(m.sender)
            counts[name, default: 0] += 1
        }

        let sortedSpeakers = counts.sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            return a.key < b.key
        }
        let top = sortedSpeakers.prefix(maxSpeakers).map {
            SummaryDigest.SpeakerStat(name: $0.key, count: $0.value, traits: [], words: [])
        }

        // Time span formatting
        let firstDate = msgs.first!.time
        let lastDate = msgs.last!.time
        let cal = Calendar.current
        let timeFmt = DateFormatter()
        let span: String
        if cal.isDate(firstDate, inSameDayAs: lastDate) {
            timeFmt.dateFormat = "HH:mm"
            span = "\(timeFmt.string(from: firstDate)) - \(timeFmt.string(from: lastDate))"
        } else {
            timeFmt.dateFormat = "MM-dd HH:mm"
            span = "\(timeFmt.string(from: firstDate)) ~ \(timeFmt.string(from: lastDate))"
        }

        // Night owl (23:00 - 06:00)
        struct OwlAcc {
            var lateCount = 0
            var latestScore = -1   // minutes from 23:00 (0 .. 419)
            var latestTime: Date = .distantPast
            var lastText: String = ""
        }
        var owls: [String: OwlAcc] = [:]
        for m in msgs {
            let comps = cal.dateComponents([.hour, .minute], from: m.time)
            let h = comps.hour ?? 12
            let min = comps.minute ?? 0
            let isLate = (h >= 23 || h < 6)
            guard isLate else { continue }
            let score = (h >= 23 ? (h - 23) : (h + 1)) * 60 + min
            let sender = cleanSpeakerName(m.sender)
            var acc = owls[sender] ?? OwlAcc()
            acc.lateCount += 1
            if score >= acc.latestScore {
                acc.latestScore = score
                acc.latestTime = m.time
                acc.lastText = String(m.text.prefix(80))
            }
            owls[sender] = acc
        }

        var nightOwl: SummaryDigest.NightOwl?
        if let best = owls.max(by: { a, b in
            if a.value.latestScore != b.value.latestScore {
                return a.value.latestScore < b.value.latestScore
            }
            return a.value.lateCount < b.value.lateCount
        }) {
            let hm = DateFormatter()
            hm.dateFormat = "HH:mm"
            let title: String
            if best.value.latestScore >= 240 { // >= 03:00
                title = "凌晨修仙大师"
            } else if best.value.latestScore >= 120 { // >= 01:00
                title = "深夜守夜冠军"
            } else {
                title = "午夜活跃担当"
            }
            nightOwl = SummaryDigest.NightOwl(
                name: best.key,
                title: title,
                latestTime: hm.string(from: best.value.latestTime),
                lateCount: best.value.lateCount,
                lastMessage: best.value.lastText
            )
        }

        return ChatSessionStats(
            totalMessages: msgs.count,
            activeUserCount: counts.count,
            timeSpan: span,
            topSpeakers: top,
            nightOwl: nightOwl
        )
    }
}

enum Pipelines {
    static let maxChunkChars = 14_000

    static let defaultInspirationCategories = [
        "技术/AI", "产品/设计", "商业/思考", "资料/链接", "工具/代码", "生活/金句"
    ]

    static func inspirationCategories() -> [String] {
        let raw = UserDefaults.standard.string(forKey: "inspirationCategories") ?? ""
        let parsed = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parsed.isEmpty ? defaultInspirationCategories : parsed
    }

    private static let msgFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        f.locale = Locale(identifier: "zh_CN")
        return f
    }()

    private static let isoParsers: [DateFormatter] = {
        let formats = ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"]
        return formats.map { fmt in
            let f = DateFormatter()
            f.dateFormat = fmt
            f.locale = Locale(identifier: "en_US_POSIX")
            return f
        }
    }()

    static func parseFlexibleDate(_ s: String?) -> Date? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if let iso = ISO8601DateFormatter().date(from: s) { return iso }
        for f in isoParsers {
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    static func chunks(for msgs: [Msg]) -> [String] {
        var out: [String] = []
        var cur = ""
        for m in msgs {
            let line = "[\(msgFormatter.string(from: m.time))] \(m.sender): \(m.text)\n"
            if !cur.isEmpty && cur.count + line.count > maxChunkChars {
                out.append(cur)
                cur = ""
            }
            cur += line
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    static func prepareUnified(chats: [ChatItem],
                               options: AnalysisOptions,
                               onProgress: (@Sendable (String) -> Void)? = nil) throws -> PipelineEstimate {
        if !Snapshot.exists {
            try? Snapshot.ensureAvailable()
        }

        var perChat: [(ChatItem, [Msg])] = []
        var totalMsgs = 0
        var totalChars = 0
        var active = 0
        var ocrTotal = 0
        var cappedCount = 0

        let primaryKind: PipelineKind = options.wantSummary ? .summary : (options.wantTodos ? .todo : .inspiration)
        let startOfCustom = Calendar.current.startOfDay(for: min(options.customStart, options.customEnd))
        let endOfCustom = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: max(options.customStart, options.customEnd)) ?? max(options.customStart, options.customEnd)

        for chat in chats {
            let wm = (options.range == .incremental) ? LocalStore.shared.watermark(chatID: chat.id, pipeline: primaryKind) : nil
            let fallbackSince = Date().addingTimeInterval(-7 * 86_400)

            let querySince: Date?
            let queryUntil: Date?
            switch options.range {
            case .incremental:
                querySince = (wm == nil || wm!.lastMsgTime <= 0) ? fallbackSince : nil
                queryUntil = nil
            case .custom:
                querySince = startOfCustom
                queryUntil = endOfCustom
            case .allHistory:
                querySince = nil
                queryUntil = nil
            default:
                querySince = options.range.sinceDate
                queryUntil = nil
            }

            if options.enableImageOCR && Snapshot.exists {
                onProgress?("识别图片文字：\(chat.name)…")
                if options.range == .incremental, let wm, wm.lastMsgTime > 0 {
                    ocrTotal += ChatRepo.enrichImagesWithOCR(for: chat, afterTime: wm.lastMsgTime)
                } else {
                    ocrTotal += ChatRepo.enrichImagesWithOCR(for: chat, since: querySince, until: queryUntil)
                }
            }

            let limit = options.messageCap.rawValue > 0 ? options.messageCap.rawValue : nil
            var msgs: [Msg]
            if options.range == .incremental, let wm, wm.lastMsgTime > 0 {
                msgs = (try? ChatRepo.messages(for: chat, afterTime: wm.lastMsgTime, afterLocalID: wm.lastMsgLocalID, limitLatest: limit, forLLM: true)) ?? []
            } else {
                msgs = (try? ChatRepo.messages(for: chat, since: querySince, until: queryUntil, limitLatest: limit, forLLM: true)) ?? []
            }

            if let limit, msgs.count >= limit {
                cappedCount += 1
            }

            if !msgs.isEmpty {
                active += 1
                totalMsgs += msgs.count
                totalChars += chunks(for: msgs).reduce(0) { $0 + $1.count }
            }
            perChat.append((chat, msgs))
        }

        return PipelineEstimate(
            options: options,
            totalChats: chats.count,
            activeChats: active,
            totalMessages: totalMsgs,
            totalChars: totalChars,
            ocrRecognizedImages: ocrTotal,
            cappedChatsCount: cappedCount,
            perChat: perChat
        )
    }

    static func runUnified(estimate: PipelineEstimate,
                           client: DeepSeekClient,
                           autoNotifyTodos: Bool,
                           onProgress: @Sendable (String) -> Void) async -> UnifiedRunReport {
        var report = UnifiedRunReport()
        report.ocrImagesCount = estimate.ocrRecognizedImages

        let opts = estimate.options
        let nowStr = msgFormatter.string(from: Date())
        let categories = inspirationCategories().joined(separator: "、")

        for (chat, msgs) in estimate.perChat {
            guard !msgs.isEmpty else {
                report.skippedEmptyChats += 1
                continue
            }

            let effectiveMode: ReportMode = chat.reportMode.flatMap(ReportMode.init(rawValue:)) ?? opts.reportMode
            let effectiveClient: DeepSeekClient
            if let overrideID = chat.modelProfileID, !overrideID.isEmpty,
               let customClient = try? DeepSeekClient.fromSettings(profileID: overrideID) {
                effectiveClient = customClient
            } else {
                effectiveClient = client
            }

            let mergedCustomPrompt = [chat.customPrompt, opts.extraInstruction]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")

            let systemPrompt = buildUnifiedSystemPrompt(
                options: opts,
                reportMode: effectiveMode,
                isGroup: chat.isGroup,
                customPrompt: mergedCustomPrompt,
                nowStr: nowStr,
                categories: categories
            )

            let localStats = ChatSessionStats.compute(from: msgs, maxSpeakers: effectiveMode == .concise ? 3 : 5)
            let statsHint: String = {
                let topStr = localStats.topSpeakers.map { "\($0.name)(\($0.count)条)" }.joined(separator: "、")
                var lines = ["本地精确统计：共 \(localStats.totalMessages) 条消息，\(localStats.activeUserCount) 位发言者，时段 \(localStats.timeSpan)"]
                if !topStr.isEmpty { lines.append("话唠榜实测：\(topStr)") }
                if let owl = localStats.nightOwl {
                    lines.append("深夜最晚(23:00-06:00)：\(owl.name) \(owl.latestTime)（深夜\(owl.lateCount)条）")
                }
                return lines.joined(separator: "\n")
            }()

            onProgress("正在分析：\(chat.name)（\(effectiveClient.profileName)）…")
            let parts = chunks(for: msgs)
            var chunkDigests: [SummaryDigest] = []
            var extractedTodos: [TodoItem] = []
            var extractedCards: [InspirationCard] = []

            do {
                for (i, part) in parts.enumerated() {
                    if parts.count > 1 {
                        onProgress("正在分析：\(chat.name) (\(i + 1)/\(parts.count))…")
                    }
                    let userPrompt = """
                    会话：\(chat.name)（\(chat.isGroup ? "群聊" : "单聊")，模式：\(effectiveMode.rawValue)，第 \(i + 1)/\(parts.count) 段）
                    \(statsHint)

                    聊天记录：
                    \(part)
                    """
                    let dict = try await effectiveClient.chatJSONObject([
                        ["role": "system", "content": systemPrompt],
                        ["role": "user", "content": userPrompt],
                    ])

                    if opts.wantSummary {
                        let rawDigestObj = (dict["digest"] as? [String: Any]) ?? dict
                        if let digest = parseDigest(from: rawDigestObj, reportMode: effectiveMode) {
                            chunkDigests.append(digest)
                        }
                    }

                    if opts.wantTodos {
                        for rt in FlexibleJSON.dictArray(dict["todos"]) {
                            guard let title = FlexibleJSON.string(rt["title"]) else { continue }
                            let prioStr = FlexibleJSON.string(rt["priority"])?.lowercased() ?? "medium"
                            let prio = TodoPriority(rawValue: prioStr) ?? .medium
                            extractedTodos.append(TodoItem(
                                id: UUID().uuidString,
                                chatID: chat.id,
                                chatName: chat.name,
                                title: title,
                                detail: FlexibleJSON.string(rt["detail"]) ?? "",
                                owner: FlexibleJSON.string(rt["owner"]) ?? "我",
                                priority: prio,
                                status: .open,
                                dueAt: parseFlexibleDate(FlexibleJSON.string(rt["due_iso"])),
                                remindAt: nil,
                                notificationID: nil,
                                sourceSender: FlexibleJSON.string(rt["source_sender"]) ?? "",
                                sourceQuote: FlexibleJSON.string(rt["source_quote"]) ?? "",
                                msgTime: parseFlexibleDate(FlexibleJSON.string(rt["msg_time"])),
                                createdAt: Date()
                            ))
                        }
                    }

                    if opts.wantInspirations {
                        let cardsRaw = dict["cards"] ?? dict["inspirations"]
                        for rc in FlexibleJSON.dictArray(cardsRaw) {
                            guard let title = FlexibleJSON.string(rc["title"]),
                                  let content = FlexibleJSON.string(rc["content"] ?? rc["summary"]) else { continue }
                            let cleanURL = FlexibleJSON.string(rc["source_url"] ?? rc["url"])
                            let validURL = (cleanURL?.hasPrefix("http") == true) ? cleanURL : nil
                            let cleanTags = FlexibleJSON.stringArray(rc["tags"])
                            extractedCards.append(InspirationCard(
                                id: UUID().uuidString,
                                chatID: chat.id,
                                chatName: chat.name,
                                title: title,
                                content: content,
                                category: FlexibleJSON.string(rc["category"]) ?? "随想",
                                tags: Array(cleanTags.prefix(4)),
                                sourceURL: validURL,
                                sourceSender: FlexibleJSON.string(rc["source_sender"]) ?? "",
                                sourceQuote: FlexibleJSON.string(rc["source_quote"]) ?? "",
                                starred: false,
                                msgTime: parseFlexibleDate(FlexibleJSON.string(rc["msg_time"])),
                                createdAt: Date()
                            ))
                        }
                    }
                }

                // Persist Summary Digest (enriched with deterministic local stats)
                if opts.wantSummary && !chunkDigests.isEmpty {
                    var finalDigest: SummaryDigest
                    if chunkDigests.count == 1 {
                        finalDigest = chunkDigests[0]
                    } else {
                        onProgress("合并多段日报：\(chat.name)…")
                        finalDigest = (try? await mergeDigests(chatName: chat.name, reportMode: effectiveMode, partials: chunkDigests, client: effectiveClient)) ?? combineDigestsLocally(chunkDigests)
                    }
                    finalDigest = attachDeterministicStats(to: finalDigest, stats: localStats, mode: effectiveMode)

                    let windowLabel = opts.effectiveWindowLabel
                    let md = finalDigest.toMarkdown(chatName: chat.name, windowLabel: windowLabel)
                    let record = SummaryRecord(
                        id: UUID().uuidString,
                        chatID: chat.id,
                        chatName: chat.name,
                        windowLabel: windowLabel,
                        rangeStart: msgs.first?.time,
                        rangeEnd: msgs.last?.time,
                        msgCount: msgs.count,
                        markdown: md,
                        digest: finalDigest,
                        createdAt: Date()
                    )
                    try LocalStore.shared.insertSummary(record)
                    if opts.range != .custom {
                        saveWatermark(chat: chat, msgs: msgs, kind: .summary)
                    }
                    report.createdSummaries += 1
                }

                // Persist Todos
                if opts.wantTodos {
                    let inserted = try LocalStore.shared.insertTodosDeduplicated(extractedTodos)
                    if autoNotifyTodos {
                        for var item in inserted {
                            if let due = item.dueAt, due > Date() {
                                if let nid = await NotificationManager.scheduleReminder(for: item, at: due) {
                                    item.remindAt = due
                                    item.notificationID = nid
                                    try? LocalStore.shared.upsertTodo(item)
                                    report.scheduledNotifications += 1
                                }
                            }
                        }
                    }
                    if opts.range != .custom {
                        saveWatermark(chat: chat, msgs: msgs, kind: .todo)
                    }
                    report.createdTodos += inserted.count
                }

                // Persist Inspirations
                if opts.wantInspirations {
                    let inserted = try LocalStore.shared.insertInspirationsDeduplicated(extractedCards)
                    if opts.range != .custom {
                        saveWatermark(chat: chat, msgs: msgs, kind: .inspiration)
                    }
                    report.createdInspirations += inserted.count
                }

                if opts.range != .custom {
                    saveWatermark(chat: chat, msgs: msgs, kind: .combined)
                }
                report.processedChats += 1
            } catch {
                report.errors.append("\(chat.name)：\(error.localizedDescription)")
            }
        }

        return report
    }

    // MARK: - Daily Report Prompt Builder (Inspired by 群聊日报提示词 V1)

    private static func buildUnifiedSystemPrompt(options: AnalysisOptions,
                                                 reportMode: ReportMode,
                                                 isGroup: Bool,
                                                 customPrompt: String,
                                                 nowStr: String,
                                                 categories: String) -> String {
        var schemaFields: [String] = []
        var rules: [String] = [
            "你是顶级的微信群聊日报主编与个人知识幕僚。只依据提供的真实聊天记录（含 [图片文字: ...] OCR 内容与 [分享] 链接）与本地精确统计进行分析，严禁编造任何未出现的人名、链接、数据或发言。",
            "必须只输出一个合法 JSON 对象，所有字符串内若出现双引号请用中文引号“”代替以免破坏 JSON。"
        ]

        if !customPrompt.isEmpty {
            rules.append("【用户自定义分析指令（请优先重点落实）】：\(customPrompt)")
        }

        if options.wantSummary {
            if reportMode == .concise {
                schemaFields.append("""
                "digest": {
                  "headline": "一句话点透本期最核心动态/结论（<=35字，必须含具体事实，拒绝空话）",
                  "mood_tag": "4字氛围标签，如 技术热议 / 投研复盘 / 需求对齐 / 资讯共享 / 日常闲聊",
                  "participants": ["核心发言人1", "核心发言人2"],
                  "topics": [
                    {
                      "title": "热点话题名称（最多3个）",
                      "category": "话题分类，如 技术/产品/投资/工具/生活",
                      "detail": "起因、核心观点/方案/具体数字与分歧点（60~140字）",
                      "conclusion": "当前进展或最终结论",
                      "keywords": ["关键词1", "关键词2"],
                      "participants": ["参与人"],
                      "quote": "发言人: 最有代表性的一句原话",
                      "heat_percent": 45,
                      "mention_count": 20
                    }
                  ],
                  "important_messages": [
                    {
                      "sender": "发送者",
                      "time": "HH:mm",
                      "kind": "公告|通知|提醒|风险",
                      "priority": "high|medium|low",
                      "content": "重要消息要点"
                    }
                  ],
                  "decisions": ["已拍板结论1"],
                  "open_questions": ["待确认事项1"],
                  "speaker_profiles": [
                    { "name": "话唠榜成员名", "traits": ["发言风格特点"], "words": ["常用词"] }
                  ],
                  "word_cloud": [
                    { "word": "高频热词", "weight": 5, "category": "分类" }
                  ]
                }
                """)
                rules.append("- 简化版日报模式：聚焦最精华内容，热点话题最多 3 个（按热度从高到低，heat_percent 合计约 100），重要消息只保留真正关键的，热门词云提炼 8~12 个核心词（weight 为 1~5 整数）。")
            } else {
                schemaFields.append("""
                "digest": {
                  "headline": "一句话点透本期群聊最核心动态/结论（<=35字，必须有具体事实，严禁空话）",
                  "mood_tag": "4字氛围标签，如 技术热议 / 投研复盘 / 需求对齐 / 资讯共享 / 日常闲聊",
                  "participants": ["核心发言人1", "核心发言人2"],
                  "topics": [
                    {
                      "title": "热点话题名称（3~5个，按热度排序）",
                      "category": "话题分类，如 技术/AI/投资/工具/产品/职场/生活",
                      "detail": "按事件脉络还原：起因是什么、谁提出了什么具体方案/数字/分歧点（80~180字，细节饱满）",
                      "conclusion": "当前进展或最终结论",
                      "keywords": ["关键词1", "关键词2", "关键词3"],
                      "participants": ["主要参与人"],
                      "quote": "发言人: 最关键的一句代表性原话",
                      "heat_percent": 38,
                      "mention_count": 32
                    }
                  ],
                  "resources": [
                    {
                      "type": "教程|资讯|资源|工具",
                      "title": "分享的教程/文章/工具标题",
                      "sharer": "分享者昵称",
                      "summary": "内容简介（40~100字）",
                      "key_points": ["核心要点1", "核心要点2"],
                      "url": "原文中的http链接或空字符串"
                    }
                  ],
                  "important_messages": [
                    {
                      "sender": "发送者",
                      "time": "HH:mm",
                      "kind": "公告|通知|提醒|风险",
                      "priority": "high|medium|low",
                      "content": "重要消息内容"
                    }
                  ],
                  "dialogues": [
                    {
                      "highlight": "为什么有趣或有启发的一句话点评",
                      "topic": "所属语境",
                      "lines": ["发言人A: 原话1", "发言人B: 原话2"]
                    }
                  ],
                  "qa_pairs": [
                    {
                      "asker": "提问者",
                      "question": "具体问题",
                      "responder": "最佳回答者",
                      "answer": "提炼后的清晰解答"
                    }
                  ],
                  "decisions": ["已明确拍板的结论1"],
                  "open_questions": ["尚未解决的分歧或待确认事项1"],
                  "speaker_profiles": [
                    { "name": "话唠榜前3~5名昵称", "traits": ["发言特点1", "特点2"], "words": ["常用词1", "常用词2"] }
                  ],
                  "night_owl_title": "给深夜最晚活跃者起一个幽默称号（如 深夜Bug猎手 / 凌晨复盘大师）",
                  "word_cloud": [
                    { "word": "高频热词", "weight": 5, "category": "分类" }
                  ]
                }
                """)
                rules.append("- 完整版群日报模式（参考专业群聊日报结构）：")
                rules.append("  1) topics：3~5 个核心热点，写清起因、人物观点、数字细节与结论，给出 heat_percent（占比合计约100）和 mention_count；")
                rules.append("  2) resources：提取群里真正分享的教程、工具、文章、项目链接（保留真实 url，无则 []）；")
                rules.append("  3) important_messages：提取群公告、活动通知、重要变更或风险提示（无则 []）；")
                rules.append("  4) dialogues：精选 1~3 段最有趣、犀利或有共鸣的真实金句/神回复（无则 []）；")
                rules.append("  5) qa_pairs：提取群里有人提问且得到有效回答的干货问答（无则 []）；")
                rules.append("  6) speaker_profiles：结合本地话唠榜实测，为前几名高频发言者总结 2 个性格/发言特点与常用词；")
                rules.append("  7) word_cloud：提炼 12~18 个高频关键词，weight 为 1~5（5最热）。")
                if !isGroup {
                    rules.append("  注：当前为单聊，dialogues/speaker_profiles 如无必要可返回 []，重点聚焦核心议题、结论与重要信息。")
                }
            }
        }

        if options.wantTodos {
            schemaFields.append("""
            "todos": [
              {
                "title": "简明可执行待办(<=25字)",
                "detail": "上下文补充说明",
                "priority": "high|medium|low",
                "owner": "我 或 具体责任人",
                "due_iso": "YYYY-MM-DD HH:mm 或空字符串",
                "source_sender": "发言人",
                "source_quote": "触发该待办的原话",
                "msg_time": "YYYY-MM-DD HH:mm"
              }
            ]
            """)
            rules.append("- 待办只提取真正需要跟进/回复/交付的事项（最多 8 条）。当前时间 \(nowStr)，相对时间请换算成 YYYY-MM-DD HH:mm 填入 due_iso。无待办返回 []。")
        }

        if options.wantInspirations {
            schemaFields.append("""
            "cards": [
              {
                "title": "灵感/资料卡片标题(<=24字)",
                "content": "提炼后的核心洞察、方法论、技术要点或文章简介(60~160字)",
                "category": "优先选自：\(categories)",
                "tags": ["标签1", "标签2"],
                "source_url": "消息中的http链接或空字符串",
                "source_sender": "发言人",
                "source_quote": "金句或原话摘录",
                "msg_time": "YYYY-MM-DD HH:mm"
              }
            ]
            """)
            rules.append("- 灵感卡片宁缺毋滥（每段最多精选 5 张有长期收藏价值的观点、技术方案、金句或 [分享] 链接，务必保留真实 http 链接到 source_url）。无则返回 []。")
        }

        let schema = "{\n" + schemaFields.joined(separator: ",\n") + "\n}"
        return rules.joined(separator: "\n") + "\n\nJSON 结构模板：\n" + schema
    }

    // MARK: - Fault-Tolerant Digest Parsing & Merging

    static func parseDigest(from dict: [String: Any], reportMode: ReportMode = .full) -> SummaryDigest? {
        let rawTopics = FlexibleJSON.dictArray(dict["topics"])
        let topics: [SummaryDigest.Topic] = rawTopics.compactMap { t in
            guard let title = FlexibleJSON.string(t["title"]),
                  let detail = FlexibleJSON.string(t["detail"] ?? t["summary"] ?? t["content"]) else { return nil }
            return SummaryDigest.Topic(
                title: title,
                category: FlexibleJSON.string(t["category"]),
                detail: detail,
                conclusion: FlexibleJSON.string(t["conclusion"]),
                keywords: Array(FlexibleJSON.stringArray(t["keywords"]).prefix(5)),
                participants: FlexibleJSON.stringArray(t["participants"]),
                quote: FlexibleJSON.string(t["quote"]),
                heatPercent: FlexibleJSON.int(t["heat_percent"] ?? t["heatPercent"]),
                mentionCount: FlexibleJSON.int(t["mention_count"] ?? t["mentionCount"])
            )
        }

        let resources: [SummaryDigest.ResourceItem] = FlexibleJSON.dictArray(dict["resources"] ?? dict["tutorials"]).compactMap { r in
            guard let title = FlexibleJSON.string(r["title"]),
                  let summary = FlexibleJSON.string(r["summary"] ?? r["content"]) else { return nil }
            let rawURL = FlexibleJSON.string(r["url"] ?? r["link"])
            let validURL = (rawURL?.hasPrefix("http") == true) ? rawURL : nil
            return SummaryDigest.ResourceItem(
                type: FlexibleJSON.string(r["type"]) ?? "资源",
                title: title,
                sharer: FlexibleJSON.string(r["sharer"] ?? r["sender"]) ?? "群友",
                summary: summary,
                keyPoints: Array(FlexibleJSON.stringArray(r["key_points"] ?? r["keyPoints"]).prefix(5)),
                url: validURL
            )
        }

        let importantMessages: [SummaryDigest.ImportantMessage] = FlexibleJSON.dictArray(dict["important_messages"] ?? dict["importantMessages"]).compactMap { m in
            guard let content = FlexibleJSON.string(m["content"]) else { return nil }
            return SummaryDigest.ImportantMessage(
                sender: FlexibleJSON.string(m["sender"]) ?? "群友",
                time: FlexibleJSON.string(m["time"]),
                kind: FlexibleJSON.string(m["kind"] ?? m["type"]) ?? "通知",
                priority: FlexibleJSON.string(m["priority"])?.lowercased() ?? "medium",
                content: content
            )
        }

        let dialogues: [SummaryDigest.DialogueQuote] = FlexibleJSON.dictArray(dict["dialogues"] ?? dict["quotes"]).compactMap { d in
            let lines = FlexibleJSON.stringArray(d["lines"])
            let highlight = FlexibleJSON.string(d["highlight"] ?? d["comment"]) ?? ""
            guard !lines.isEmpty || !highlight.isEmpty else { return nil }
            return SummaryDigest.DialogueQuote(
                highlight: highlight.isEmpty ? "群内金句" : highlight,
                topic: FlexibleJSON.string(d["topic"]),
                lines: lines
            )
        }

        let qaPairs: [SummaryDigest.QAPair] = FlexibleJSON.dictArray(dict["qa_pairs"] ?? dict["qaPairs"]).compactMap { q in
            guard let question = FlexibleJSON.string(q["question"]),
                  let answer = FlexibleJSON.string(q["answer"]) else { return nil }
            return SummaryDigest.QAPair(
                asker: FlexibleJSON.string(q["asker"]) ?? "群友",
                question: question,
                responder: FlexibleJSON.string(q["responder"]) ?? "群友",
                answer: answer
            )
        }

        let speakerProfiles: [SummaryDigest.SpeakerStat] = FlexibleJSON.dictArray(dict["speaker_profiles"] ?? dict["top_speakers"]).compactMap { sp in
            guard let name = FlexibleJSON.string(sp["name"]) else { return nil }
            return SummaryDigest.SpeakerStat(
                name: name,
                count: FlexibleJSON.int(sp["count"]) ?? 0,
                traits: Array(FlexibleJSON.stringArray(sp["traits"] ?? sp["characteristics"]).prefix(3)),
                words: Array(FlexibleJSON.stringArray(sp["words"]).prefix(4))
            )
        }

        let wordCloud: [SummaryDigest.WordItem] = FlexibleJSON.dictArray(dict["word_cloud"] ?? dict["wordCloud"]).compactMap { w in
            guard let word = FlexibleJSON.string(w["word"]) else { return nil }
            let weight = max(1, min(5, FlexibleJSON.int(w["weight"]) ?? 3))
            return SummaryDigest.WordItem(word: word, weight: weight, category: FlexibleJSON.string(w["category"]))
        }

        var nightOwlPlaceholder: SummaryDigest.NightOwl?
        if let owlTitle = FlexibleJSON.string(dict["night_owl_title"]) {
            nightOwlPlaceholder = SummaryDigest.NightOwl(name: "", title: owlTitle, latestTime: "", lateCount: 0, lastMessage: "")
        }

        let headline = FlexibleJSON.string(dict["headline"]) ?? topics.first?.title ?? ""
        guard !headline.isEmpty || !topics.isEmpty else { return nil }

        return SummaryDigest(
            headline: headline.isEmpty ? "会话日报" : headline,
            moodTag: FlexibleJSON.string(dict["mood_tag"] ?? dict["moodTag"]) ?? "群聊日报",
            reportMode: reportMode.rawValue,
            participants: Array(FlexibleJSON.stringArray(dict["participants"]).prefix(8)),
            topics: topics,
            resources: resources,
            importantMessages: importantMessages,
            dialogues: dialogues,
            qaPairs: qaPairs,
            decisions: FlexibleJSON.stringArray(dict["decisions"]),
            openQuestions: FlexibleJSON.stringArray(dict["open_questions"] ?? dict["openQuestions"]),
            topSpeakers: speakerProfiles,
            nightOwl: nightOwlPlaceholder,
            wordCloud: wordCloud
        )
    }

    /// Merges 100% accurate local message counts & night-owl timestamps onto the LLM-enriched digest.
    static func attachDeterministicStats(to digest: SummaryDigest, stats: ChatSessionStats, mode: ReportMode) -> SummaryDigest {
        var out = digest
        out.reportMode = mode.rawValue
        out.activeUserCount = stats.activeUserCount
        out.timeSpan = stats.timeSpan

        // Merge LLM traits/words onto exact local top speakers
        let llmByName = Dictionary(uniqueKeysWithValues: digest.topSpeakers.map { ($0.name, $0) })
        if !stats.topSpeakers.isEmpty {
            out.topSpeakers = stats.topSpeakers.map { local in
                if let enriched = llmByName[local.name] {
                    return SummaryDigest.SpeakerStat(
                        name: local.name,
                        count: local.count,
                        traits: enriched.traits,
                        words: enriched.words
                    )
                }
                return local
            }
        }

        // Fill accurate Night Owl if present (skip in concise mode unless already computed)
        if mode == .full, let localOwl = stats.nightOwl {
            let llmTitle = (digest.nightOwl?.title.isEmpty == false) ? digest.nightOwl!.title : localOwl.title
            out.nightOwl = SummaryDigest.NightOwl(
                name: localOwl.name,
                title: llmTitle,
                latestTime: localOwl.latestTime,
                lateCount: localOwl.lateCount,
                lastMessage: localOwl.lastMessage
            )
        } else {
            out.nightOwl = nil
        }

        // Normalize topic heat percentages if missing
        if !out.topics.isEmpty && out.topics.allSatisfy({ $0.heatPercent == nil }) {
            let n = out.topics.count
            let weights = (0..<n).map { max(1, n - $0) }
            let sum = weights.reduce(0, +)
            for idx in 0..<n {
                out.topics[idx].heatPercent = Int((Double(weights[idx]) / Double(sum) * 100.0).rounded())
            }
        }
        return out
    }

    private static func combineDigestsLocally(_ partials: [SummaryDigest]) -> SummaryDigest {
        guard let first = partials.first else {
            return SummaryDigest(headline: "会话日报", moodTag: "多段汇总", participants: [], topics: [])
        }
        var allParticipants: [String] = []
        for p in partials.flatMap(\.participants) where !allParticipants.contains(p) {
            allParticipants.append(p)
        }
        var seenWords: Set<String> = []
        let mergedWords = partials.flatMap(\.wordCloud).filter { seenWords.insert($0.word).inserted }
        return SummaryDigest(
            headline: first.headline,
            moodTag: first.moodTag,
            reportMode: first.reportMode,
            participants: Array(allParticipants.prefix(10)),
            topics: Array(partials.flatMap(\.topics).prefix(6)),
            resources: Array(partials.flatMap(\.resources).prefix(8)),
            importantMessages: Array(partials.flatMap(\.importantMessages).prefix(6)),
            dialogues: Array(partials.flatMap(\.dialogues).prefix(4)),
            qaPairs: Array(partials.flatMap(\.qaPairs).prefix(6)),
            decisions: Array(partials.flatMap(\.decisions).prefix(8)),
            openQuestions: Array(partials.flatMap(\.openQuestions).prefix(6)),
            topSpeakers: first.topSpeakers,
            nightOwl: first.nightOwl,
            wordCloud: Array(mergedWords.prefix(18))
        )
    }

    private static func mergeDigests(chatName: String,
                                     reportMode: ReportMode,
                                     partials: [SummaryDigest],
                                     client: DeepSeekClient) async throws -> SummaryDigest {
        let encoded = (try? JSONEncoder().encode(partials)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let topicCap = (reportMode == .concise) ? "2~3" : "3~5"
        let system = """
        请将同一微信会话按时间分段生成的多份 digest JSON 合并去重为一份完整的群聊日报 digest JSON（核心热点控制在 \(topicCap) 个），保留具体细节/数字/链接/代表性原话与热门词云。字符串内引用请使用中文引号“”。
        输出严格 JSON：{"digest":{"headline":"...","mood_tag":"...","participants":[...],"topics":[{"title":"...","category":"...","detail":"...","conclusion":"...","keywords":[...],"participants":[...],"quote":"...","heat_percent":40,"mention_count":20}],"resources":[{"type":"教程","title":"...","sharer":"...","summary":"...","key_points":[...],"url":"..."}],"important_messages":[{"sender":"...","time":"...","kind":"通知","priority":"high","content":"..."}],"dialogues":[{"highlight":"...","topic":"...","lines":[...]}],"qa_pairs":[{"asker":"...","question":"...","responder":"...","answer":"..."}],"decisions":[...],"open_questions":[...],"speaker_profiles":[{"name":"...","traits":[...],"words":[...]}],"night_owl_title":"...","word_cloud":[{"word":"...","weight":5,"category":"..."}]}}
        """
        let dict = try await client.chatJSONObject([
            ["role": "system", "content": system],
            ["role": "user", "content": "会话：\(chatName)\n分段 JSON：\n\(encoded)"],
        ], temperature: 0.2)
        let rawDigestObj = (dict["digest"] as? [String: Any]) ?? dict
        if let merged = parseDigest(from: rawDigestObj, reportMode: reportMode) {
            return merged
        }
        return combineDigestsLocally(partials)
    }

    private static func saveWatermark(chat: ChatItem, msgs: [Msg], kind: PipelineKind) {
        guard let last = msgs.last else { return }
        let wm = Watermark(
            chatID: chat.id,
            pipeline: kind,
            lastMsgTime: Int64(last.time.timeIntervalSince1970),
            lastMsgLocalID: last.localID,
            updatedAt: Date()
        )
        try? LocalStore.shared.saveWatermark(wm)
    }
}
