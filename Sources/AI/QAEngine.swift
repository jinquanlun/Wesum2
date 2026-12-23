import Foundation
import WeChatData

// MARK: - Local Keyword Extraction

enum QAKeywordExtractor {
    private static let stopwords: Set<String> = [
        "的", "了", "吗", "呢", "是", "在", "和", "与", "我", "你", "他", "她", "它",
        "们", "这", "那", "都", "也", "就", "还", "上", "下", "有", "没", "谁", "什么",
        "哪些", "最近", "关于", "一下", "请", "帮", "我们", "大家", "群里", "曾", "曾经",
        "怎么", "为什么", "多少", "几个", "一个", "可以", "能不能", "总结", "展开", "说说"
    ]

    /// Splits into contiguous letter/number runs, then generates 2-4 char n-grams for longer
    /// runs so CJK substrings (e.g. "可转债") can match without a full tokenizer.
    static func extract(_ question: String, maxKeywords: Int = 8) -> [String] {
        let cleaned = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        var runs: [String] = []
        var current = ""
        for ch in cleaned {
            if ch.isLetter || ch.isNumber {
                current.append(ch)
            } else if !current.isEmpty {
                runs.append(current); current = ""
            }
        }
        if !current.isEmpty { runs.append(current) }

        var candidates: [String] = []
        for run in runs {
            let chars = Array(run)
            if chars.count <= 6 { candidates.append(run) }
            if chars.count >= 2 {
                for n in 2...min(4, chars.count) {
                    for start in 0...(chars.count - n) {
                        candidates.append(String(chars[start..<(start + n)]))
                    }
                }
            }
        }

        var seen: Set<String> = []
        let filtered = candidates.filter { cand in
            guard cand.count >= 2, !stopwords.contains(cand) else { return false }
            return seen.insert(cand).inserted
        }
        return Array(filtered.sorted { $0.count > $1.count }.prefix(maxKeywords))
    }
}

// MARK: - Q&A Models

struct QACitation: Identifiable, Hashable {
    let id = UUID()
    let chatName: String
    let sender: String
    let quote: String
    let time: Date?
}

struct QAAnswer {
    let text: String
    let citations: [QACitation]
    let suggestedTitle: String?
}

enum QAScope: Equatable {
    case global
    case watched([ChatItem])
    case chat(ChatItem)

    var chatID: String? {
        if case .chat(let c) = self { return c.id }
        return nil
    }

    var allowedChatIDs: Set<String>? {
        switch self {
        case .global: return nil
        case .watched(let list): return Set(list.map(\.id))
        case .chat(let c): return [c.id]
        }
    }

    var displayLabel: String {
        switch self {
        case .global: return "全部已缓存会话"
        case .watched(let list): return "仅重点关注 (\(list.count))"
        case .chat(let c): return c.name
        }
    }

    static func == (lhs: QAScope, rhs: QAScope) -> Bool {
        switch (lhs, rhs) {
        case (.global, .global): return true
        case (.watched(let a), .watched(let b)): return a.map(\.id) == b.map(\.id)
        case (.chat(let a), .chat(let b)): return a.id == b.id
        default: return false
        }
    }
}

struct QAScopeStats {
    let cachedMessages: Int
    let summaries: Int
    let inspirations: Int
}

// MARK: - Retrieval + Multi-Turn LLM Q&A

enum QAEngine {
    private static let maxContextChars = 10_000

    static func scopeStats(scope: QAScope) -> QAScopeStats {
        let accountKey = Snapshot.currentAccountKey
        let countsByChat = LocalStore.shared.cachedMessageCounts(accountID: accountKey)
        let allowed = scope.allowedChatIDs

        let msgCount: Int
        if let allowed {
            msgCount = countsByChat.filter { allowed.contains($0.key) }.values.reduce(0, +)
        } else {
            msgCount = countsByChat.values.reduce(0, +)
        }

        let sumCount = LocalStore.shared.listSummaries().filter { rec in
            guard let allowed else { return true }
            return allowed.contains(rec.chatID)
        }.count

        let inspCount = LocalStore.shared.listInspirations().filter { card in
            guard let allowed else { return true }
            return allowed.contains(card.chatID)
        }.count

        return QAScopeStats(cachedMessages: msgCount, summaries: sumCount, inspirations: inspCount)
    }

