import Foundation
import WeChatData
import CryptoKit
import SQLite3

struct ChatItem: Identifiable, Hashable, Sendable {
    let id: String              // = "<dbFile>#<tableName>"
    let userName: String?
    var name: String            // Custom name if set, else resolved name
    let resolvedName: String    // Name from WeChat DB
    let isGroup: Bool
    let isOpenIM: Bool
    var category: ChatCategory
    let tags: [String]          // WeChat native contact tags
    let tableName: String
    let dbFile: String
    let messageCount: Int
    let lastMessageTime: Date?
    let memberNames: [String: String]
    var watched: Bool           // ★ 重点关注
    var pinned: Bool
    var hidden: Bool
    var customGroup: String?    // User custom session folder/group
    var customPrompt: String?   // Per-chat custom analysis prompt
    var reportMode: String?     // Per-chat report mode override (full/concise)
    var modelProfileID: String? // Per-chat LLM profile override
    let hasNewSinceLastRun: Bool
    let cachedMessageCount: Int

    var isCustomNamed: Bool { name != resolvedName }
    var isUnrecognized: Bool { !isCustomNamed && category == .unrecognized }
    var hasCustomAnalysisConfig: Bool {
        (customPrompt?.isEmpty == false) || (reportMode?.isEmpty == false) || (modelProfileID?.isEmpty == false)
    }

    var chatMD5: String {
        tableName.hasPrefix("Chat_") ? String(tableName.dropFirst(5)).lowercased() : tableName.lowercased()
    }
}

typealias Msg = WeChatData.Msg

struct Contact {
    let userName: String
    let name: String
    let isGroup: Bool
    let isOpenIM: Bool
    let tags: [String]
    let memberUserNames: [String]
    let memberDisplayNames: [String: String]
    let headImgURL: String?
}

struct ContactLoadResult {
    let byMD5: [String: Contact]
    let warning: String?
}

