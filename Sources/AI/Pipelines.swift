import Foundation
import NaturalLanguage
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

struct AnalysisOptions: Equatable, Sendable {
    var wantSummary: Bool = true
    var wantTodos: Bool = true
    var wantInspirations: Bool = true
    var enableImageOCR: Bool = true
    var enableDocumentParse: Bool = true
    var enableLinkFetch: Bool = false
    var enableTokenSaver: Bool = true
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
        if d.object(forKey: "chats_defaultEnableDocs") != nil {
            opts.enableDocumentParse = d.bool(forKey: "chats_defaultEnableDocs")
        }
        if d.object(forKey: "chats_defaultEnableLinks") != nil {
            opts.enableLinkFetch = d.bool(forKey: "chats_defaultEnableLinks")
        }
        if d.object(forKey: "chats_defaultTokenSaver") != nil {
            opts.enableTokenSaver = d.bool(forKey: "chats_defaultTokenSaver")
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

struct PipelineEstimate: Sendable {
    let options: AnalysisOptions
    let totalChats: Int
    let activeChats: Int
    let totalMessages: Int
    let totalChars: Int
    let ocrRecognizedImages: Int
    let parsedDocuments: Int
    let cappedChatsCount: Int
    let perChat: [(chat: ChatItem, msgs: [Msg])]
}

struct UnifiedRunReport: Sendable {
    var processedChats: Int = 0
    var skippedEmptyChats: Int = 0
    var skippedLowSignalChats: Int = 0
    var createdSummaries: Int = 0
    var createdSummaryIDs: [String] = []
    var createdTodos: Int = 0
    var createdInspirations: Int = 0
    var scheduledNotifications: Int = 0
    var ocrImagesCount: Int = 0
    var parsedDocumentsCount: Int = 0
    var fetchedLinksCount: Int = 0
    var savedCharsEstimate: Int = 0
    var wasCancelled: Bool = false
    var errors: [String] = []
}

// MARK: - Deterministic Local Chat Analytics (Zero-Hallucination Stats)

struct ChatSessionStats {
    let totalMessages: Int
    let activeUserCount: Int
    let timeSpan: String
    let topSpeakers: [SummaryDigest.SpeakerStat]
    let nightOwl: SummaryDigest.NightOwl?
    let localWordCloud: [SummaryDigest.WordItem]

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
            return ChatSessionStats(totalMessages: 0, activeUserCount: 0, timeSpan: "", topSpeakers: [], nightOwl: nil, localWordCloud: [])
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
            nightOwl: nightOwl,
            localWordCloud: LocalWordCloud.build(from: msgs)
        )
    }
}

// MARK: - Zero-Token Local Word Cloud (Apple NaturalLanguage NLTokenizer)

enum LocalWordCloud {
    private static let stopwords: Set<String> = [
        "的", "了", "吗", "呢", "是", "在", "和", "与", "我", "你", "他", "她", "它", "我们", "你们", "他们",
        "这个", "那个", "什么", "怎么", "为什么", "可以", "不是", "没有", "已经", "就是", "还是", "或者", "因为",
        "所以", "如果", "但是", "不过", "觉得", "应该", "可能", "一下", "一点", "一个", "一些", "大家", "群里",
        "现在", "今天", "明天", "昨天", "时候", "东西", "地方", "问题", "感觉", "知道", "看看", "哈哈", "哈哈哈",
        "好的", "收到", "谢谢", "确实", "真的", "比较", "非常", "直接", "自己", "出来", "起来", "这么", "那么",
        "图片", "语音", "表情", "视频", "分享", "回复", "文件", "链接", "正文", "摘录", "文档", "网页", "http", "https",
        "the", "and", "for", "that", "this", "with", "from", "have", "are", "was", "not", "but", "you", "your", "com", "www"
    ]