    static func ask(question: String,
                    scope: QAScope,
                    chats: [ChatItem],
                    history: [(role: String, content: String)] = [],
                    client: DeepSeekClient) async throws -> QAAnswer {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AppError.api("问题不能为空") }

        // Combine current question + previous user question for retrieval on follow-up turns
        let retrievalQuery = ([history.last(where: { $0.role == "user" })?.content, trimmed])
            .compactMap { $0 }
            .joined(separator: " ")

        let (context, citations) = buildContext(question: retrievalQuery, scope: scope, chats: chats)
        guard !context.isEmpty else {
            return QAAnswer(
                text: "当前范围「\(scope.displayLabel)」的本地缓存里还没有找到可用资料。你可以先切到其他范围，或在「会话」页打开/分析一次对应的群聊来建立本地缓存。",
                citations: [], suggestedTitle: nil
            )
        }

        let system = """
        你是基于用户本地微信聊天缓存的问答助手。只依据下面提供的「本地资料」回答，严禁编造资料外的事实；资料不足时请如实说明，不要猜测。
        回答规范：先给直接结论，再用清晰的分条要点补充细节（点出是谁说的、大致时间）；字符串内若需要引号请用中文引号“”代替英文引号以免破坏 JSON。
        只输出一个合法 JSON 对象：{"answer":"回答正文（可用\\n换行，可用 - 分条）","suggested_title":"如果这个回答有长期收藏价值，给一个<=20字的标题；否则空字符串"}
        """

        var payloadMessages: [[String: String]] = [["role": "system", "content": system]]
        for turn in history.suffix(6) {
            payloadMessages.append(["role": turn.role, "content": turn.content])
        }
        let userContent = """
        检索范围：\(scope.displayLabel)
        当前问题：\(trimmed)

        本地资料（含聊天记录、历史日报、灵感笔记）：
        \(context)
        """
        payloadMessages.append(["role": "user", "content": userContent])

        let dict = try await client.chatJSONObject(payloadMessages, temperature: 0.2)