enum ChatRepo {
    static func md5Hex(_ s: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(s.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static let builtinNames: [String: String] = [
        "filehelper": "文件传输助手",
        "weixin": "微信团队",
        "notifymessage": "服务通知",
        "qqmail": "QQ邮箱提醒",
        "fmessage": "朋友推荐消息",
        "qmessage": "QQ离线消息",
        "floatbottle": "漂流瓶",
        "medianote": "语音记事本",
        "newsapp": "腾讯新闻",
        "mphelper": "公众平台安全助手",
        "brandsessionholder": "订阅号消息",
        "brandservicesessionholder": "服务号消息",
        "officialaccounts": "公众号",
        "appbrandcustomerservicemsg": "小程序客服消息",
        "opencustomerservicemsg": "微信客服"
    ]

    // MARK: - Contacts (Friend + OpenIMContact + Tags + ChatRoom + Builtins)

    static func loadContacts() -> ContactLoadResult {
        var builtinMap: [String: Contact] = [:]
        for (uid, display) in builtinNames {
            builtinMap[md5Hex(uid)] = Contact(
                userName: uid,
                name: display,
                isGroup: false,
                isOpenIM: false,
                tags: [],
                memberUserNames: [],
                memberDisplayNames: [:],
                headImgURL: nil
            )
        }

        let contactPath = Snapshot.dir.appendingPathComponent("WCDB_Contact.sqlite").path
        guard FileManager.default.fileExists(atPath: contactPath) else {
            return ContactLoadResult(byMD5: builtinMap, warning: "找不到 WCDB_Contact.sqlite")
        }

        do {
            let db = try SQLDB(path: contactPath)
            let tables = Set(try db.tableNames())
            guard tables.contains("Friend") else {
                return ContactLoadResult(byMD5: builtinMap, warning: "WCDB_Contact.sqlite 里没有 Friend 表（现有表：\(tables.sorted().joined(separator: ", "))）")
            }

            let tagsByUser = loadContactTags(db: db, tables: tables)

            let friendCols = Set(try db.columnNames(table: "Friend"))
            let hasRemark = friendCols.contains("dbContactRemark")
            let hasRoom = friendCols.contains("dbContactChatRoom")
            let hasEncode = friendCols.contains("encodeUserName")
            let hasPrimHash = friendCols.contains("primHashUserName")
            let hasOpenIMApp = friendCols.contains("openIMAppid")
            let hasHeadImage = friendCols.contains("dbContactHeadImage")

            var selectCols = ["userName"]
            if hasRemark { selectCols.append("dbContactRemark") }
            if hasRoom { selectCols.append("dbContactChatRoom") }
            if hasEncode { selectCols.append("encodeUserName") }
            if hasPrimHash { selectCols.append("primHashUserName") }
            if hasOpenIMApp { selectCols.append("openIMAppid") }
            if hasHeadImage { selectCols.append("dbContactHeadImage") }

            struct RawEntry {
                let userName: String
                let encodeUserName: String?
                let primHash: String?
                let explicitName: String?
                let isGroup: Bool
                let isOpenIM: Bool
                let tags: [String]
                let room: ParsedChatRoom
                let headImgURL: String?
            }

            var rawEntries: [RawEntry] = []
            try db.query("SELECT \(selectCols.joined(separator: ", ")) FROM Friend") { s in
                guard let u = SQLDB.text(s, 0), !u.isEmpty else { return }
                var colIdx: Int32 = 1
                let remarkData = hasRemark ? SQLDB.data(s, colIdx) : nil
                if hasRemark { colIdx += 1 }
                let roomData = hasRoom ? SQLDB.data(s, colIdx) : nil
                if hasRoom { colIdx += 1 }
                let enc = hasEncode ? SQLDB.text(s, colIdx) : nil
                if hasEncode { colIdx += 1 }
                let prim = hasPrimHash ? SQLDB.text(s, colIdx) : nil
                if hasPrimHash { colIdx += 1 }
                let openIMApp = hasOpenIMApp ? SQLDB.text(s, colIdx) : nil
                if hasOpenIMApp { colIdx += 1 }
                let headData = hasHeadImage ? SQLDB.data(s, colIdx) : nil

                let parsedRemark = WeChatContactParser.parseRemark(remarkData)
                let parsedRoom = WeChatContactParser.parseChatRoom(roomData)
                let parsedHeadURL = WeChatContactParser.parseHeadImageURL(headData)
                let isGroup = u.hasSuffix("@chatroom") || !parsedRoom.memberUserNames.isEmpty
                let isOpenIM = u.hasSuffix("@openim") || (openIMApp?.isEmpty == false)
                let tags = tagsByUser[u] ?? []

                rawEntries.append(RawEntry(
                    userName: u,
                    encodeUserName: enc,
                    primHash: prim,
                    explicitName: parsedRemark.bestDisplayName ?? builtinNames[u],
                    isGroup: isGroup,
                    isOpenIM: isOpenIM,
                    tags: tags,
                    room: parsedRoom,
                    headImgURL: parsedHeadURL
                ))
            }

            if tables.contains("OpenIMContact") {
                let openEntries = loadOpenIMContacts(db: db, tagsByUser: tagsByUser)
                for e in openEntries {
                    rawEntries.append(RawEntry(
                        userName: e.userName,
                        encodeUserName: e.encodeUserName,
                        primHash: nil,
                        explicitName: e.name,
                        isGroup: e.userName.hasSuffix("@chatroom"),
                        isOpenIM: true,
                        tags: e.tags,
                        room: ParsedChatRoom(memberUserNames: [], memberDisplayNames: [:]),
                        headImgURL: nil
                    ))
                }
            }

            var basicNameByUser: [String: String] = [:]
            for e in rawEntries {
                if let name = e.explicitName, !name.isEmpty {
                    basicNameByUser[e.userName] = name
                }
            }

            var map = builtinMap
            for e in rawEntries {
                let finalName: String
                if let explicit = e.explicitName, !explicit.isEmpty {
                    finalName = explicit
                } else if e.isGroup, !e.room.memberUserNames.isEmpty {
                    let previews = e.room.memberUserNames.prefix(3).map { memberID in
                        e.room.memberDisplayNames[memberID] ?? basicNameByUser[memberID] ?? memberID
                    }
                    let suffix = e.room.memberUserNames.count > 3 ? " 等\(e.room.memberUserNames.count)人" : ""
                    finalName = previews.joined(separator: "、") + suffix
                } else {
                    finalName = builtinNames[e.userName] ?? e.userName
                }

                let contact = Contact(
                    userName: e.userName,
                    name: finalName,
                    isGroup: e.isGroup,
                    isOpenIM: e.isOpenIM,
                    tags: e.tags,
                    memberUserNames: e.room.memberUserNames,
                    memberDisplayNames: e.room.memberDisplayNames,
                    headImgURL: e.headImgURL
                )

                let md5 = md5Hex(e.userName)
                if map[md5] == nil || (!e.isOpenIM && map[md5]?.name == map[md5]?.userName) {
                    map[md5] = contact
                }
                if let enc = e.encodeUserName, !enc.isEmpty, enc != e.userName {
                    let encMD5 = md5Hex(enc)
                    if map[encMD5] == nil { map[encMD5] = contact }
                }
                if let prim = e.primHash?.lowercased(), prim.count == 32,
                   prim.allSatisfy({ $0.isHexDigit }), map[prim] == nil {
                    map[prim] = contact
                }
            }

            return ContactLoadResult(byMD5: map, warning: nil)
        } catch {
            return ContactLoadResult(byMD5: builtinMap, warning: "读取联系人失败：\(error.localizedDescription)")
        }
    }

    private static func loadContactTags(db: SQLDB, tables: Set<String>) -> [String: [String]] {
        guard tables.contains("ContactTagTable"), tables.contains("ContactTagRelationTable") else {
            return [:]
        }
        guard let tagCols = try? db.columnNames(table: "ContactTagTable"),
              let relCols = try? db.columnNames(table: "ContactTagRelationTable") else {
            return [:]
        }
        guard let tagIDCol = tagCols.first(where: { $0.lowercased().contains("id") }),
              let tagNameCol = tagCols.first(where: { $0.lowercased().contains("name") }),
              let relUserCol = relCols.first(where: { $0.lowercased().contains("user") }),
              let relTagCol = relCols.first(where: { $0.lowercased().contains("tag") || $0.lowercased().contains("id") }) else {
            return [:]
        }

        var tagNameByID: [String: String] = [:]
        try? db.query("SELECT \"\(tagIDCol)\", \"\(tagNameCol)\" FROM ContactTagTable") { s in
            let idStr: String?
            if SQLDB.columnType(s, 0) == SQLITE_INTEGER, let n = SQLDB.int64(s, 0) {
                idStr = String(n)
            } else {
                idStr = SQLDB.text(s, 0)
            }
            if let idStr, let name = SQLDB.text(s, 1)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                tagNameByID[idStr] = name
            }
        }
        guard !tagNameByID.isEmpty else { return [:] }

        var out: [String: [String]] = [:]
        try? db.query("SELECT \"\(relUserCol)\", \"\(relTagCol)\" FROM ContactTagRelationTable") { s in
            guard let user = SQLDB.text(s, 0), !user.isEmpty else { return }
            let idStr: String?
            if SQLDB.columnType(s, 1) == SQLITE_INTEGER, let n = SQLDB.int64(s, 1) {
                idStr = String(n)
            } else {
                idStr = SQLDB.text(s, 1)
            }
            if let idStr, let tagName = tagNameByID[idStr] {
                var arr = out[user] ?? []
                if !arr.contains(tagName) { arr.append(tagName) }
                out[user] = arr
            }
        }
        return out
    }

    private struct RawOpenIMEntry {
        let userName: String
        let encodeUserName: String?
        let name: String?
        let tags: [String]
    }

    private static func loadOpenIMContacts(db: SQLDB, tagsByUser: [String: [String]]) -> [RawOpenIMEntry] {
        guard let cols = try? db.columnNames(table: "OpenIMContact"), !cols.isEmpty else { return [] }
        let colSet = Set(cols)
        guard let userCol = cols.first(where: { $0.caseInsensitiveCompare("userName") == .orderedSame })
                ?? cols.first(where: { $0.lowercased().contains("username") }) else { return [] }

        let remarkBlobCol = colSet.contains("dbContactRemark") ? "dbContactRemark" : nil
        let nickCol = cols.first(where: { ["nickName", "nickname", "m_nsNickName"].contains($0) })
        let remarkTextCol = cols.first(where: { ["remark", "m_nsRemark"].contains($0) })
        let encCol = colSet.contains("encodeUserName") ? "encodeUserName" : nil

        var select = ["\"\(userCol)\""]
        if let c = remarkBlobCol { select.append("\"\(c)\"") }
        if let c = nickCol { select.append("\"\(c)\"") }
        if let c = remarkTextCol { select.append("\"\(c)\"") }
        if let c = encCol { select.append("\"\(c)\"") }

        var out: [RawOpenIMEntry] = []
        try? db.query("SELECT \(select.joined(separator: ", ")) FROM OpenIMContact") { s in
            guard let u = SQLDB.text(s, 0), !u.isEmpty else { return }
            var idx: Int32 = 1
            var bestName: String?
            if remarkBlobCol != nil {
                bestName = WeChatContactParser.parseRemark(SQLDB.data(s, idx)).bestDisplayName
                idx += 1
            }
            if nickCol != nil {
                let nick = SQLDB.text(s, idx)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if bestName == nil, let nick, !nick.isEmpty { bestName = nick }
                idx += 1
            }
            if remarkTextCol != nil {
                let rem = SQLDB.text(s, idx)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let rem, !rem.isEmpty { bestName = rem }
                idx += 1
            }
            let enc = encCol != nil ? SQLDB.text(s, idx) : nil
            out.append(RawOpenIMEntry(userName: u, encodeUserName: enc, name: bestName, tags: tagsByUser[u] ?? []))
        }
        return out
    }

    // MARK: - Chat List (Live Snapshot + Tier-1 Persistent Index)

    static func listChats() throws -> (chats: [ChatItem], warning: String?) {
        let accountKey = Snapshot.currentAccountKey

        if !Snapshot.exists {
            let cached = LocalStore.shared.loadCachedChats(accountID: accountKey)
            if !cached.isEmpty {
                return (cached, nil)
            }
            throw AppError.noSnapshot
        }

        let files = try Snapshot.messageFiles()
        guard !files.isEmpty else {
            throw AppError.db("没找到 message_*.sqlite，确认导入时也选中了这些文件")
        }

        let contactResult = loadContacts()
        let contacts = contactResult.byMD5
        let metaMap = LocalStore.shared.allChatMeta()
        let watermarks = LocalStore.shared.maxWatermarksByChat()
        let cachedCounts = LocalStore.shared.cachedMessageCounts(accountID: accountKey)

        var out: [ChatItem] = []
        for file in files {
            let db = try SQLDB(path: Snapshot.dir.appendingPathComponent(file).path)
            let tables = try db.tableNames(like: "Chat_%")
            for t in tables {
                if t.hasPrefix("ChatExt") { continue }
                let md5 = String(t.dropFirst(5)).lowercased()
                let quoted = t.replacingOccurrences(of: "\"", with: "\"\"")

                var count = 0
                var maxRaw: Int64 = 0
                try db.query("SELECT COUNT(*), COALESCE(MAX(CreateTime), 0) FROM \"\(quoted)\"") { s in
                    count = SQLDB.int(s, 0) ?? 0
                    maxRaw = SQLDB.int64(s, 1) ?? 0
                }
                guard count > 0 else { continue }
                let maxSec = maxRaw > 100_000_000_000 ? maxRaw / 1000 : maxRaw

                let c = contacts[md5]
                var isGroup = c?.isGroup ?? false
                var inferredXMLSource: String?

                if c == nil {
                    var looksLikeGroup = false
                    try? db.query("""
                    SELECT 1 FROM "\(quoted)" WHERE Type=1 AND Des=1 AND typeof(Message)='text' AND Message LIKE '%:\n%' LIMIT 1
                    """) { _ in looksLikeGroup = true }
                    isGroup = looksLikeGroup

                    if !isGroup {
                        inferredXMLSource = peekAppMsgSourceName(db: db, quotedTable: quoted)
                    }
                }

                let chatID = "\(file)#\(t)"
                let meta = metaMap[chatID]
                let resolvedName: String
                if let cname = c?.name, !cname.isEmpty {
                    resolvedName = cname
                } else if let src = inferredXMLSource, !src.isEmpty {
                    resolvedName = src
                } else {
                    resolvedName = isGroup ? "未识别群聊 \(md5.prefix(8))" : "未识别会话 \(md5.prefix(8))"
                }
                let displayName = (meta?.customName?.isEmpty == false) ? meta!.customName! : resolvedName

                let category: ChatCategory
                if let customCat = meta?.customCategory, let parsed = ChatCategory(rawValue: customCat) {
                    category = parsed
                } else if c == nil && inferredXMLSource != nil {
                    category = .official
                } else {
                    category = inferCategory(contact: c, resolvedName: resolvedName, isGroup: isGroup)
                }

                let lastTime = maxSec > 0 ? Date(timeIntervalSince1970: TimeInterval(maxSec)) : nil
                let hasNew: Bool
                if let wm = watermarks[chatID] {
                    hasNew = maxSec > wm
                } else {
                    hasNew = true
                }

                out.append(ChatItem(
                    id: chatID,
                    userName: c?.userName,
                    name: displayName,
                    resolvedName: resolvedName,
                    isGroup: isGroup,
                    isOpenIM: c?.isOpenIM ?? false,
                    category: category,
                    tags: c?.tags ?? [],
                    tableName: t,
                    dbFile: file,
                    messageCount: count,
                    lastMessageTime: lastTime,
                    memberNames: c?.memberDisplayNames ?? [:],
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
        }

        let sorted = sortChats(out)
        LocalStore.shared.saveCachedChats(sorted, accountID: accountKey)

        // Lightweight background cache warm-up for watched chats (capped at latest 400 messages per chat)
        let watchedChats = sorted.filter(\.watched)
        if !watchedChats.isEmpty {
            for wc in watchedChats.prefix(15) {
                if let msgs = try? readLiveMessages(for: wc, since: nil, until: nil, afterTime: nil, afterLocalID: nil, limitLatest: 400, forLLM: false) {
                    LocalStore.shared.cacheMessages(msgs, accountID: accountKey, chatID: wc.id)
                }
            }
        }

        return (sorted, contactResult.warning)
    }

    static func sortChats(_ items: [ChatItem]) -> [ChatItem] {
        items.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned && !b.pinned }
            if a.watched != b.watched { return a.watched && !b.watched }
            let ta = a.lastMessageTime?.timeIntervalSince1970 ?? 0
            let tb = b.lastMessageTime?.timeIntervalSince1970 ?? 0
            if ta != tb { return ta > tb }
            return a.messageCount > b.messageCount
        }
    }

    private static func peekAppMsgSourceName(db: SQLDB, quotedTable: String) -> String? {
        var found: String?
        try? db.query("""
        SELECT Message FROM "\(quotedTable)"
        WHERE Type=49 AND typeof(Message)='text'
        ORDER BY CreateTime DESC LIMIT 3
        """) { s in
            guard found == nil, let xml = SQLDB.text(s, 0) else { return }
            if let r1 = xml.range(of: "<sourcedisplayname>"),
               let r2 = xml.range(of: "</sourcedisplayname>", range: r1.upperBound..<xml.endIndex) {
                let raw = xml[r1.upperBound..<r2.lowerBound]
                    .replacingOccurrences(of: "<![CDATA[", with: "")
                    .replacingOccurrences(of: "]]>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty && raw.count <= 32 { found = raw }
            }
        }
        return found
    }

    private static func inferCategory(contact: Contact?, resolvedName: String, isGroup: Bool) -> ChatCategory {
        guard let contact else { return .unrecognized }
        if contact.isOpenIM { return .openIM }
        let u = contact.userName
        if u.hasPrefix("gh_") || builtinNames[u] != nil {
            return .official
        }
        let workKeywords = ["工作", "同事", "项目", "客户", "研发", "产品", "团队", "公司", "需求", "周报", "运营", "测试"]
        if contact.tags.contains(where: { tag in workKeywords.contains { tag.contains($0) } }) {
            return .work
        }
        if workKeywords.contains(where: { resolvedName.contains($0) }) {
            return .work
        }
        return isGroup ? .group : .direct
    }

    /// Returns a dictionary mapping lowercase chat MD5 -> WeChat head image URL (from `WCDB_Contact.sqlite`).
    static func headImageURLsByMD5() -> [String: String] {
        guard Snapshot.exists else { return [:] }
        let contacts = loadContacts().byMD5
        var out: [String: String] = [:]
        for (md5, contact) in contacts {
            if let url = contact.headImgURL, !url.isEmpty {
                out[md5.lowercased()] = url
            }
        }
        return out
    }

    // MARK: - Local Document Enrichment (Type == 49, OpenData PDF / Word / Excel / PPT / TXT)

    @discardableResult
    static func enrichDocuments(for chat: ChatItem,
                                since: Date? = nil,
                                until: Date? = nil,
                                afterTime: Int64? = nil,
                                maxFiles: Int = 8) -> Int {
        guard Snapshot.exists else { return 0 }
        let dbPath = Snapshot.dir.appendingPathComponent(chat.dbFile).path
        guard let db = try? SQLDB(path: dbPath),
              let cols = try? Set(db.columnNames(table: chat.tableName)),
              cols.contains("MesLocalID") else { return 0 }

        let quoted = chat.tableName.replacingOccurrences(of: "\"", with: "\"\"")
        let usesMs = tableUsesMilliseconds(db: db, quotedTable: quoted)
        let mult: Int64 = usesMs ? 1000 : 1

        var clauses = ["Type=49"]
        var bind: [Any?] = []
        if let since {
            clauses.append("CreateTime >= ?")
            bind.append(Int64(since.timeIntervalSince1970) * mult)
        }
        if let until {
            clauses.append("CreateTime <= ?")
            bind.append(Int64(until.timeIntervalSince1970) * mult)
        }
        if let afterTime, afterTime > 0 {
            clauses.append("CreateTime >= ?")
            bind.append(afterTime * mult)
        }

        let existingMap = LocalStore.shared.attachmentMap(prefix: "file:\(chat.id):")
        var candidateIDs: [Int64] = []
        let sql = """
        SELECT MesLocalID FROM "\(quoted)"
        WHERE \(clauses.joined(separator: " AND "))
        ORDER BY CreateTime DESC LIMIT \(maxFiles * 4)
        """
        try? db.query(sql, bind: bind) { s in
            if let lid = SQLDB.int64(s, 0), existingMap["file:\(chat.id):\(lid)"] == nil {
                candidateIDs.append(lid)
            }
        }
        guard !candidateIDs.isEmpty else { return 0 }

        let files = WeChatAccess.readChatDocumentFiles(chatMD5: chat.chatMD5, localIDs: candidateIDs)
        guard !files.isEmpty else { return 0 }

        var extractedCount = 0
        for file in files.prefix(maxFiles) {
            let key = "file:\(chat.id):\(file.localID)"
            if let text = DocumentExtractor.extractText(data: file.data, ext: file.ext, maxChars: 1400), !text.isEmpty {
                LocalStore.shared.saveAttachmentText(key: key, kind: file.ext, title: file.fileName, content: text)
                extractedCount += 1
            } else {
                // Record empty marker so we don't re-parse unreadable files on every run
                LocalStore.shared.saveAttachmentText(key: key, kind: file.ext, title: file.fileName, content: "")
            }
        }
        return extractedCount
    }

    // MARK: - Image OCR Enrichment (Type == 3)

    @discardableResult
    static func enrichImagesWithOCR(for chat: ChatItem,
                                    since: Date? = nil,
                                    until: Date? = nil,
                                    afterTime: Int64? = nil,
                                    maxImages: Int = 24) -> Int {
        guard Snapshot.exists else { return 0 }
        let dbPath = Snapshot.dir.appendingPathComponent(chat.dbFile).path
        guard let db = try? SQLDB(path: dbPath),
              let cols = try? Set(db.columnNames(table: chat.tableName)),
              cols.contains("MesLocalID") else { return 0 }

        let existingOCR = LocalStore.shared.ocrMap(for: chat.id)
        let quoted = chat.tableName.replacingOccurrences(of: "\"", with: "\"\"")
        let usesMs = tableUsesMilliseconds(db: db, quotedTable: quoted)
        let mult: Int64 = usesMs ? 1000 : 1

        var clauses = ["Type=3"]
        var bind: [Any?] = []
        if let since {
            clauses.append("CreateTime >= ?")
            bind.append(Int64(since.timeIntervalSince1970) * mult)
        }
        if let until {
            clauses.append("CreateTime <= ?")
            bind.append(Int64(until.timeIntervalSince1970) * mult)
        }
        if let afterTime, afterTime > 0 {
            clauses.append("CreateTime >= ?")
            bind.append(afterTime * mult)
        }

        var candidateIDs: [Int64] = []
        let sql = """
        SELECT MesLocalID FROM "\(quoted)"
        WHERE \(clauses.joined(separator: " AND "))
        ORDER BY CreateTime DESC LIMIT \(maxImages)
        """
        try? db.query(sql, bind: bind) { s in
            if let lid = SQLDB.int64(s, 0), existingOCR[lid] == nil {
                candidateIDs.append(lid)
            }
        }
        guard !candidateIDs.isEmpty else { return 0 }

        let rawImages = WeChatAccess.readChatImages(chatMD5: chat.chatMD5, localIDs: candidateIDs)
        guard !rawImages.isEmpty else { return 0 }

        var newEntries: [Int64: String] = [:]
        var recognizedWithText = 0
        for (lid, imgData) in rawImages {
            if let text = ImageOCR.recognizeText(from: imgData) {
                newEntries[lid] = text
                if !text.isEmpty { recognizedWithText += 1 }
            }
        }
        LocalStore.shared.saveOCR(chatID: chat.id, entries: newEntries)
        return recognizedWithText
    }

    private static func tableUsesMilliseconds(db: SQLDB, quotedTable: String) -> Bool {
        var sample: Int64 = 0
        try? db.query("SELECT CreateTime FROM \"\(quotedTable)\" LIMIT 1") { s in
            sample = SQLDB.int64(s, 0) ?? 0
        }
        return sample > 100_000_000_000
    }

    // MARK: - Messages (Index-Friendly + >30d / Date Range + Limit + Cache Fallback)

    static func messages(for chat: ChatItem,
                         since: Date? = nil,
                         until: Date? = nil,
                         afterTime: Int64? = nil,
                         afterLocalID: Int64? = nil,
                         limitLatest: Int? = nil,
                         forLLM: Bool = false,
                         cacheLoaded: Bool = true) throws -> [Msg] {
        let accountKey = Snapshot.currentAccountKey

        if !Snapshot.exists {
            try? Snapshot.ensureAvailable()
        }

        if Snapshot.exists {
            let full = try readLiveMessages(
                for: chat,
                since: since,
                until: until,
                afterTime: afterTime,
                afterLocalID: afterLocalID,
                limitLatest: limitLatest,
                forLLM: false
            )
            if cacheLoaded || chat.watched {
                LocalStore.shared.cacheMessages(full, accountID: accountKey, chatID: chat.id)
            }
            if !forLLM { return full }
            let filtered = full.filter { !["[图片]", "[视频]", "[表情]"].contains($0.text) }
            return MessageCleaner.mergeConsecutive(filtered)
        }

        let cached = LocalStore.shared.loadCachedMessages(
            accountID: accountKey,
            chatID: chat.id,
            since: since,
            until: until,
            afterTime: afterTime,
            afterLocalID: afterLocalID,
            limitLatest: limitLatest
        )
        if cached.isEmpty {
            throw AppError.noSnapshot
        }
        if !forLLM { return cached }
        let filtered = cached.filter { !["[图片]", "[视频]", "[表情]"].contains($0.text) }
        return MessageCleaner.mergeConsecutive(filtered)
    }

    private static func readLiveMessages(for chat: ChatItem,
                                         since: Date?,
                                         until: Date?,
                                         afterTime: Int64?,
                                         afterLocalID: Int64?,
                                         limitLatest: Int?,
                                         forLLM: Bool) throws -> [Msg] {
        let contacts = loadContacts().byMD5
        let ocrMap = LocalStore.shared.ocrMap(for: chat.id)
        let fileMap = LocalStore.shared.attachmentMap(prefix: "file:\(chat.id):")
        let urlMap = forLLM ? LocalStore.shared.attachmentMap(prefix: "url:") : [:]
        let db = try SQLDB(path: Snapshot.dir.appendingPathComponent(chat.dbFile).path)
        let cols = Set(try db.columnNames(table: chat.tableName))
        let hasLocalID = cols.contains("MesLocalID")
        let hasCT = cols.contains("WCDB_CT_Message")

        let idExpr = hasLocalID ? "MesLocalID" : "rowid"
        let ctExpr = hasCT ? "WCDB_CT_Message" : "NULL"
        let quoted = chat.tableName.replacingOccurrences(of: "\"", with: "\"\"")
        let usesMs = tableUsesMilliseconds(db: db, quotedTable: quoted)
        let mult: Int64 = usesMs ? 1000 : 1

        var whereClauses: [String] = []
        var bind: [Any?] = []

        if let since {
            whereClauses.append("CreateTime >= ?")
            bind.append(Int64(since.timeIntervalSince1970) * mult)
        }
        if let until {
            whereClauses.append("CreateTime <= ?")
            bind.append(Int64(until.timeIntervalSince1970) * mult)
        }
        if let afterTime, afterTime > 0 {
            let lid = afterLocalID ?? 0
            let scaled = afterTime * mult
            whereClauses.append("(CreateTime > ? OR (CreateTime = ? AND \(idExpr) > ?))")
            bind.append(scaled)
            bind.append(scaled)
            bind.append(lid)
        }

        let whereSQL = whereClauses.isEmpty ? "" : "WHERE " + whereClauses.joined(separator: " AND ")
        let useDescLimit = (limitLatest ?? 0) > 0
        let orderSQL = useDescLimit
            ? "ORDER BY CreateTime DESC, \(idExpr) DESC LIMIT \(limitLatest!)"
            : "ORDER BY CreateTime ASC, \(idExpr) ASC"

        let sql = """
        SELECT CreateTime, \(idExpr), Type, Des, Message, \(ctExpr)
        FROM "\(quoted)"
        \(whereSQL)
        \(orderSQL)
        """

        var out: [Msg] = []
        try db.query(sql, bind: bind) { s in
            var t = SQLDB.int64(s, 0) ?? 0
            if t > 100_000_000_000 { t /= 1000 }
            let localID = SQLDB.int64(s, 1) ?? 0
            let type = SQLDB.int(s, 2) ?? 0
            let des = SQLDB.int(s, 3) ?? 0
            let isSelf = (des == 0)

            let ct = SQLDB.int(s, 5)
            let rawText: String
            if SQLDB.columnType(s, 4) == SQLITE_BLOB {
                rawText = MessageCleaner.decodePayload(text: nil, blob: SQLDB.data(s, 4), compressionType: ct)
            } else {
                rawText = SQLDB.text(s, 4) ?? ""
            }

            var sender = isSelf ? "我" : (chat.isGroup ? "群友" : chat.name)
            var payload = rawText

            if !isSelf, chat.isGroup, let r = rawText.range(of: ":\n") {
                let prefix = String(rawText[..<r.lowerBound])
                if !prefix.isEmpty, prefix.count <= 64, !prefix.contains(" "), !prefix.contains("<") {
                    sender = chat.memberNames[prefix] ?? contacts[md5Hex(prefix)]?.name ?? prefix
                    payload = String(rawText[r.upperBound...])
                }
            }

            if type == 3, let ocrText = ocrMap[localID], !ocrText.isEmpty {
                out.append(Msg(
                    localID: localID,
                    time: Date(timeIntervalSince1970: TimeInterval(t)),
                    sender: sender,
                    isSelf: isSelf,
                    text: "[图片文字: \(ocrText)]",
                    extractedURL: nil
                ))
                return
            }

            guard let cleaned = MessageCleaner.clean(type: type, content: payload, forLLM: forLLM) else {
                return
            }

            var finalBody = cleaned.body
            if type == 49, let docText = fileMap["file:\(chat.id):\(localID)"], !docText.isEmpty {
                let snippet = forLLM ? String(docText.prefix(1100)) : String(docText.prefix(320))
                finalBody += " 【文档正文摘录：\(snippet)】"
            } else if forLLM, let rawURL = cleaned.extractedURL {
                let cleanU = WebLinkExtractor.cleanURL(rawURL)
                if let webText = urlMap["url:\(cleanU)"], !webText.isEmpty {
                    finalBody += " 【网页正文摘录：\(String(webText.prefix(900)))】"
                }
            }

            out.append(Msg(
                localID: localID,
                time: Date(timeIntervalSince1970: TimeInterval(t)),
                sender: sender,
                isSelf: isSelf,
                text: finalBody,
                extractedURL: cleaned.extractedURL
            ))
        }
        if useDescLimit {
            out.reverse()
        }
        return forLLM ? MessageCleaner.mergeConsecutive(out) : out
    }

    // MARK: - Diagnostics

    static func diagnostics() -> String {
        var lines: [String] = []
        func section(_ title: String, _ body: () throws -> Void) {
            do { try body() } catch { lines.append("\(title): error — \(error.localizedDescription)") }
        }

        section("local cache") {
            lines.append("Tier-2 cached messages: \(LocalStore.shared.totalCachedMessageCount()) 条")
        }

        section("snapshot") {
            guard FileManager.default.fileExists(atPath: Snapshot.dir.path) else {
                lines.append("snapshot: 当前无临时副本（使用本地索引/缓存）")
                return
            }
            let files = try FileManager.default.contentsOfDirectory(atPath: Snapshot.dir.path).sorted()
            lines.append(files.isEmpty ? "snapshot: 目录为空" : "snapshot files: \(files.joined(separator: ", "))")
        }

        guard Snapshot.exists else { return lines.joined(separator: "\n") }

        section("WCDB_Contact.sqlite") {
            let db = try SQLDB(path: Snapshot.dir.appendingPathComponent("WCDB_Contact.sqlite").path)
            let tables = try db.tableNames()
            lines.append("tables: \(tables.joined(separator: ", "))")
            for t in ["Friend", "OpenIMContact", "ContactTagTable", "ContactTagRelationTable", "ChatRoomTopMsg"] where tables.contains(t) {
                let cols = try db.columnNames(table: t)
                var cnt: Int64 = 0
                try db.query("SELECT COUNT(*) FROM \"\(t)\"") { s in cnt = SQLDB.int64(s, 0) ?? 0 }
                lines.append("  \(t) (\(cnt) rows): \(cols.joined(separator: ", "))")
            }
        }

        section("Contact resolution stats") {
            let chats = try listChats().chats
            let unrecognized = chats.filter { $0.category == .unrecognized }.count
            let groups = chats.filter(\.isGroup).count
            let watched = chats.filter(\.watched).count
            lines.append("Total non-empty chats: \(chats.count) (groups=\(groups), watched=\(watched), unrecognized=\(unrecognized))")
        }

        return lines.joined(separator: "\n")
    }
}