    static func build(from msgs: [Msg], maxWords: Int = 16) -> [SummaryDigest.WordItem] {
        var freq: [String: Int] = [:]
        let tokenizer = NLTokenizer(unit: .word)

        for m in msgs {
            let text = m.text
            if text.isEmpty || text.hasPrefix("[图片]") || text.hasPrefix("[语音]") || text.hasPrefix("[表情]") { continue }
            // Strip URLs before counting word frequencies
            let cleaned = text.replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
            tokenizer.string = cleaned
            tokenizer.enumerateTokens(in: cleaned.startIndex..<cleaned.endIndex) { range, _ in
                let raw = String(cleaned[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard raw.count >= 2, raw.count <= 14 else { return true }
                let lower = raw.lowercased()
                guard !stopwords.contains(lower), !raw.allSatisfy({ $0.isNumber || $0.isPunctuation }) else { return true }
                let key = raw.allSatisfy({ $0.isASCII }) ? raw : raw
                freq[key, default: 0] += 1
                return true
            }
        }

        let sorted = freq
            .filter { $0.value >= 2 }
            .sorted { a, b in
                if a.value != b.value { return a.value > b.value }
                return a.key.count > b.key.count
            }
            .prefix(maxWords)

        guard let topCount = sorted.first?.value, topCount > 0 else { return [] }
        return sorted.map { word, count in
            let ratio = Double(count) / Double(topCount)
            let weight = max(1, min(5, Int((ratio * 4.0).rounded()) + 1))
            return SummaryDigest.WordItem(word: word, weight: weight, category: nil)
        }
    }
}

// MARK: - Token-Saving Transcript Optimizer (Noise Filter + Compact Day Headers + Sender Aliases)

enum TokenSaver {
    private static let fillerSet: Set<String> = [
        "哈哈", "哈哈哈", "哈哈哈哈", "哈哈哈哈哈", "呵呵", "嘿嘿", "嘻嘻", "笑死",
        "好的", "好滴", "好嘞", "好哒", "好", "行", "可以", "中", "ok", "okay", "okk", "k",
        "收到", "收到！", "收到。", "明白", "了解", "知道了", "嗯", "嗯嗯", "哦", "哦哦",
        "谢谢", "感谢", "多谢", "谢了", "谢谢老板", "感谢分享", "赞", "牛", "牛逼", "牛啊", "666", "6",
        "+1", "确实", "是的", "对", "对的", "没错", "同意", "附议", "早", "早安", "晚安", "辛苦了", "辛苦",
        "[语音]", "[图片]", "[表情]", "[视频]"
    ]

    struct PreparedTranscript {
        let chunks: [String]
        let effectiveMessageCount: Int
        let isLowSignal: Bool
        let savedChars: Int
        let aliasToReal: [String: String]
    }

    static func isPureNoise(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lower = trimmed.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "！!。.~～，,？? "))
        if lower.isEmpty { return true }
        if fillerSet.contains(lower) { return true }
        // Pure emoji / symbols / repeated single character (e.g. "哈哈哈", "6666", "👍😂")
        let hasMeaningfulLetterOrDigit = trimmed.unicodeScalars.contains { s in
            CharacterSet.letters.contains(s) || CharacterSet.decimalDigits.contains(s)
        }
        if !hasMeaningfulLetterOrDigit { return true }
        if trimmed.count <= 6, Set(trimmed).count == 1 { return true }
        return false
    }

    static func hasHighSignal(_ msgs: [Msg]) -> Bool {
        for m in msgs {
            if m.extractedURL != nil { return true }
            let t = m.text
            if t.contains("http") || t.contains("[文件") || t.contains("文档正文") || t.contains("[分享]")
                || t.contains("?") || t.contains("？") || t.contains("@")
                || t.contains("待办") || t.contains("提醒") || t.contains("明天") || t.contains("下周")
                || t.contains("截止") || t.contains("决定") || t.contains("确认") {
                return true
            }
        }
        return false
    }