        let answerText = FlexibleJSON.string(dict["answer"]) ?? "没能生成回答，请重试。"
        let suggested = FlexibleJSON.string(dict["suggested_title"])
        return QAAnswer(text: answerText, citations: citations, suggestedTitle: suggested)
    }

    private static func buildContext(question: String, scope: QAScope, chats: [ChatItem]) -> (text: String, citations: [QACitation]) {
        let accountKey = Snapshot.currentAccountKey
        let chatNames = Dictionary(uniqueKeysWithValues: chats.map { ($0.id, $0.name) })
        let keywords = QAKeywordExtractor.extract(question)
        let allowed = scope.allowedChatIDs

        var lines: [String] = []
        var citations: [QACitation] = []
        var seenLines: Set<String> = []
        var usedChars = 0

        func addLine(_ s: String, chatName: String, sender: String, quote: String, time: Date?) {
            guard usedChars < maxContextChars, seenLines.insert(s).inserted else { return }
            lines.append(s)
            usedChars += s.count
            if citations.count < 8 {
                citations.append(QACitation(chatName: chatName, sender: sender, quote: String(quote.prefix(160)), time: time))
            }
        }

        // 1. Keyword-matched raw messages from Tier-2 cache
        var rawHitCount = 0
        if !keywords.isEmpty {
            let rawHits: [LocalStore.MessageHit]
            switch scope {
            case .global:
                rawHits = LocalStore.shared.searchMessages(keywords: keywords, accountID: accountKey, limit: 240)
            case .watched:
                rawHits = LocalStore.shared.searchMessages(keywords: keywords, accountID: accountKey, limit: 360)
                    .filter { allowed?.contains($0.chatID) == true }
            case .chat(let chat):
                rawHits = LocalStore.shared.searchMessages(keywords: keywords, accountID: accountKey, chatID: chat.id, limit: 240)
            }
            for hit in rawHits.sorted(by: { $0.msg.time > $1.msg.time }).prefix(110) {
                let cname = chatNames[hit.chatID] ?? "未知会话"
                addLine("[\(cname) · \(hit.msg.sender) · \(formatted(hit.msg.time))] \(hit.msg.text)",
                        chatName: cname, sender: hit.msg.sender, quote: hit.msg.text, time: hit.msg.time)
                rawHitCount += 1
            }
        }

        // 2. Relevant (or recent fallback) historical summaries
        let allSummaries = LocalStore.shared.listSummaries().filter { rec in
            guard let allowed else { return true }
            return allowed.contains(rec.chatID)
        }
        var matchedSummaries = allSummaries.filter { rec in
            guard !keywords.isEmpty else { return true }
            let haystack = rec.chatName + (rec.digest?.headline ?? "") + (rec.digest?.topics.map { $0.title + $0.detail }.joined() ?? "") + rec.markdown
            return keywords.contains { haystack.localizedCaseInsensitiveContains($0) }
        }
        if matchedSummaries.isEmpty {
            // Broad question fallback: include most recent summaries in scope
            matchedSummaries = Array(allSummaries.prefix(5))
        }
        for rec in matchedSummaries.prefix(6) {
            let headline = rec.digest?.headline ?? String(rec.markdown.prefix(120))
            let topicSnippets = (rec.digest?.topics.prefix(3).map { "\($0.title)：\($0.detail.prefix(80))" } ?? []).joined(separator: "；")
            let body = topicSnippets.isEmpty ? headline : "\(headline)（\(topicSnippets)）"
            addLine("[\(rec.chatName) · 群日报 · \(rec.windowLabel)] \(body)",
                    chatName: rec.chatName, sender: "历史日报", quote: headline, time: rec.createdAt)
        }

        // 3. Relevant (or recent fallback) saved inspirations
        let allCards = LocalStore.shared.listInspirations().filter { card in
            guard let allowed else { return true }
            return allowed.contains(card.chatID)
        }
        var matchedCards = allCards.filter { card in
            guard !keywords.isEmpty else { return true }
            let haystack = card.title + card.content + card.tags.joined()
            return keywords.contains { haystack.localizedCaseInsensitiveContains($0) }
        }
        if matchedCards.isEmpty && rawHitCount == 0 {
            matchedCards = Array(allCards.prefix(5))
        }
        for card in matchedCards.prefix(5) {
            addLine("[\(card.chatName) · 灵感笔记] \(card.title)：\(card.content)",
                    chatName: card.chatName, sender: "灵感笔记", quote: "\(card.title)：\(card.content)", time: card.msgTime ?? card.createdAt)
        }

        // 4. Recent message fallback when broad question had no keyword hits
        if rawHitCount == 0 {
            let fallbackChats: [ChatItem]
            switch scope {
            case .chat(let c):
                fallbackChats = [c]
            case .watched(let list):
                fallbackChats = Array(list.prefix(4))
            case .global:
                fallbackChats = Array(chats.filter { $0.cachedMessageCount > 0 }.prefix(4))
            }
            let perChatLimit = max(30, 120 / max(1, fallbackChats.count))
            for chat in fallbackChats {
                let recent = LocalStore.shared.loadCachedMessages(accountID: accountKey, chatID: chat.id, limitLatest: perChatLimit)
                for m in recent.sorted(by: { $0.time > $1.time }) {
                    addLine("[\(chat.name) · \(m.sender) · \(formatted(m.time))] \(m.text)",
                            chatName: chat.name, sender: m.sender, quote: m.text, time: m.time)
                }
            }
        }

        return (lines.joined(separator: "\n"), citations)
    }

    private static func formatted(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: d)
    }
}
