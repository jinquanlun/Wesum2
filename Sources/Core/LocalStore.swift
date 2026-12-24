import Foundation
import WeChatData
import SQLite3

// MARK: - Domain Models

enum PipelineKind: String, CaseIterable, Codable {
    case todo
    case inspiration
    case summary
    case combined
}

enum ChatCategory: String, CaseIterable, Identifiable, Codable {
    case work = "工作"
    case group = "群聊"
    case direct = "单聊"
    case openIM = "企业微信"
    case official = "订阅/服务"
    case unrecognized = "未识别"

    var id: String { rawValue }
}

enum ReportMode: String, CaseIterable, Identifiable, Codable {
    case full = "完整版群日报"
    case concise = "简化版群日报"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .full: return "完整日报"
        case .concise: return "简化日报"
        }
    }
}

struct ChatMeta: Codable, Hashable {
    var chatID: String
    var customName: String?
    var customCategory: String?
    var customGroup: String?
    var customPrompt: String?
    var reportMode: String?
    var modelProfileID: String?
    var watched: Bool
    var pinned: Bool
    var hidden: Bool
    var updatedAt: Date

    init(chatID: String,
         customName: String?,
         customCategory: String?,
         customGroup: String? = nil,
         customPrompt: String? = nil,
         reportMode: String? = nil,
         modelProfileID: String? = nil,
         watched: Bool,
         pinned: Bool,
         hidden: Bool,
         updatedAt: Date) {
        self.chatID = chatID
        self.customName = customName
        self.customCategory = customCategory
        self.customGroup = customGroup
        self.customPrompt = customPrompt
        self.reportMode = reportMode
        self.modelProfileID = modelProfileID
        self.watched = watched
        self.pinned = pinned
        self.hidden = hidden
        self.updatedAt = updatedAt
    }
}

struct Watermark: Hashable {
    var chatID: String
    var pipeline: PipelineKind
    var lastMsgTime: Int64
    var lastMsgLocalID: Int64
    var updatedAt: Date
}

enum TodoPriority: String, CaseIterable, Codable {
    case high = "high"
    case medium = "medium"
    case low = "low"

    var label: String {
        switch self {
        case .high: return "高优"
        case .medium: return "常规"
        case .low: return "低优"
        }
    }
}

enum TodoStatus: String, CaseIterable, Codable {
    case open = "open"
    case done = "done"
}

struct TodoItem: Identifiable, Hashable, Sendable {
    let id: String
    let chatID: String
    let chatName: String
    var title: String
    var detail: String
    var owner: String
    var priority: TodoPriority
    var status: TodoStatus
    var dueAt: Date?
    var remindAt: Date?
    var notificationID: String?
    var sourceSender: String
    var sourceQuote: String
    var msgTime: Date?
    var isReviewed: Bool
    let createdAt: Date

    init(id: String,
         chatID: String,
         chatName: String,
         title: String,
         detail: String,
         owner: String,
         priority: TodoPriority,
         status: TodoStatus,
         dueAt: Date?,
         remindAt: Date?,
         notificationID: String?,
         sourceSender: String,
         sourceQuote: String,
         msgTime: Date?,
         isReviewed: Bool = true,
         createdAt: Date) {
        self.id = id
        self.chatID = chatID
        self.chatName = chatName
        self.title = title
        self.detail = detail
        self.owner = owner
        self.priority = priority
        self.status = status
        self.dueAt = dueAt
        self.remindAt = remindAt
        self.notificationID = notificationID
        self.sourceSender = sourceSender
        self.sourceQuote = sourceQuote
        self.msgTime = msgTime
        self.isReviewed = isReviewed
        self.createdAt = createdAt
    }
}

struct InspirationCard: Identifiable, Hashable, Sendable {
    let id: String
    let chatID: String
    let chatName: String
    var title: String
    var content: String
    var category: String
    var tags: [String]
    var sourceURL: String?
    var sourceSender: String
    var sourceQuote: String
    var starred: Bool
    var msgTime: Date?
    let createdAt: Date
}

struct SummaryDigest: Codable, Hashable {
    struct Topic: Codable, Hashable, Identifiable {
        var id: String { title + detail.prefix(24) }
        var title: String
        var category: String?
        var detail: String
        var conclusion: String?
        var keywords: [String]
        var participants: [String]
        var quote: String?
        var heatPercent: Int?
        var mentionCount: Int?

        init(title: String,
             category: String? = nil,
             detail: String,
             conclusion: String? = nil,
             keywords: [String] = [],
             participants: [String] = [],
             quote: String? = nil,
             heatPercent: Int? = nil,
             mentionCount: Int? = nil) {
            self.title = title
            self.category = category
            self.detail = detail
            self.conclusion = conclusion
            self.keywords = keywords
            self.participants = participants
            self.quote = quote
            self.heatPercent = heatPercent
            self.mentionCount = mentionCount
        }

        enum CodingKeys: String, CodingKey {
            case title, category, detail, conclusion, keywords, participants, quote, heatPercent, mentionCount
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            category = try c.decodeIfPresent(String.self, forKey: .category)
            detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
            conclusion = try c.decodeIfPresent(String.self, forKey: .conclusion)
            keywords = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
            participants = try c.decodeIfPresent([String].self, forKey: .participants) ?? []
            quote = try c.decodeIfPresent(String.self, forKey: .quote)
            heatPercent = try c.decodeIfPresent(Int.self, forKey: .heatPercent)
            mentionCount = try c.decodeIfPresent(Int.self, forKey: .mentionCount)
        }
    }

    struct ResourceItem: Codable, Hashable, Identifiable {
        var id: String { title + (url ?? sharer) }
        var type: String           // 教程 / 资讯 / 资源 / 工具
        var title: String
        var sharer: String
        var summary: String
        var keyPoints: [String]
        var url: String?
    }

    struct ImportantMessage: Codable, Hashable, Identifiable {
        var id: String { sender + content.prefix(24) }
        var sender: String
        var time: String?
        var kind: String           // 公告 / 通知 / 提醒 / 风险
        var priority: String       // high / medium / low
        var content: String
    }

    struct DialogueQuote: Codable, Hashable, Identifiable {
        var id: String { highlight.prefix(24) + (topic ?? "") }
        var highlight: String
        var topic: String?
        var lines: [String]
    }

    struct QAPair: Codable, Hashable, Identifiable {
        var id: String { asker + question.prefix(24) }
        var asker: String
        var question: String
        var responder: String
        var answer: String
    }

    struct SpeakerStat: Codable, Hashable, Identifiable {
        var id: String { name }
        var name: String
        var count: Int
        var traits: [String]
        var words: [String]
    }

    struct NightOwl: Codable, Hashable {
        var name: String
        var title: String
        var latestTime: String
        var lateCount: Int
        var lastMessage: String
    }

    struct WordItem: Codable, Hashable, Identifiable {
        var id: String { word }
        var word: String
        var weight: Int            // 1...5
        var category: String?
    }

    var headline: String
    var moodTag: String
    var reportMode: String?
    var activeUserCount: Int?
    var timeSpan: String?
    var participants: [String]
    var topics: [Topic]
    var resources: [ResourceItem]
    var importantMessages: [ImportantMessage]
    var dialogues: [DialogueQuote]
    var qaPairs: [QAPair]
    var decisions: [String]
    var openQuestions: [String]
    var topSpeakers: [SpeakerStat]
    var nightOwl: NightOwl?
    var wordCloud: [WordItem]