    private static func cleanInlineURLs(in text: String) -> String {
        guard text.contains("http"),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return text
        }
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else { return text }
        var result = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result), let url = match.url else { continue }
            let cleaned = WebLinkExtractor.cleanURL(url.absoluteString)
            if cleaned.count < url.absoluteString.count {
                result.replaceSubrange(range, with: cleaned)
            }
        }
        return result
    }

    static func buildTranscript(from msgs: [Msg],
                                isGroup: Bool,
                                enableTokenSaver: Bool,
                                maxChunkChars: Int) -> PreparedTranscript {
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "MM-dd"
        let hmFmt = DateFormatter()
        hmFmt.dateFormat = "HH:mm"
        let fullFmt = DateFormatter()
        fullFmt.dateFormat = "yyyy-MM-dd HH:mm"

        let baselineChars = msgs.reduce(0) { $0 + 22 + $1.sender.count + $1.text.count }

        // 1. Noise filtering (folding consecutive filler acks)
        var filtered: [Msg] = []
        if enableTokenSaver {
            var ackStreak = 0
            for m in msgs {
                if isPureNoise(m.text) {
                    ackStreak += 1
                    continue
                }
                if ackStreak >= 3 {
                    filtered.append(Msg(localID: Int64(-ackStreak), time: m.time, sender: "系统", isSelf: false, text: "（另有\(ackStreak)条附和/闲聊）", extractedURL: nil))
                }
                ackStreak = 0
                filtered.append(m)
            }
        } else {
            filtered = msgs
        }

        let effectiveCount = filtered.filter { $0.sender != "系统" }.count
        let lowSignal = enableTokenSaver && effectiveCount < 5 && !hasHighSignal(filtered)

        // 2. Long Nickname Short-Alias Mapping (when group has >= 60 msgs and long nicknames)
        var realToAlias: [String: String] = [:]
        var aliasToReal: [String: String] = [:]
        var aliasHeader = ""
        if enableTokenSaver && isGroup && filtered.count >= 60 {
            let uniqueSenders = Array(Set(filtered.map(\.sender))).filter { $0 != "我" && $0 != "系统" }
            let avgLen = Double(uniqueSenders.reduce(0) { $0 + $1.count }) / Double(max(1, uniqueSenders.count))
            if avgLen > 5.0 {
                // Sort by frequency so frequent speakers get shortest IDs U1..U9
                var counts: [String: Int] = [:]
                for m in filtered { counts[m.sender, default: 0] += 1 }
                let ordered = uniqueSenders.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }
                var pairs: [String] = []
                for (idx, real) in ordered.enumerated() {
                    let alias = "U\(idx + 1)"
                    realToAlias[real] = alias
                    aliasToReal[alias] = real
                    pairs.append("\(alias)=\(real)")
                }
                aliasHeader = "发言人代号表（请输出中尽量使用真实姓名）：" + pairs.joined(separator: " ") + "\n"
            }
        }

        // 3. Compact Day-Grouped Transcript Formatting + URL Cleaning
        var outChunks: [String] = []
        var cur = aliasHeader
        var lastDay = ""

        for m in filtered {
            let senderLabel = realToAlias[m.sender] ?? m.sender
            let body = enableTokenSaver ? cleanInlineURLs(in: m.text) : m.text
            var line = ""
            if enableTokenSaver {
                let day = dayFmt.string(from: m.time)
                if day != lastDay {
                    line += "===\(day)===\n"
                    lastDay = day
                }
                line += "\(hmFmt.string(from: m.time)) \(senderLabel): \(body)\n"
            } else {
                line = "[\(fullFmt.string(from: m.time))] \(senderLabel): \(body)\n"
            }

            if !cur.isEmpty && cur != aliasHeader && cur.count + line.count > maxChunkChars {
                outChunks.append(cur)
                cur = aliasHeader
                lastDay = ""
            }
            cur += line
        }
        if !cur.isEmpty && cur != aliasHeader {
            outChunks.append(cur)
        }

        let actualChars = outChunks.reduce(0) { $0 + $1.count }
        return PreparedTranscript(
            chunks: outChunks,
            effectiveMessageCount: effectiveCount,
            isLowSignal: lowSignal,
            savedChars: max(0, baselineChars - actualChars),
            aliasToReal: aliasToReal
        )
    }

    /// Restores any `U1`/`U2` sender aliases back to real names if the LLM echoed an alias.
    static func restoreAliases(in text: String, map: [String: String]) -> String {
        guard !map.isEmpty else { return text }
        var out = text
        // Replace longer aliases first (U10 before U1)
        for (alias, real) in map.sorted(by: { $0.key.count > $1.key.count }) {
            let pattern = "\\b\(NSRegularExpression.escapedPattern(for: alias))\\b"
            out = out.replacingOccurrences(of: pattern, with: real, options: .regularExpression)
        }
        return out
    }

    static func restoreAliases(in digest: SummaryDigest, map: [String: String]) -> SummaryDigest {
        guard !map.isEmpty else { return digest }
        func r(_ s: String) -> String { restoreAliases(in: s, map: map) }
        var d = digest
        d.headline = r(d.headline)
        d.participants = d.participants.map(r)
        d.decisions = d.decisions.map(r)
        d.openQuestions = d.openQuestions.map(r)
        d.topics = d.topics.map { t in
            var copy = t
            copy.title = r(t.title)
            copy.detail = r(t.detail)
            copy.conclusion = t.conclusion.map(r)
            copy.quote = t.quote.map(r)
            copy.participants = t.participants.map(r)
            return copy
        }
        d.resources = d.resources.map { item in
            var copy = item
            copy.sharer = r(item.sharer)
            copy.summary = r(item.summary)
            return copy
        }
        d.importantMessages = d.importantMessages.map { m in
            var copy = m
            copy.sender = r(m.sender)
            copy.content = r(m.content)
            return copy
        }
        d.dialogues = d.dialogues.map { dq in
            var copy = dq
            copy.highlight = r(dq.highlight)
            copy.lines = dq.lines.map(r)
            return copy
        }
        d.qaPairs = d.qaPairs.map { qa in
            var copy = qa
            copy.asker = r(qa.asker)
            copy.responder = r(qa.responder)
            copy.question = r(qa.question)
            copy.answer = r(qa.answer)
            return copy
        }
        d.topSpeakers = d.topSpeakers.map { sp in
            var copy = sp
            copy.name = r(sp.name)
            return copy
        }
        return d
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
                               skipOCR: Bool = false,
                               onProgress: (@Sendable (String) -> Void)? = nil) throws -> PipelineEstimate {
        if !Snapshot.exists {
            try? Snapshot.ensureAvailable()
        }

        var perChat: [(ChatItem, [Msg])] = []
        var totalMsgs = 0
        var totalChars = 0
        var active = 0
        var ocrTotal = 0
        var docsTotal = 0
        var cappedCount = 0

        let primaryKind: PipelineKind = options.wantSummary ? .summary : (options.wantTodos ? .todo : .inspiration)
        let startOfCustom = Calendar.current.startOfDay(for: min(options.customStart, options.customEnd))
        let endOfCustom = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: max(options.customStart, options.customEnd)) ?? max(options.customStart, options.customEnd)

        for chat in chats {
            if Task.isCancelled { break }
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

            if options.enableImageOCR && !skipOCR && Snapshot.exists {
                onProgress?("识别图片文字：\(chat.name)…")
                if options.range == .incremental, let wm, wm.lastMsgTime > 0 {
                    ocrTotal += ChatRepo.enrichImagesWithOCR(for: chat, afterTime: wm.lastMsgTime)
                } else {
                    ocrTotal += ChatRepo.enrichImagesWithOCR(for: chat, since: querySince, until: queryUntil)
                }
            }

            if options.enableDocumentParse && !skipOCR && Snapshot.exists {
                onProgress?("读取本地文档：\(chat.name)…")
                if options.range == .incremental, let wm, wm.lastMsgTime > 0 {
                    docsTotal += ChatRepo.enrichDocuments(for: chat, afterTime: wm.lastMsgTime)
                } else {
                    docsTotal += ChatRepo.enrichDocuments(for: chat, since: querySince, until: queryUntil)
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
                let prepared = TokenSaver.buildTranscript(from: msgs, isGroup: chat.isGroup, enableTokenSaver: options.enableTokenSaver, maxChunkChars: maxChunkChars)
                totalChars += prepared.chunks.reduce(0) { $0 + $1.count }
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
            parsedDocuments: docsTotal,
            cappedChatsCount: cappedCount,
            perChat: perChat
        )
    }

    static func runUnified(estimate: PipelineEstimate,
                           client: DeepSeekClient,
                           autoNotifyTodos: Bool,
                           onStep: (@Sendable (_ completed: Int, _ total: Int, _ chatName: String, _ message: String) -> Void)? = nil,
                           onProgress: @Sendable (String) -> Void) async -> UnifiedRunReport {
        var report = UnifiedRunReport()
        report.ocrImagesCount = estimate.ocrRecognizedImages
        report.parsedDocumentsCount = estimate.parsedDocuments

        let opts = estimate.options
        let nowStr = msgFormatter.string(from: Date())
        let categories = inspirationCategories().joined(separator: "、")
        let totalActive = max(1, estimate.activeChats)
        var finishedActive = 0

        for (chat, rawMsgs) in estimate.perChat {
            if Task.isCancelled {
                report.wasCancelled = true
                break
            }
            guard !rawMsgs.isEmpty else {
                report.skippedEmptyChats += 1
                continue
            }

            // Optional Web Link正文抓取（仅在用户开启 enableLinkFetch 时，单群最多 4 条未缓存链接）
            var msgs = rawMsgs
            if opts.enableLinkFetch {
                onProgress("抓取网页链接正文：\(chat.name)…")
                let (enriched, fetched) = await enrichMessagesWithWebLinks(msgs, maxLinks: 4)
                msgs = enriched
                report.fetchedLinksCount += fetched
            }

            // 1. Compute 100% accurate local stats + zero-token local word cloud on FULL unfiltered messages
            let localStats = ChatSessionStats.compute(from: msgs, maxSpeakers: 5)

            // 2. Build token-saving transcript (noise filter, compact day headers, clean URLs, long-name aliases)
            let transcript = TokenSaver.buildTranscript(
                from: msgs,
                isGroup: chat.isGroup,
                enableTokenSaver: opts.enableTokenSaver,
                maxChunkChars: maxChunkChars
            )
            report.savedCharsEstimate += transcript.savedChars

            // 3. Minimum signal threshold skip (only in incremental batch mode so single-chat explicit requests always run)
            if transcript.isLowSignal && opts.range == .incremental && estimate.totalChats > 1 {
                if opts.range != .custom {
                    saveWatermark(chat: chat, msgs: msgs, kind: .combined)
                    if opts.wantSummary { saveWatermark(chat: chat, msgs: msgs, kind: .summary) }
                    if opts.wantTodos { saveWatermark(chat: chat, msgs: msgs, kind: .todo) }
                    if opts.wantInspirations { saveWatermark(chat: chat, msgs: msgs, kind: .inspiration) }
                }
                report.skippedLowSignalChats += 1
                finishedActive += 1
                onStep?(finishedActive, totalActive, chat.name, "略过仅闲聊群：\(chat.name)")
                continue
            }

            // 4. Adaptive report mode: quiet chats (< 60 effective msgs) auto-use concise schema when TokenSaver is on
            let requestedMode: ReportMode = chat.reportMode.flatMap(ReportMode.init(rawValue:)) ?? opts.reportMode
            let effectiveMode: ReportMode = (opts.enableTokenSaver && chat.reportMode == nil && transcript.effectiveMessageCount < 60)
                ? .concise
                : requestedMode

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

            // 5. Static Prompt-Cache-friendly system prompt (zero dynamic variables -> 75-90% provider cache hit!)
            let systemPrompt = buildStaticSystemPrompt(
                options: opts,
                reportMode: effectiveMode,
                isGroup: chat.isGroup
            )

            let statsHint: String = {
                let topStr = localStats.topSpeakers.prefix(effectiveMode == .concise ? 3 : 5)
                    .map { "\($0.name)(\($0.count)条)" }.joined(separator: "、")
                var lines = ["本地统计：共 \(localStats.totalMessages) 条消息，\(localStats.activeUserCount) 人发言，时段 \(localStats.timeSpan)"]
                if !topStr.isEmpty { lines.append("话唠榜：\(topStr)") }
                return lines.joined(separator: "\n")
            }()

            let msgText = "正在提炼 \(chat.name)（\(finishedActive + 1)/\(totalActive)）"
            onProgress(msgText)
            onStep?(finishedActive, totalActive, chat.name, msgText)
            let parts = transcript.chunks.isEmpty ? chunks(for: msgs) : transcript.chunks
            var chunkDigests: [SummaryDigest] = []
            var extractedTodos: [TodoItem] = []
            var extractedCards: [InspirationCard] = []

            do {
                for (i, part) in parts.enumerated() {
                    if Task.isCancelled {
                        report.wasCancelled = true
                        break
                    }
                    if parts.count > 1 {
                        let subMsg = "正在提炼 \(chat.name) · 第 \(i + 1)/\(parts.count) 段"
                        onProgress(subMsg)
                        onStep?(finishedActive, totalActive, chat.name, subMsg)
                    }
                    var metaHeader: [String] = [
                        "当前时间：\(nowStr)",
                        "会话：\(chat.name)（\(chat.isGroup ? "群聊" : "单聊")，模式：\(effectiveMode.shortLabel)，第 \(i + 1)/\(parts.count) 段）",
                        statsHint
                    ]
                    if opts.wantInspirations {
                        metaHeader.append("灵感候选分类：\(categories)")
                    }
                    if !mergedCustomPrompt.isEmpty {
                        metaHeader.append("用户专属侧重指令：\(mergedCustomPrompt)")
                    }
                    let userPrompt = metaHeader.joined(separator: "\n") + "\n\n聊天记录：\n" + part

                    let dict = try await effectiveClient.chatJSONObject([
                        ["role": "system", "content": systemPrompt],
                        ["role": "user", "content": userPrompt],
                    ])

                    if opts.wantSummary {
                        let rawDigestObj = (dict["digest"] as? [String: Any]) ?? dict
                        if var digest = parseDigest(from: rawDigestObj, reportMode: effectiveMode) {
                            digest = TokenSaver.restoreAliases(in: digest, map: transcript.aliasToReal)
                            chunkDigests.append(digest)
                        }
                    }

                    if opts.wantTodos {
                        for rt in FlexibleJSON.dictArray(dict["todos"]) {
                            guard let rawTitle = FlexibleJSON.string(rt["title"]) else { continue }
                            let title = TokenSaver.restoreAliases(in: rawTitle, map: transcript.aliasToReal)
                            let prioStr = FlexibleJSON.string(rt["priority"])?.lowercased() ?? "medium"
                            let prio = TodoPriority(rawValue: prioStr) ?? .medium
                            extractedTodos.append(TodoItem(
                                id: UUID().uuidString,
                                chatID: chat.id,
                                chatName: chat.name,
                                title: title,
                                detail: TokenSaver.restoreAliases(in: FlexibleJSON.string(rt["detail"]) ?? "", map: transcript.aliasToReal),
                                owner: TokenSaver.restoreAliases(in: FlexibleJSON.string(rt["owner"]) ?? "我", map: transcript.aliasToReal),
                                priority: prio,
                                status: .open,
                                dueAt: parseFlexibleDate(FlexibleJSON.string(rt["due_iso"])),
                                remindAt: nil,
                                notificationID: nil,
                                sourceSender: TokenSaver.restoreAliases(in: FlexibleJSON.string(rt["source_sender"]) ?? "", map: transcript.aliasToReal),
                                sourceQuote: TokenSaver.restoreAliases(in: FlexibleJSON.string(rt["source_quote"]) ?? "", map: transcript.aliasToReal),
                                msgTime: parseFlexibleDate(FlexibleJSON.string(rt["msg_time"])),
                                isReviewed: false,
                                createdAt: Date()
                            ))
                        }
                    }

                    if opts.wantInspirations {
                        let cardsRaw = dict["cards"] ?? dict["inspirations"]
                        for rc in FlexibleJSON.dictArray(cardsRaw) {
                            guard let rawTitle = FlexibleJSON.string(rc["title"]),
                                  let rawContent = FlexibleJSON.string(rc["content"] ?? rc["summary"]) else { continue }
                            let cleanURL = FlexibleJSON.string(rc["source_url"] ?? rc["url"])
                            let validURL = (cleanURL?.hasPrefix("http") == true) ? cleanURL : nil
                            let cleanTags = FlexibleJSON.stringArray(rc["tags"])
                            extractedCards.append(InspirationCard(
                                id: UUID().uuidString,
                                chatID: chat.id,
                                chatName: chat.name,
                                title: TokenSaver.restoreAliases(in: rawTitle, map: transcript.aliasToReal),
                                content: TokenSaver.restoreAliases(in: rawContent, map: transcript.aliasToReal),
                                category: FlexibleJSON.string(rc["category"]) ?? "随想",
                                tags: Array(cleanTags.prefix(4)),
                                sourceURL: validURL,
                                sourceSender: TokenSaver.restoreAliases(in: FlexibleJSON.string(rc["source_sender"]) ?? "", map: transcript.aliasToReal),
                                sourceQuote: TokenSaver.restoreAliases(in: FlexibleJSON.string(rc["source_quote"]) ?? "", map: transcript.aliasToReal),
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
                    report.createdSummaryIDs.append(record.id)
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
                if Task.isCancelled {
                    report.wasCancelled = true
                    break
                }
                report.errors.append("\(chat.name)：\(error.localizedDescription)")
            }
            finishedActive += 1
            onStep?(finishedActive, totalActive, chat.name, "已完成 \(finishedActive)/\(totalActive) 个群聊")
        }

        return report
    }

    // MARK: - Optional Web Link Content Enrichment (Cached in SQLite)

    private static func enrichMessagesWithWebLinks(_ msgs: [Msg], maxLinks: Int) async -> ([Msg], Int) {
        var uniqueCleanURLs: [String] = []
        var seen: Set<String> = []
        for m in msgs.reversed() {
            guard let raw = m.extractedURL else { continue }
            let clean = WebLinkExtractor.cleanURL(raw)
            if seen.insert(clean).inserted {
                uniqueCleanURLs.append(clean)
            }
            if uniqueCleanURLs.count >= maxLinks { break }
        }
        guard !uniqueCleanURLs.isEmpty else { return (msgs, 0) }

        var fetchedCount = 0
        var urlTexts: [String: String] = [:]
        for clean in uniqueCleanURLs {
            if Task.isCancelled { break }
            let key = "url:\(clean)"
            if let cached = LocalStore.shared.attachmentText(forKey: key) {
                if !cached.isEmpty { urlTexts[clean] = cached }
                continue
            }
            if let text = await WebLinkExtractor.fetchReadableText(from: clean, maxChars: 1100), !text.isEmpty {
                LocalStore.shared.saveAttachmentText(key: key, kind: "url", title: clean, content: text)
                urlTexts[clean] = text
                fetchedCount += 1
            } else {
                LocalStore.shared.saveAttachmentText(key: key, kind: "url", title: clean, content: "")
            }
        }
        guard !urlTexts.isEmpty else { return (msgs, fetchedCount) }

        let updated = msgs.map { m -> Msg in
            guard let raw = m.extractedURL, !m.text.contains("【网页正文摘录") else { return m }
            let clean = WebLinkExtractor.cleanURL(raw)
            guard let webText = urlTexts[clean], !webText.isEmpty else { return m }
            return Msg(
                localID: m.localID,
                time: m.time,
                sender: m.sender,
                isSelf: m.isSelf,
                text: m.text + " 【网页正文摘录：\(String(webText.prefix(850)))】",
                extractedURL: m.extractedURL
            )
        }
        return (updated, fetchedCount)
    }

    // MARK: - Static Prompt-Cache-Friendly Daily Report Prompt Builder (Zero Dynamic Prefix!)

    private static func buildStaticSystemPrompt(options: AnalysisOptions,
                                                reportMode: ReportMode,
                                                isGroup: Bool) -> String {
        var schemaFields: [String] = []
        var rules: [String] = [
            "你是微信群聊日报主编与个人知识幕僚。只依据提供的真实聊天记录（含图片OCR、文档正文与网页摘录）分析，严禁编造事实、人名或链接。",
            "只输出一个合法 JSON 对象，字符串内引用请使用中文引号“”。请遵循用户消息中提供的当前时间、候选分类与专属侧重指令。"
        ]

        if options.wantSummary {
            if reportMode == .concise {
                schemaFields.append("""
                "digest": {
                  "headline": "一句话点透核心结论(<=32字，含具体事实)",
                  "mood_tag": "4字氛围标签",
                  "participants": ["核心发言人"],
                  "topics": [{"title": "热点(最多3个)", "category": "分类", "detail": "起因、关键观点/数字与分歧(50~120字)", "conclusion": "进展或结论", "keywords": ["词1"], "participants": ["人"], "quote": "人: 代表原话", "heat_percent": 45, "mention_count": 20}],
                  "resources": [{"type": "工具|资源|文章", "title": "标题", "sharer": "分享者", "summary": "简介(30~80字)", "key_points": ["要点"], "url": "http链接或空"}],
                  "important_messages": [{"sender": "人", "time": "HH:mm", "kind": "公告|通知|提醒|风险", "priority": "high|medium|low", "content": "要点"}],
                  "decisions": ["已拍板结论"],
                  "open_questions": ["待确认事项"]
                }
                """)
                rules.append("- 简化模式：聚焦精华，热点<=3个(heat_percent合计约100)，空数组直接返回[]。")
            } else {
                schemaFields.append("""
                "digest": {
                  "headline": "一句话点透核心动态(<=35字，含具体事实)",
                  "mood_tag": "4字氛围标签",
                  "participants": ["核心发言人"],
                  "topics": [{"title": "热点(3~5个)", "category": "分类", "detail": "起因、人物观点、数字细节与分歧(70~160字)", "conclusion": "当前结论", "keywords": ["词1", "词2"], "participants": ["参与人"], "quote": "人: 代表原话", "heat_percent": 38, "mention_count": 30}],
                  "resources": [{"type": "教程|资讯|资源|工具", "title": "标题", "sharer": "分享者", "summary": "简介(40~90字)", "key_points": ["要点1", "要点2"], "url": "http链接或空"}],
                  "important_messages": [{"sender": "人", "time": "HH:mm", "kind": "公告|通知|提醒|风险", "priority": "high|medium|low", "content": "内容"}],
                  "dialogues": [{"highlight": "一句话点评", "topic": "语境", "lines": ["人A: 原话1", "人B: 原话2"]}],
                  "qa_pairs": [{"asker": "提问者", "question": "问题", "responder": "回答者", "answer": "解答"}],
                  "decisions": ["已拍板结论"],
                  "open_questions": ["待确认事项"],
                  "speaker_profiles": [{"name": "话唠榜成员", "traits": ["特点1", "特点2"], "words": ["常用词"]}]
                }
                """)
                rules.append("- 完整模式：topics(3~5个，heat_percent合计约100)、resources(保留真实url)、important_messages、dialogues(1~3段金句)、qa_pairs、speaker_profiles(结合本地话唠榜)。无内容字段返回[]。")
                if !isGroup {
                    rules.append("- 当前为单聊，dialogues 与 speaker_profiles 可直接返回[]。")
                }
            }
        }

        if options.wantTodos {
            schemaFields.append("""
            "todos": [{"title": "可执行待办(<=25字)", "detail": "补充说明", "priority": "high|medium|low", "owner": "我或责任人", "due_iso": "YYYY-MM-DD HH:mm或空", "source_sender": "人", "source_quote": "原话", "msg_time": "YYYY-MM-DD HH:mm"}]
            """)
            rules.append("- 待办仅提真正需跟进/交付事项(<=8条)，按用户消息中的当前时间换算 due_iso，无则[]。")
        }

        if options.wantInspirations {
            schemaFields.append("""
            "cards": [{"title": "灵感标题(<=24字)", "content": "核心洞察/方法/文章要点(50~140字)", "category": "优先选用户给出的候选分类", "tags": ["标签1"], "source_url": "http链接或空", "source_sender": "人", "source_quote": "原话", "msg_time": "YYYY-MM-DD HH:mm"}]
            """)
            rules.append("- 灵感宁缺毋滥(<=5张)，保留真实 http 链接到 source_url，无则[]。")
        }

        let schema = "{\n" + schemaFields.joined(separator: ",\n") + "\n}"
        return rules.joined(separator: "\n") + "\n\nJSON 模板：\n" + schema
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

        // Fill accurate Night Owl if present
        if let localOwl = stats.nightOwl {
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

        // Attach Zero-Token Local Word Cloud when LLM output omitted word_cloud
        if out.wordCloud.isEmpty && !stats.localWordCloud.isEmpty {
            out.wordCloud = stats.localWordCloud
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