    init(headline: String,
         moodTag: String,
         reportMode: String? = nil,
         activeUserCount: Int? = nil,
         timeSpan: String? = nil,
         participants: [String],
         topics: [Topic],
         resources: [ResourceItem] = [],
         importantMessages: [ImportantMessage] = [],
         dialogues: [DialogueQuote] = [],
         qaPairs: [QAPair] = [],
         decisions: [String] = [],
         openQuestions: [String] = [],
         topSpeakers: [SpeakerStat] = [],
         nightOwl: NightOwl? = nil,
         wordCloud: [WordItem] = []) {
        self.headline = headline
        self.moodTag = moodTag
        self.reportMode = reportMode
        self.activeUserCount = activeUserCount
        self.timeSpan = timeSpan
        self.participants = participants
        self.topics = topics
        self.resources = resources
        self.importantMessages = importantMessages
        self.dialogues = dialogues
        self.qaPairs = qaPairs
        self.decisions = decisions
        self.openQuestions = openQuestions
        self.topSpeakers = topSpeakers
        self.nightOwl = nightOwl
        self.wordCloud = wordCloud
    }

    enum CodingKeys: String, CodingKey {
        case headline, moodTag, reportMode, activeUserCount, timeSpan, participants
        case topics, resources, importantMessages, dialogues, qaPairs
        case decisions, openQuestions, topSpeakers, nightOwl, wordCloud
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        headline = try c.decodeIfPresent(String.self, forKey: .headline) ?? "会话纪要"
        moodTag = try c.decodeIfPresent(String.self, forKey: .moodTag) ?? "会话纪要"
        reportMode = try c.decodeIfPresent(String.self, forKey: .reportMode)
        activeUserCount = try c.decodeIfPresent(Int.self, forKey: .activeUserCount)
        timeSpan = try c.decodeIfPresent(String.self, forKey: .timeSpan)
        participants = try c.decodeIfPresent([String].self, forKey: .participants) ?? []
        topics = try c.decodeIfPresent([Topic].self, forKey: .topics) ?? []
        resources = try c.decodeIfPresent([ResourceItem].self, forKey: .resources) ?? []
        importantMessages = try c.decodeIfPresent([ImportantMessage].self, forKey: .importantMessages) ?? []
        dialogues = try c.decodeIfPresent([DialogueQuote].self, forKey: .dialogues) ?? []
        qaPairs = try c.decodeIfPresent([QAPair].self, forKey: .qaPairs) ?? []
        decisions = try c.decodeIfPresent([String].self, forKey: .decisions) ?? []
        openQuestions = try c.decodeIfPresent([String].self, forKey: .openQuestions) ?? []
        topSpeakers = try c.decodeIfPresent([SpeakerStat].self, forKey: .topSpeakers) ?? []
        nightOwl = try c.decodeIfPresent(NightOwl.self, forKey: .nightOwl)
        wordCloud = try c.decodeIfPresent([WordItem].self, forKey: .wordCloud) ?? []
    }

    func toMarkdown(chatName: String, windowLabel: String) -> String {
        var lines: [String] = []
        lines.append("> **导读**：\(headline)")
        var metaParts: [String] = ["氛围：\(moodTag)"]
        if let active = activeUserCount, active > 0 { metaParts.append("活跃：\(active)人") }
        if let span = timeSpan, !span.isEmpty { metaParts.append("时段：\(span)") }
        if !participants.isEmpty { metaParts.append("核心发言：\(participants.prefix(6).joined(separator: "、"))") }
        lines.append("> " + metaParts.joined(separator: " · "))
        lines.append("")

        if !topics.isEmpty {
            lines.append("## 讨论热点")
            for (i, t) in topics.enumerated() {
                let cat = (t.category?.isEmpty == false) ? "[\(t.category!)] " : ""
                let who = t.participants.isEmpty ? "" : "（\(t.participants.joined(separator: "、"))）"
                lines.append("### \(i + 1). \(cat)\(t.title)\(who)")
                lines.append(t.detail)
                if let c = t.conclusion, !c.isEmpty { lines.append("- **结论/进展**：\(c)") }
                if !t.keywords.isEmpty { lines.append("- **关键词**：\(t.keywords.joined(separator: "、"))") }
                if let q = t.quote, !q.isEmpty { lines.append("> \(q)") }
                lines.append("")
            }
        }

        if !resources.isEmpty {
            lines.append("## 实用教程与资源分享")
            for r in resources {
                lines.append("### [\(r.type)] \(r.title)（分享：\(r.sharer)）")
                lines.append(r.summary)
                for p in r.keyPoints { lines.append("- \(p)") }
                if let u = r.url, !u.isEmpty { lines.append("- 链接：\(u)") }
                lines.append("")
            }
        }

        if !importantMessages.isEmpty {
            lines.append("## 重要消息汇总")
            for m in importantMessages {
                let tm = (m.time?.isEmpty == false) ? " \(m.time!)" : ""
                lines.append("- **[\(m.kind)]** \(m.sender)\(tm)：\(m.content)")
            }
            lines.append("")
        }

        if !decisions.isEmpty {
            lines.append("## 已拍板决策")
            for d in decisions { lines.append("- \(d)") }
            lines.append("")
        }

        if !dialogues.isEmpty {
            lines.append("## 有趣对话与金句")
            for dq in dialogues {
                for l in dq.lines { lines.append("> \(l)") }
                lines.append("- **亮点**：\(dq.highlight)")
                lines.append("")
            }
        }

        if !qaPairs.isEmpty {
            lines.append("## 群内问答")
            for qa in qaPairs {
                lines.append("- **Q（\(qa.asker)）**：\(qa.question)")
                lines.append("  **A（\(qa.responder)）**：\(qa.answer)")
            }
            lines.append("")
        }

        if !openQuestions.isEmpty {
            lines.append("## 悬而未决 / 待确认")
            for q in openQuestions { lines.append("- \(q)") }
            lines.append("")
        }

        if !topSpeakers.isEmpty {
            lines.append("## 话唠榜")
            for (idx, sp) in topSpeakers.enumerated() {
                let extra = sp.traits.isEmpty ? "" : "（\(sp.traits.joined(separator: "、"))）"
                lines.append("- #\(idx + 1) **\(sp.name)**：\(sp.count) 条\(extra)")
            }
            lines.append("")
        }

        if let owl = nightOwl {
            lines.append("## 熬夜冠军")
            lines.append("- **\(owl.name)**（\(owl.title)）· 最晚活跃 \(owl.latestTime) · 深夜 \(owl.lateCount) 条")
            if !owl.lastMessage.isEmpty { lines.append("> \(owl.lastMessage)") }
            lines.append("")
        }

        if !wordCloud.isEmpty {
            lines.append("## 热门关键词")
            lines.append(wordCloud.map { "#\($0.word)" }.joined(separator: " "))
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Generates a self-contained White+Green / Black+Green Daily Report HTML page for sharing/screenshots.
    func toHTML(chatName: String, windowLabel: String, msgCount: Int, createdAt: Date) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        var body = ""
        body += """
        <header>
          <div class="pill">\(esc(moodTag)) · \(esc(windowLabel))</div>
          <h1>\(esc(chatName)) 日报</h1>
          <p class="lead">\(esc(headline))</p>
          <div class="meta">
            <span>消息：\(msgCount) 条</span>
            \(activeUserCount.map { "<span>活跃：\($0) 人</span>" } ?? "")
            \(timeSpan.map { "<span>时段：\(esc($0))</span>" } ?? "")
          </div>
        </header>
        """
        if !topics.isEmpty {
            body += "<section><h2>讨论热点</h2>"
            for (i, t) in topics.enumerated() {
                let heat = t.heatPercent.map { " · 热度 \($0)%" } ?? ""
                let cat = (t.category?.isEmpty == false) ? "<span class=\"tag\">\(esc(t.category!))</span>" : ""
                body += "<div class=\"card\">\(cat)<h3>\(i + 1). \(esc(t.title))\(heat)</h3><p>\(esc(t.detail))</p>"
                if let c = t.conclusion, !c.isEmpty { body += "<p class=\"callout\">结论：\(esc(c))</p>" }
                if let q = t.quote, !q.isEmpty { body += "<blockquote>\(esc(q))</blockquote>" }
                body += "</div>"
            }
            body += "</section>"
        }
        if !resources.isEmpty {
            body += "<section><h2>实用教程与资源分享</h2>"
            for r in resources {
                body += "<div class=\"card\"><span class=\"tag\">\(esc(r.type))</span><h3>\(esc(r.title))</h3><p class=\"sub\">分享者：\(esc(r.sharer))</p><p>\(esc(r.summary))</p>"
                if !r.keyPoints.isEmpty {
                    body += "<ul>" + r.keyPoints.map { "<li>\(esc($0))</li>" }.joined() + "</ul>"
                }
                if let u = r.url, !u.isEmpty { body += "<p><a href=\"\(esc(u))\">\(esc(u))</a></p>" }
                body += "</div>"
            }
            body += "</section>"
        }
        if !importantMessages.isEmpty {
            body += "<section><h2>重要消息汇总</h2>"
            for m in importantMessages {
                body += "<div class=\"card\"><span class=\"tag\">\(esc(m.kind))</span> <strong>\(esc(m.sender))</strong> <span class=\"sub\">\(esc(m.time ?? ""))</span><p>\(esc(m.content))</p></div>"
            }
            body += "</section>"
        }
        if !dialogues.isEmpty {
            body += "<section><h2>有趣对话与金句</h2>"
            for dq in dialogues {
                body += "<div class=\"card\">" + dq.lines.map { "<blockquote>\(esc($0))</blockquote>" }.joined()
                body += "<p class=\"callout\">\(esc(dq.highlight))</p></div>"
            }
            body += "</section>"
        }
        if !qaPairs.isEmpty {
            body += "<section><h2>问题与解答</h2>"
            for qa in qaPairs {
                body += "<div class=\"card\"><p><strong>Q (\(esc(qa.asker))):</strong> \(esc(qa.question))</p><p class=\"callout\"><strong>A (\(esc(qa.responder))):</strong> \(esc(qa.answer))</p></div>"
            }
            body += "</section>"
        }
        if !topSpeakers.isEmpty || nightOwl != nil {
            body += "<section><h2>群内数据</h2>"
            if !topSpeakers.isEmpty {
                body += "<div class=\"card\"><h3>话唠榜</h3><ul>"
                for (idx, s) in topSpeakers.enumerated() {
                    let tr = s.traits.isEmpty ? "" : " · " + s.traits.joined(separator: " / ")
                    body += "<li>#\(idx + 1) <strong>\(esc(s.name))</strong>（\(s.count) 条\(esc(tr))）</li>"
                }
                body += "</ul></div>"
            }
            if let owl = nightOwl {
                body += "<div class=\"card\"><h3>👑 熬夜冠军：\(esc(owl.name))</h3><p class=\"sub\">\(esc(owl.title)) · 最晚 \(esc(owl.latestTime)) · 深夜 \(owl.lateCount) 条</p>"
                if !owl.lastMessage.isEmpty { body += "<blockquote>\(esc(owl.lastMessage))</blockquote>" }
                body += "</div>"
            }
            body += "</section>"
        }
        if !wordCloud.isEmpty {
            body += "<section><h2>热门词云</h2><div class=\"cloud\">"
            for w in wordCloud {
                let size = 13 + max(1, min(5, w.weight)) * 3
                body += "<span class=\"word\" style=\"font-size:\(size)px\">\(esc(w.word))</span>"
            }
            body += "</div></section>"
        }
        body += "<footer>由 Wesum 生成 · \(fmt.string(from: createdAt))</footer>"

        return """
        <!DOCTYPE html>
        <html lang="zh-CN"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(esc(chatName)) 日报</title>
        <style>
        :root{--bg:#070908;--card:#111513;--muted:#1a211d;--text:#f3f7f4;--sub:#94a39a;--green:#1ad978;}
        @media(prefers-color-scheme:light){:root{--bg:#f4f6f5;--card:#ffffff;--muted:#edf2ef;--text:#111814;--sub:#5e6e65;--green:#07c160;}}
        *{box-sizing:border-box}body{margin:0;padding:24px 16px;background:var(--bg);color:var(--text);font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif;line-height:1.6;max-width:780px;margin:0 auto}
        header{background:var(--card);border:1px solid rgba(26,217,120,.25);border-radius:20px;padding:24px;margin-bottom:20px}
        .pill{display:inline-block;background:rgba(7,193,96,.15);color:var(--green);padding:4px 12px;border-radius:999px;font-size:12px;font-weight:700}
        h1{margin:10px 0 6px;font-size:26px}h2{font-size:18px;color:var(--green);margin:24px 0 12px}h3{margin:6px 0;font-size:16px}
        .lead{font-size:15px;color:var(--text);margin:6px 0 14px}.sub{font-size:13px;color:var(--sub)}
        .meta{display:flex;flex-wrap:wrap;gap:8px}.meta span{background:var(--muted);padding:4px 10px;border-radius:999px;font-size:12px;color:var(--sub)}
        .card{background:var(--card);border-radius:16px;padding:16px;margin-bottom:12px;border:1px solid rgba(128,128,128,.12)}
        .tag{display:inline-block;background:rgba(7,193,96,.14);color:var(--green);padding:2px 9px;border-radius:999px;font-size:12px;font-weight:600;margin-right:6px}
        .callout{background:rgba(7,193,96,.10);border-left:3px solid var(--green);padding:8px 12px;border-radius:8px;font-size:14px}
        blockquote{margin:8px 0;padding:8px 12px;background:var(--muted);border-left:3px solid var(--green);border-radius:8px;color:var(--sub);font-size:13px}
        a{color:var(--green);word-break:break-all}.cloud{display:flex;flex-wrap:wrap;gap:8px;background:var(--card);padding:16px;border-radius:16px}
        .word{background:var(--muted);color:var(--green);padding:4px 11px;border-radius:999px;font-weight:600}
        footer{text-align:center;color:var(--sub);font-size:12px;margin-top:28px}
        </style></head><body>\(body)</body></html>
        """
    }
}

struct SummaryRecord: Identifiable, Hashable, Sendable {
    let id: String
    let chatID: String
    let chatName: String
    let windowLabel: String
    let rangeStart: Date?
    let rangeEnd: Date?
    let msgCount: Int
    let markdown: String
    let digest: SummaryDigest?
    let createdAt: Date
}

struct PersistedQAMessage: Identifiable, Codable, Hashable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }
    let id: UUID
    let role: Role
    var text: String
    var citations: [QACitation]
    var suggestedTitle: String?
    var originChatName: String?
    var scopeLabel: String?

    init(id: UUID = UUID(),
         role: Role,
         text: String,
         citations: [QACitation] = [],
         suggestedTitle: String? = nil,
         originChatName: String? = nil,
         scopeLabel: String? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.citations = citations
        self.suggestedTitle = suggestedTitle
        self.originChatName = originChatName
        self.scopeLabel = scopeLabel
    }
}

struct PersistedQASession: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var title: String
    var scopeKind: String        // "global" | "watched" | "single"
    var chatID: String?
    var chatName: String?
    var messages: [PersistedQAMessage]
    var updatedAt: Date
}

// MARK: - Persistent 3-Tier Store

final class LocalStore: @unchecked Sendable {
    nonisolated(unsafe) static let shared = LocalStore()

    private let lock = NSLock()
    private let dbURL: URL

    init(directory: URL? = nil) {
        let base: URL
        if let directory {
            base = directory
        } else {
            base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                in: .userDomainMask,
                                                appropriateFor: nil,
                                                create: true))
                ?? FileManager.default.temporaryDirectory
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.dbURL = base.appendingPathComponent("wqsummary_store.sqlite")
        try? migrate()
    }

    private func openDB() throws -> SQLDB {
        try SQLDB(path: dbURL.path, readWrite: true, create: true)
    }

    private func migrate() throws {
        try lock.withLock {
            let db = try openDB()
            try db.execute("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS chat_meta (
                chat_id TEXT PRIMARY KEY,
                custom_name TEXT,
                custom_category TEXT,
                watched INTEGER NOT NULL DEFAULT 0,
                pinned INTEGER NOT NULL DEFAULT 0,
                hidden INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS cached_chats (
                account_id TEXT NOT NULL,
                chat_id TEXT NOT NULL,
                user_name TEXT,
                resolved_name TEXT NOT NULL,
                is_group INTEGER NOT NULL DEFAULT 0,
                is_openim INTEGER NOT NULL DEFAULT 0,
                auto_category TEXT NOT NULL,
                tags_json TEXT NOT NULL DEFAULT '[]',
                table_name TEXT NOT NULL,
                db_file TEXT NOT NULL,
                message_count INTEGER NOT NULL DEFAULT 0,
                last_msg_time REAL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (account_id, chat_id)
            );
            CREATE TABLE IF NOT EXISTS cached_messages (
                account_id TEXT NOT NULL,
                chat_id TEXT NOT NULL,
                local_id INTEGER NOT NULL,
                msg_time REAL NOT NULL,
                sender TEXT NOT NULL,
                is_self INTEGER NOT NULL DEFAULT 0,
                text TEXT NOT NULL,
                extracted_url TEXT,
                PRIMARY KEY (account_id, chat_id, local_id)
            );
            CREATE INDEX IF NOT EXISTS idx_cmsg_lookup ON cached_messages(account_id, chat_id, msg_time ASC);
            CREATE TABLE IF NOT EXISTS ocr_cache (
                chat_id TEXT NOT NULL,
                local_id INTEGER NOT NULL,
                ocr_text TEXT NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (chat_id, local_id)
            );
            CREATE TABLE IF NOT EXISTS watermarks (
                chat_id TEXT NOT NULL,
                pipeline TEXT NOT NULL,
                last_msg_time INTEGER NOT NULL,
                last_msg_local_id INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL,
                PRIMARY KEY (chat_id, pipeline)
            );
            CREATE TABLE IF NOT EXISTS todos (
                id TEXT PRIMARY KEY,
                chat_id TEXT NOT NULL,
                chat_name TEXT NOT NULL,
                title TEXT NOT NULL,
                detail TEXT NOT NULL DEFAULT '',
                owner TEXT NOT NULL DEFAULT '我',
                priority TEXT NOT NULL DEFAULT 'medium',
                status TEXT NOT NULL DEFAULT 'open',
                due_at REAL,
                remind_at REAL,
                notification_id TEXT,
                source_sender TEXT NOT NULL DEFAULT '',
                source_quote TEXT NOT NULL DEFAULT '',
                msg_time REAL,
                created_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_todos_status ON todos(status, created_at DESC);
            CREATE TABLE IF NOT EXISTS inspirations (
                id TEXT PRIMARY KEY,
                chat_id TEXT NOT NULL,
                chat_name TEXT NOT NULL,
                title TEXT NOT NULL,
                content TEXT NOT NULL,
                category TEXT NOT NULL,
                tags_json TEXT NOT NULL DEFAULT '[]',
                source_url TEXT,
                source_sender TEXT NOT NULL DEFAULT '',
                source_quote TEXT NOT NULL DEFAULT '',
                starred INTEGER NOT NULL DEFAULT 0,
                msg_time REAL,
                created_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_insp_created ON inspirations(created_at DESC);
            CREATE TABLE IF NOT EXISTS summaries (
                id TEXT PRIMARY KEY,
                chat_id TEXT NOT NULL,
                chat_name TEXT NOT NULL,
                window_label TEXT NOT NULL,
                range_start REAL,
                range_end REAL,
                msg_count INTEGER NOT NULL DEFAULT 0,
                markdown TEXT NOT NULL,
                digest_json TEXT,
                created_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_sum_created ON summaries(created_at DESC);
            """)

            // Additive migrations for existing installations
            let metaCols = Set((try? db.columnNames(table: "chat_meta")) ?? [])
            if !metaCols.contains("watched") {
                try? db.execute("ALTER TABLE chat_meta ADD COLUMN watched INTEGER NOT NULL DEFAULT 0;")
            }
            if !metaCols.contains("custom_group") {
                try? db.execute("ALTER TABLE chat_meta ADD COLUMN custom_group TEXT;")
            }
            if !metaCols.contains("custom_prompt") {
                try? db.execute("ALTER TABLE chat_meta ADD COLUMN custom_prompt TEXT;")
            }
            if !metaCols.contains("report_mode") {
                try? db.execute("ALTER TABLE chat_meta ADD COLUMN report_mode TEXT;")
            }
            if !metaCols.contains("model_profile_id") {
                try? db.execute("ALTER TABLE chat_meta ADD COLUMN model_profile_id TEXT;")
            }
            let sumCols = Set((try? db.columnNames(table: "summaries")) ?? [])
            if !sumCols.contains("digest_json") {
                try? db.execute("ALTER TABLE summaries ADD COLUMN digest_json TEXT;")
            }
            let todoCols = Set((try? db.columnNames(table: "todos")) ?? [])
            if !todoCols.contains("is_reviewed") {
                try? db.execute("ALTER TABLE todos ADD COLUMN is_reviewed INTEGER NOT NULL DEFAULT 1;")
            }
            try? db.execute("""
            CREATE TABLE IF NOT EXISTS qa_sessions (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                scope_kind TEXT NOT NULL DEFAULT 'global',
                chat_id TEXT,
                chat_name TEXT,
                messages_json TEXT NOT NULL DEFAULT '[]',
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_qa_updated ON qa_sessions(updated_at DESC);
            CREATE TABLE IF NOT EXISTS attachment_cache (
                cache_key TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                title TEXT NOT NULL DEFAULT '',
                content TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            """)
        }
    }

    // MARK: - ChatMeta (Watched / Custom Name / Group / Prompt / Pin / Hide)

    func allChatMeta() -> [String: ChatMeta] {
        lock.withLock {
            guard let db = try? openDB() else { return [:] }
            var out: [String: ChatMeta] = [:]
            try? db.query("""
            SELECT chat_id, custom_name, custom_category, watched, pinned, hidden, updated_at,
                   custom_group, custom_prompt, report_mode, model_profile_id
            FROM chat_meta
            """) { s in
                guard let id = SQLDB.text(s, 0) else { return }
                out[id] = ChatMeta(
                    chatID: id,
                    customName: SQLDB.text(s, 1),
                    customCategory: SQLDB.text(s, 2),
                    customGroup: SQLDB.text(s, 7),
                    customPrompt: SQLDB.text(s, 8),
                    reportMode: SQLDB.text(s, 9),
                    modelProfileID: SQLDB.text(s, 10),
                    watched: (SQLDB.int(s, 3) ?? 0) != 0,
                    pinned: (SQLDB.int(s, 4) ?? 0) != 0,
                    hidden: (SQLDB.int(s, 5) ?? 0) != 0,
                    updatedAt: Date(timeIntervalSince1970: SQLDB.double(s, 6) ?? 0)
                )
            }
            return out
        }
    }

    func saveChatMeta(_ meta: ChatMeta) throws {
        try lock.withLock {
            let db = try openDB()
            try db.query("""
            INSERT INTO chat_meta (chat_id, custom_name, custom_category, custom_group, custom_prompt,
                                   report_mode, model_profile_id, watched, pinned, hidden, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(chat_id) DO UPDATE SET
                custom_name=excluded.custom_name,
                custom_category=excluded.custom_category,
                custom_group=excluded.custom_group,
                custom_prompt=excluded.custom_prompt,
                report_mode=excluded.report_mode,
                model_profile_id=excluded.model_profile_id,
                watched=excluded.watched,
                pinned=excluded.pinned,
                hidden=excluded.hidden,
                updated_at=excluded.updated_at
            """, bind: [
                meta.chatID,
                meta.customName,
                meta.customCategory,
                meta.customGroup,
                meta.customPrompt,
                meta.reportMode,
                meta.modelProfileID,
                meta.watched ? 1 : 0,
                meta.pinned ? 1 : 0,
                meta.hidden ? 1 : 0,
                meta.updatedAt.timeIntervalSince1970
            ]) { _ in }
        }
    }

    // MARK: - Tier 1: Cached Chat Index

    func saveCachedChats(_ chats: [ChatItem], accountID: String) {
        lock.withLock {
            guard let db = try? openDB() else { return }
            let now = Date().timeIntervalSince1970
            try? db.execute("BEGIN TRANSACTION;")
            try? db.query("DELETE FROM cached_chats WHERE account_id=?", bind: [accountID]) { _ in }
            for c in chats {
                let tagsJSON = (try? JSONEncoder().encode(c.tags)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                try? db.query("""
                INSERT INTO cached_chats (account_id, chat_id, user_name, resolved_name, is_group, is_openim,
                                          auto_category, tags_json, table_name, db_file, message_count, last_msg_time, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, bind: [
                    accountID, c.id, c.userName, c.resolvedName,
                    c.isGroup ? 1 : 0, c.isOpenIM ? 1 : 0,
                    c.category.rawValue, tagsJSON, c.tableName, c.dbFile,
                    c.messageCount, c.lastMessageTime?.timeIntervalSince1970, now
                ]) { _ in }
            }
            try? db.execute("COMMIT;")
        }
    }

    func loadCachedChats(accountID: String) -> [ChatItem] {
        let metaMap = allChatMeta()
        let watermarks = maxWatermarksByChat()
        let cachedCounts = cachedMessageCounts(accountID: accountID)

        return lock.withLock {
            guard let db = try? openDB() else { return [] }
            var out: [ChatItem] = []
            let sql = """
            SELECT chat_id, user_name, resolved_name, is_group, is_openim, auto_category,
                   tags_json, table_name, db_file, message_count, last_msg_time
            FROM cached_chats WHERE account_id=?
            """
            try? db.query(sql, bind: [accountID]) { s in
                guard let chatID = SQLDB.text(s, 0),
                      let resolvedName = SQLDB.text(s, 2),
                      let tableName = SQLDB.text(s, 7),
                      let dbFile = SQLDB.text(s, 8) else { return }
                let meta = metaMap[chatID]
                let displayName = (meta?.customName?.isEmpty == false) ? meta!.customName! : resolvedName
                let autoCat = ChatCategory(rawValue: SQLDB.text(s, 5) ?? "") ?? .direct
                let cat = meta?.customCategory.flatMap(ChatCategory.init(rawValue:)) ?? autoCat
                let tagsRaw = SQLDB.text(s, 6) ?? "[]"
                let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsRaw.utf8))) ?? []
                let lastSec = SQLDB.double(s, 10)
                let lastDate = lastSec.map { Date(timeIntervalSince1970: $0) }
                let hasNew: Bool
                if let wm = watermarks[chatID], let lastSec {
                    hasNew = Int64(lastSec) > wm
                } else {
                    hasNew = true
                }

                out.append(ChatItem(
                    id: chatID,
                    userName: SQLDB.text(s, 1),
                    name: displayName,
                    resolvedName: resolvedName,
                    isGroup: (SQLDB.int(s, 3) ?? 0) != 0,
                    isOpenIM: (SQLDB.int(s, 4) ?? 0) != 0,
                    category: cat,
                    tags: tags,
                    tableName: tableName,
                    dbFile: dbFile,
                    messageCount: SQLDB.int(s, 9) ?? 0,
                    lastMessageTime: lastDate,
                    memberNames: [:],
                    watched: meta?.watched ?? false,
                    pinned: meta?.pinned ?? false,
                    hidden: meta?.hidden ?? false,
                    customGroup: meta?.customGroup,
                    customPrompt: meta?.customPrompt,
                    reportMode: meta?.reportMode,
                    modelProfileID: meta?.modelProfileID,
                    hasNewSinceLastRun: hasNew,
                    cachedMessageCount: cachedCounts[chatID] ?? 0
                ))
            }
            return out.sorted { a, b in
                if a.pinned != b.pinned { return a.pinned && !b.pinned }
                if a.watched != b.watched { return a.watched && !b.watched }
                let ta = a.lastMessageTime?.timeIntervalSince1970 ?? 0
                let tb = b.lastMessageTime?.timeIntervalSince1970 ?? 0
                if ta != tb { return ta > tb }
                return a.messageCount > b.messageCount
            }
        }
    }

    // MARK: - Tier 2: Rolling Cleaned Message Cache

    func cacheMessages(_ msgs: [Msg], accountID: String, chatID: String, retentionDays: Double = 400) {
        guard !msgs.isEmpty else { return }
        lock.withLock {
            guard let db = try? openDB() else { return }
            let cutoff = Date().addingTimeInterval(-retentionDays * 86_400).timeIntervalSince1970
            try? db.execute("BEGIN TRANSACTION;")
            for m in msgs {
                try? db.query("""
                INSERT INTO cached_messages (account_id, chat_id, local_id, msg_time, sender, is_self, text, extracted_url)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(account_id, chat_id, local_id) DO UPDATE SET
                    text=excluded.text,
                    extracted_url=COALESCE(excluded.extracted_url, cached_messages.extracted_url)
                """, bind: [
                    accountID, chatID, m.localID, m.time.timeIntervalSince1970,
                    m.sender, m.isSelf ? 1 : 0, m.text, m.extractedURL
                ]) { _ in }
            }
            try? db.query("DELETE FROM cached_messages WHERE msg_time < ?", bind: [cutoff]) { _ in }
            try? db.execute("COMMIT;")
        }
    }

    func loadCachedMessages(accountID: String,
                            chatID: String,
                            since: Date? = nil,
                            until: Date? = nil,
                            afterTime: Int64? = nil,
                            afterLocalID: Int64? = nil,
                            limitLatest: Int? = nil) -> [Msg] {
        lock.withLock {
            guard let db = try? openDB() else { return [] }
            var clauses = ["account_id=?", "chat_id=?"]
            var bind: [Any?] = [accountID, chatID]
            if let since {
                clauses.append("msg_time >= ?")
                bind.append(since.timeIntervalSince1970)
            }
            if let until {
                clauses.append("msg_time <= ?")
                bind.append(until.timeIntervalSince1970)
            }
            if let afterTime, afterTime > 0 {
                clauses.append("(CAST(msg_time AS INTEGER) > ? OR (CAST(msg_time AS INTEGER) = ? AND local_id > ?))")
                bind.append(afterTime)
                bind.append(afterTime)
                bind.append(afterLocalID ?? 0)
            }

            let orderAndLimit: String
            if let limitLatest, limitLatest > 0 {
                orderAndLimit = "ORDER BY msg_time DESC, local_id DESC LIMIT \(limitLatest)"
            } else {
                orderAndLimit = "ORDER BY msg_time ASC, local_id ASC"
            }

            let sql = """
            SELECT local_id, msg_time, sender, is_self, text, extracted_url
            FROM cached_messages
            WHERE \(clauses.joined(separator: " AND "))
            \(orderAndLimit)
            """
            var out: [Msg] = []
            try? db.query(sql, bind: bind) { s in
                out.append(Msg(
                    localID: SQLDB.int64(s, 0) ?? 0,
                    time: Date(timeIntervalSince1970: SQLDB.double(s, 1) ?? 0),
                    sender: SQLDB.text(s, 2) ?? "",
                    isSelf: (SQLDB.int(s, 3) ?? 0) != 0,
                    text: SQLDB.text(s, 4) ?? "",
                    extractedURL: SQLDB.text(s, 5)
                ))
            }
            if let limitLatest, limitLatest > 0 {
                out.reverse()
            }
            return out
        }
    }

    func cachedMessageCounts(accountID: String) -> [String: Int] {
        lock.withLock {
            guard let db = try? openDB() else { return [:] }
            var out: [String: Int] = [:]
            try? db.query("SELECT chat_id, COUNT(*) FROM cached_messages WHERE account_id=? GROUP BY chat_id", bind: [accountID]) { s in
                if let cid = SQLDB.text(s, 0), let cnt = SQLDB.int(s, 1) {
                    out[cid] = cnt
                }
            }
            return out
        }
    }

    struct MessageHit {
        let chatID: String
        let msg: Msg
    }

    /// Keyword search over the Tier-2 cleaned-message cache (OR'd substring match), used by
    /// the Q&A feature. Only ever sees messages that were already cached (watched chats, or
    /// any chat previously opened/analyzed) — it never reads WeChat's live container itself.
    func searchMessages(keywords: [String], accountID: String, chatID: String? = nil, limit: Int = 300) -> [MessageHit] {
        guard !keywords.isEmpty else { return [] }
        return lock.withLock {
            guard let db = try? openDB() else { return [] }
            var clauses = ["account_id=?"]
            var bind: [Any?] = [accountID]
            if let chatID {
                clauses.append("chat_id=?")
                bind.append(chatID)
            }
            let kwClause = keywords.map { _ in "text LIKE ?" }.joined(separator: " OR ")
            clauses.append("(\(kwClause))")
            for k in keywords { bind.append("%\(k)%") }

            let sql = """
            SELECT chat_id, local_id, msg_time, sender, is_self, text, extracted_url
            FROM cached_messages
            WHERE \(clauses.joined(separator: " AND "))
            ORDER BY msg_time DESC
            LIMIT \(limit)
            """
            var out: [MessageHit] = []
            try? db.query(sql, bind: bind) { s in
                out.append(MessageHit(
                    chatID: SQLDB.text(s, 0) ?? "",
                    msg: Msg(
                        localID: SQLDB.int64(s, 1) ?? 0,
                        time: Date(timeIntervalSince1970: SQLDB.double(s, 2) ?? 0),
                        sender: SQLDB.text(s, 3) ?? "",
                        isSelf: (SQLDB.int(s, 4) ?? 0) != 0,
                        text: SQLDB.text(s, 5) ?? "",
                        extractedURL: SQLDB.text(s, 6)
                    )
                ))
            }
            return out
        }
    }

    func totalCachedMessageCount() -> Int {
        lock.withLock {
            guard let db = try? openDB() else { return 0 }
            var total = 0
            try? db.query("SELECT COUNT(*) FROM cached_messages") { s in
                total = SQLDB.int(s, 0) ?? 0
            }
            return total
        }
    }

    // MARK: - OCR Cache

    func ocrMap(for chatID: String) -> [Int64: String] {
        lock.withLock {
            guard let db = try? openDB() else { return [:] }
            var out: [Int64: String] = [:]
            try? db.query("SELECT local_id, ocr_text FROM ocr_cache WHERE chat_id=?", bind: [chatID]) { s in
                if let lid = SQLDB.int64(s, 0), let txt = SQLDB.text(s, 1) {
                    out[lid] = txt
                }
            }
            return out
        }
    }

    func saveOCR(chatID: String, entries: [Int64: String]) {
        guard !entries.isEmpty else { return }
        lock.withLock {
            guard let db = try? openDB() else { return }
            let now = Date().timeIntervalSince1970
            try? db.execute("BEGIN TRANSACTION;")
            for (lid, txt) in entries {
                try? db.query("""
                INSERT INTO ocr_cache (chat_id, local_id, ocr_text, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(chat_id, local_id) DO UPDATE SET ocr_text=excluded.ocr_text, updated_at=excluded.updated_at
                """, bind: [chatID, lid, txt, now]) { _ in }
            }
            try? db.execute("COMMIT;")
        }
    }

    // MARK: - Watermarks

    func watermark(chatID: String, pipeline: PipelineKind) -> Watermark? {
        lock.withLock {
            guard let db = try? openDB() else { return nil }
            var res: Watermark?
            try? db.query("""
            SELECT last_msg_time, last_msg_local_id, updated_at
            FROM watermarks WHERE chat_id=? AND pipeline=? LIMIT 1
            """, bind: [chatID, pipeline.rawValue]) { s in
                res = Watermark(
                    chatID: chatID,
                    pipeline: pipeline,
                    lastMsgTime: SQLDB.int64(s, 0) ?? 0,
                    lastMsgLocalID: SQLDB.int64(s, 1) ?? 0,
                    updatedAt: Date(timeIntervalSince1970: SQLDB.double(s, 2) ?? 0)
                )
            }
            return res
        }
    }

    func maxWatermarksByChat() -> [String: Int64] {
        lock.withLock {
            guard let db = try? openDB() else { return [:] }
            var out: [String: Int64] = [:]
            try? db.query("SELECT chat_id, MAX(last_msg_time) FROM watermarks GROUP BY chat_id") { s in
                if let id = SQLDB.text(s, 0), let t = SQLDB.int64(s, 1) {
                    out[id] = t
                }
            }
            return out
        }
    }

    func saveWatermark(_ w: Watermark) throws {
        try lock.withLock {
            let db = try openDB()
            try db.query("""
            INSERT INTO watermarks (chat_id, pipeline, last_msg_time, last_msg_local_id, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(chat_id, pipeline) DO UPDATE SET
                last_msg_time=MAX(watermarks.last_msg_time, excluded.last_msg_time),
                last_msg_local_id=CASE
                    WHEN excluded.last_msg_time > watermarks.last_msg_time THEN excluded.last_msg_local_id
                    WHEN excluded.last_msg_time = watermarks.last_msg_time THEN MAX(watermarks.last_msg_local_id, excluded.last_msg_local_id)
                    ELSE watermarks.last_msg_local_id
                END,
                updated_at=excluded.updated_at
            """, bind: [
                w.chatID,
                w.pipeline.rawValue,
                w.lastMsgTime,
                w.lastMsgLocalID,
                w.updatedAt.timeIntervalSince1970
            ]) { _ in }
        }
    }

    // MARK: - Todos

    func listTodos() -> [TodoItem] {
        lock.withLock {
            guard let db = try? openDB() else { return [] }
            var out: [TodoItem] = []
            let sql = """
            SELECT id, chat_id, chat_name, title, detail, owner, priority, status,
                   due_at, remind_at, notification_id, source_sender, source_quote, msg_time, created_at,
                   COALESCE(is_reviewed, 1)
            FROM todos
            ORDER BY CASE WHEN status='open' THEN 0 ELSE 1 END,
                     CASE priority WHEN 'high' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END,
                     created_at DESC
            """
            try? db.query(sql) { s in
                guard let id = SQLDB.text(s, 0),
                      let chatID = SQLDB.text(s, 1),
                      let chatName = SQLDB.text(s, 2),
                      let title = SQLDB.text(s, 3) else { return }
                out.append(TodoItem(
                    id: id,
                    chatID: chatID,
                    chatName: chatName,
                    title: title,
                    detail: SQLDB.text(s, 4) ?? "",
                    owner: SQLDB.text(s, 5) ?? "我",
                    priority: TodoPriority(rawValue: SQLDB.text(s, 6) ?? "") ?? .medium,
                    status: TodoStatus(rawValue: SQLDB.text(s, 7) ?? "") ?? .open,
                    dueAt: SQLDB.double(s, 8).map { Date(timeIntervalSince1970: $0) },
                    remindAt: SQLDB.double(s, 9).map { Date(timeIntervalSince1970: $0) },
                    notificationID: SQLDB.text(s, 10),
                    sourceSender: SQLDB.text(s, 11) ?? "",
                    sourceQuote: SQLDB.text(s, 12) ?? "",
                    msgTime: SQLDB.double(s, 13).map { Date(timeIntervalSince1970: $0) },
                    isReviewed: (SQLDB.int(s, 15) ?? 1) != 0,
                    createdAt: Date(timeIntervalSince1970: SQLDB.double(s, 14) ?? 0)
                ))
            }
            return out
        }
    }

    @discardableResult
    func insertTodosDeduplicated(_ items: [TodoItem]) throws -> [TodoItem] {
        try lock.withLock {
            let db = try openDB()
            var existingKeys: Set<String> = []
            try db.query("SELECT chat_id, title, source_quote FROM todos") { s in
                let cid = SQLDB.text(s, 0) ?? ""
                let t = (SQLDB.text(s, 1) ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                let q = (SQLDB.text(s, 2) ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                existingKeys.insert("\(cid)|\(t)")
                if !q.isEmpty { existingKeys.insert("\(cid)|q|\(q.prefix(60))") }
            }

            var inserted: [TodoItem] = []
            for item in items {
                let titleKey = "\(item.chatID)|\(item.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))"
                let quoteKey = "\(item.chatID)|q|\(item.sourceQuote.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))"
                if existingKeys.contains(titleKey) || (!item.sourceQuote.isEmpty && existingKeys.contains(quoteKey)) {
                    continue
                }
                existingKeys.insert(titleKey)
                if !item.sourceQuote.isEmpty { existingKeys.insert(quoteKey) }

                try insertTodoRow(db, item)
                inserted.append(item)
            }
            return inserted
        }
    }

    func upsertTodo(_ item: TodoItem) throws {
        try lock.withLock {
            let db = try openDB()
            try insertTodoRow(db, item)
        }
    }

    private func insertTodoRow(_ db: SQLDB, _ item: TodoItem) throws {
        try db.query("""
        INSERT INTO todos (id, chat_id, chat_name, title, detail, owner, priority, status,
                           due_at, remind_at, notification_id, source_sender, source_quote, msg_time, is_reviewed, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title=excluded.title,
            detail=excluded.detail,
            owner=excluded.owner,
            priority=excluded.priority,
            status=excluded.status,
            due_at=excluded.due_at,
            remind_at=excluded.remind_at,
            notification_id=excluded.notification_id,
            is_reviewed=excluded.is_reviewed
        """, bind: [
            item.id, item.chatID, item.chatName, item.title, item.detail, item.owner,
            item.priority.rawValue, item.status.rawValue,
            item.dueAt?.timeIntervalSince1970,
            item.remindAt?.timeIntervalSince1970,
            item.notificationID,
            item.sourceSender, item.sourceQuote,
            item.msgTime?.timeIntervalSince1970,
            item.isReviewed ? 1 : 0,
            item.createdAt.timeIntervalSince1970
        ]) { _ in }
    }

    func markTodoReviewed(id: String) throws {
        try lock.withLock {
            let db = try openDB()
            try db.query("UPDATE todos SET is_reviewed=1 WHERE id=?", bind: [id]) { _ in }
        }
    }

    func markAllTodosReviewed() throws {
        try lock.withLock {
            let db = try openDB()
            try db.execute("UPDATE todos SET is_reviewed=1 WHERE is_reviewed=0;")
        }
    }

    func deleteTodo(id: String) throws {
        try lock.withLock {
            let db = try openDB()
            try db.query("DELETE FROM todos WHERE id=?", bind: [id]) { _ in }
        }
    }

    // MARK: - Inspirations

    func listInspirations() -> [InspirationCard] {
        lock.withLock {
            guard let db = try? openDB() else { return [] }
            var out: [InspirationCard] = []
            let sql = """
            SELECT id, chat_id, chat_name, title, content, category, tags_json,
                   source_url, source_sender, source_quote, starred, msg_time, created_at
            FROM inspirations
            ORDER BY starred DESC, created_at DESC
            """
            try? db.query(sql) { s in
                guard let id = SQLDB.text(s, 0),
                      let chatID = SQLDB.text(s, 1),
                      let chatName = SQLDB.text(s, 2),
                      let title = SQLDB.text(s, 3),
                      let content = SQLDB.text(s, 4) else { return }
                let tagsRaw = SQLDB.text(s, 6) ?? "[]"
                let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsRaw.utf8))) ?? []
                out.append(InspirationCard(
                    id: id,
                    chatID: chatID,
                    chatName: chatName,
                    title: title,
                    content: content,
                    category: SQLDB.text(s, 5) ?? "随想",
                    tags: tags,
                    sourceURL: SQLDB.text(s, 7),
                    sourceSender: SQLDB.text(s, 8) ?? "",
                    sourceQuote: SQLDB.text(s, 9) ?? "",
                    starred: (SQLDB.int(s, 10) ?? 0) != 0,
                    msgTime: SQLDB.double(s, 11).map { Date(timeIntervalSince1970: $0) },
                    createdAt: Date(timeIntervalSince1970: SQLDB.double(s, 12) ?? 0)
                ))
            }
            return out
        }
    }

    @discardableResult
    func insertInspirationsDeduplicated(_ cards: [InspirationCard]) throws -> [InspirationCard] {
        try lock.withLock {
            let db = try openDB()
            var existingKeys: Set<String> = []
            try db.query("SELECT chat_id, title, source_url FROM inspirations") { s in
                let cid = SQLDB.text(s, 0) ?? ""
                let t = (SQLDB.text(s, 1) ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                existingKeys.insert("\(cid)|\(t)")
                if let u = SQLDB.text(s, 2), !u.isEmpty {
                    existingKeys.insert("\(cid)|u|\(u)")
                }
            }

            var inserted: [InspirationCard] = []
            for card in cards {
                let titleKey = "\(card.chatID)|\(card.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))"
                if existingKeys.contains(titleKey) { continue }
                if let url = card.sourceURL, !url.isEmpty, existingKeys.contains("\(card.chatID)|u|\(url)") {
                    continue
                }
                existingKeys.insert(titleKey)
                if let url = card.sourceURL, !url.isEmpty { existingKeys.insert("\(card.chatID)|u|\(url)") }

                try upsertInspirationRow(db, card)
                inserted.append(card)
            }
            return inserted
        }
    }

    func upsertInspiration(_ card: InspirationCard) throws {
        try lock.withLock {
            let db = try openDB()
            try upsertInspirationRow(db, card)
        }
    }

    private func upsertInspirationRow(_ db: SQLDB, _ card: InspirationCard) throws {
        let tagsData = (try? JSONEncoder().encode(card.tags)) ?? Data("[]".utf8)
        let tagsJSON = String(decoding: tagsData, as: UTF8.self)
        try db.query("""
        INSERT INTO inspirations (id, chat_id, chat_name, title, content, category, tags_json,
                                  source_url, source_sender, source_quote, starred, msg_time, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title=excluded.title,
            content=excluded.content,
            category=excluded.category,
            tags_json=excluded.tags_json,
            source_url=excluded.source_url,
            starred=excluded.starred
        """, bind: [
            card.id, card.chatID, card.chatName, card.title, card.content, card.category,
            tagsJSON, card.sourceURL, card.sourceSender, card.sourceQuote,
            card.starred ? 1 : 0,
            card.msgTime?.timeIntervalSince1970,
            card.createdAt.timeIntervalSince1970
        ]) { _ in }
    }

    func deleteInspiration(id: String) throws {
        try lock.withLock {
            let db = try openDB()
            try db.query("DELETE FROM inspirations WHERE id=?", bind: [id]) { _ in }
        }
    }

    // MARK: - Summaries (Structured Digest + Markdown)

    func listSummaries() -> [SummaryRecord] {
        lock.withLock {
            guard let db = try? openDB() else { return [] }
            var out: [SummaryRecord] = []
            let sql = """
            SELECT id, chat_id, chat_name, window_label, range_start, range_end, msg_count, markdown, digest_json, created_at
            FROM summaries
            ORDER BY created_at DESC
            """
            try? db.query(sql) { s in
                guard let id = SQLDB.text(s, 0),
                      let chatID = SQLDB.text(s, 1),
                      let chatName = SQLDB.text(s, 2),
                      let windowLabel = SQLDB.text(s, 3),
                      let markdown = SQLDB.text(s, 7) else { return }
                let digest: SummaryDigest?
                if let dj = SQLDB.text(s, 8), !dj.isEmpty {
                    digest = try? JSONDecoder().decode(SummaryDigest.self, from: Data(dj.utf8))
                } else {
                    digest = nil
                }
                out.append(SummaryRecord(
                    id: id,
                    chatID: chatID,
                    chatName: chatName,
                    windowLabel: windowLabel,
                    rangeStart: SQLDB.double(s, 4).map { Date(timeIntervalSince1970: $0) },
                    rangeEnd: SQLDB.double(s, 5).map { Date(timeIntervalSince1970: $0) },
                    msgCount: SQLDB.int(s, 6) ?? 0,
                    markdown: markdown,
                    digest: digest,
                    createdAt: Date(timeIntervalSince1970: SQLDB.double(s, 9) ?? 0)
                ))
            }
            return out
        }
    }

    func insertSummary(_ record: SummaryRecord) throws {
        try lock.withLock {
            let db = try openDB()
            let digestJSON = record.digest.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
            try db.query("""
            INSERT INTO summaries (id, chat_id, chat_name, window_label, range_start, range_end, msg_count, markdown, digest_json, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, bind: [
                record.id, record.chatID, record.chatName, record.windowLabel,
                record.rangeStart?.timeIntervalSince1970,
                record.rangeEnd?.timeIntervalSince1970,
                record.msgCount,
                record.markdown,
                digestJSON,
                record.createdAt.timeIntervalSince1970
            ]) { _ in }
        }
    }

    func deleteSummary(id: String) throws {
        try lock.withLock {
            let db = try openDB()
            try db.query("DELETE FROM summaries WHERE id=?", bind: [id]) { _ in }
        }
    }

    // MARK: - Maintenance & Storage Telemetry

    struct StorageBreakdown {
        let dbBytes: Int64
        let cachedMessagesCount: Int
        let ocrCount: Int
        let summariesCount: Int
        let inspirationsCount: Int
        let todosCount: Int
    }

    func storageBreakdown() -> StorageBreakdown {
        let mainSize = ((try? FileManager.default.attributesOfItem(atPath: dbURL.path))?[.size] as? Int64) ?? 0
        let walSize = ((try? FileManager.default.attributesOfItem(atPath: dbURL.path + "-wal"))?[.size] as? Int64) ?? 0
        return lock.withLock {
            guard let db = try? openDB() else {
                return StorageBreakdown(dbBytes: mainSize + walSize, cachedMessagesCount: 0, ocrCount: 0, summariesCount: 0, inspirationsCount: 0, todosCount: 0)
            }
            func count(_ table: String) -> Int {
                var c = 0
                try? db.query("SELECT COUNT(*) FROM \(table)") { s in c = SQLDB.int(s, 0) ?? 0 }
                return c
            }
            return StorageBreakdown(
                dbBytes: mainSize + walSize,
                cachedMessagesCount: count("cached_messages"),
                ocrCount: count("ocr_cache"),
                summariesCount: count("summaries"),
                inspirationsCount: count("inspirations"),
                todosCount: count("todos")
            )
        }
    }

    func updateChatDisplayNameEverywhere(chatID: String, displayName: String) {
        lock.withLock {
            guard let db = try? openDB() else { return }
            try? db.query("UPDATE todos SET chat_name=? WHERE chat_id=?", bind: [displayName, chatID]) { _ in }
            try? db.query("UPDATE inspirations SET chat_name=? WHERE chat_id=?", bind: [displayName, chatID]) { _ in }
            try? db.query("UPDATE summaries SET chat_name=? WHERE chat_id=?", bind: [displayName, chatID]) { _ in }
        }
    }

    // MARK: - Attachment & Link Content Cache (PDF / Word / Excel / Web Links)

    func attachmentText(forKey key: String) -> String? {
        lock.withLock {
            guard let db = try? openDB() else { return nil }
            var found: String?
            try? db.query("SELECT content FROM attachment_cache WHERE cache_key=? LIMIT 1", bind: [key]) { s in
                found = SQLDB.text(s, 0)
            }
            return found
        }
    }

    func saveAttachmentText(key: String, kind: String, title: String, content: String) {
        lock.withLock {
            guard let db = try? openDB() else { return }
            try? db.query("""
            INSERT INTO attachment_cache (cache_key, kind, title, content, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(cache_key) DO UPDATE SET
                kind=excluded.kind,
                title=excluded.title,
                content=excluded.content,
                updated_at=excluded.updated_at
            """, bind: [key, kind, title, content, Date().timeIntervalSince1970]) { _ in }
        }
    }

    func attachmentMap(prefix: String) -> [String: String] {
        lock.withLock {
            guard let db = try? openDB() else { return [:] }
            var out: [String: String] = [:]
            try? db.query("SELECT cache_key, content FROM attachment_cache WHERE cache_key LIKE ?", bind: ["\(prefix)%"]) { s in
                if let k = SQLDB.text(s, 0), let v = SQLDB.text(s, 1), !v.isEmpty {
                    out[k] = v
                }
            }
            return out
        }
    }

    func clearCachedMessagesOnly() throws {
        try lock.withLock {
            let db = try openDB()
            try db.execute("DELETE FROM cached_messages; DELETE FROM ocr_cache; DELETE FROM attachment_cache;")
        }
    }

    // MARK: - Persisted Q&A Sessions

    func listQASessions() -> [PersistedQASession] {
        lock.withLock {
            guard let db = try? openDB() else { return [] }
            var out: [PersistedQASession] = []
            let sql = """
            SELECT id, title, scope_kind, chat_id, chat_name, messages_json, updated_at
            FROM qa_sessions
            ORDER BY updated_at DESC
            LIMIT 40
            """
            try? db.query(sql) { s in
                guard let id = SQLDB.text(s, 0),
                      let title = SQLDB.text(s, 1),
                      let scopeKind = SQLDB.text(s, 2) else { return }
                let raw = SQLDB.text(s, 5) ?? "[]"
                let msgs = (try? JSONDecoder().decode([PersistedQAMessage].self, from: Data(raw.utf8))) ?? []
                out.append(PersistedQASession(
                    id: id,
                    title: title,
                    scopeKind: scopeKind,
                    chatID: SQLDB.text(s, 3),
                    chatName: SQLDB.text(s, 4),
                    messages: msgs,
                    updatedAt: Date(timeIntervalSince1970: SQLDB.double(s, 6) ?? 0)
                ))
            }
            return out
        }
    }

    func upsertQASession(_ session: PersistedQASession) {
        lock.withLock {
            guard let db = try? openDB() else { return }
            let encoded = (try? JSONEncoder().encode(session.messages)) ?? Data("[]".utf8)
            let json = String(decoding: encoded, as: UTF8.self)
            try? db.query("""
            INSERT INTO qa_sessions (id, title, scope_kind, chat_id, chat_name, messages_json, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title=excluded.title,
                scope_kind=excluded.scope_kind,
                chat_id=excluded.chat_id,
                chat_name=excluded.chat_name,
                messages_json=excluded.messages_json,
                updated_at=excluded.updated_at
            """, bind: [
                session.id, session.title, session.scopeKind,
                session.chatID, session.chatName, json,
                session.updatedAt.timeIntervalSince1970
            ]) { _ in }
        }
    }

    func deleteQASession(id: String) {
        lock.withLock {
            guard let db = try? openDB() else { return }
            try? db.query("DELETE FROM qa_sessions WHERE id=?", bind: [id]) { _ in }
        }
    }

    func clearAnalysisData(includeWatermarks: Bool = true) throws {
        try lock.withLock {
            let db = try openDB()
            try db.execute("DELETE FROM todos; DELETE FROM inspirations; DELETE FROM summaries;")
            if includeWatermarks {
                try db.execute("DELETE FROM watermarks;")
            }
        }
    }
}
