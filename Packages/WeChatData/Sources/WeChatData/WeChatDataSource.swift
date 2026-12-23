// SPDX-License-Identifier: GPL-3.0-only
//
//  WeChatDataSource.swift
//  WeChatData
//
//  `ChatDataSource` 实现：
//   - `LiveWeChatDataSource`：通过 ContainerAccessKit 的 scope 列远端目录、把 sqlite±wal±shm
//     复制到本 App 临时目录后只读打开（硬性约束 5：绝不原地打开微信正在使用的文件）。
//   - `SnapshotChatDataSource`：对已复制到本地的快照目录（手动导入 / 临时快照）直接读。
//
//  chatID 约定与旧版一致："<dbFile>#<tableName>"，如 "message_0.sqlite#Chat_<md5>"。
//

import Foundation
import SQLite3
import ContainerAccessKit

// MARK: - 快照复制

public enum WeChatSnapshot {

    /// 把 `account` 的数据库目录里需要的文件（含 -wal/-shm）复制到 `destination`（临时目录）。
    /// 返回复制的文件数。
    @discardableResult
    public static func copy(account: ChatAccount, access: any ContainerAccess, into destination: URL) async throws -> Int {
        let fm = FileManager.default
        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)

        if account.isImported {
            // 手动导入：目录已在本地，直接复制
            let src = URL(fileURLWithPath: account.dbDirPath, isDirectory: true)
            var n = 0
            for name in (try? fm.contentsOfDirectory(atPath: src.path)) ?? [] where WeChatDiscovery.wantedDatabaseFile(name) {
                let dst = destination.appendingPathComponent(name)
                if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
                try fm.copyItem(at: src.appendingPathComponent(name), to: dst)
                n += 1
            }
            return n
        }

        let scope = try await access.grantScope(forPath: account.containerPath)
        defer { Task { await scope.close() } }
        // dbDirPath 是绝对路径；相对 containerPath 取相对段
        let container = account.containerPath.hasSuffix("/") ? String(account.containerPath.dropLast()) : account.containerPath
        let relDir = account.dbDirPath.hasPrefix(container + "/")
            ? String(account.dbDirPath.dropFirst(container.count + 1))
            : account.dbDirPath
        let entries = try await scope.list(relDir)
        var n = 0
        for e in entries where !e.isDirectory && WeChatDiscovery.wantedDatabaseFile(e.name) {
            let rel = relDir + "/" + e.name
            let size = e.size
            var data = Data()
            var offset: UInt64 = 0
            let chunk: UInt64 = 4 * 1024 * 1024
            while offset < size {
                let piece = try await scope.read(rel, offset: offset, length: Int(min(chunk, size - offset)))
                if piece.isEmpty { break }
                data.append(piece)
                offset += UInt64(piece.count)
                if UInt64(piece.count) < chunk { break }
            }
            try data.write(to: destination.appendingPathComponent(e.name), options: .atomic)
            n += 1
        }
        // 优先复制 WCDB_Contact.sqlite，否则说明目录不对
        guard n > 0 else { throw WeChatDataError.noSnapshot }
        return n
    }

    /// 在数据库目录中枚举 message_*.sqlite 文件名（排序）。
    public static func messageFiles(in dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix("message_") && $0.hasSuffix(".sqlite") }
            .sorted()
    }
}

// MARK: - Live 数据源

public final class LiveWeChatDataSource: ChatDataSource, @unchecked Sendable {
    private let access: any ContainerAccess
    /// 复制出来的快照根目录（每个账号一个子目录）。初始化时由调用方给定（通常是 tmp）。
    private let snapshotRoot: URL

    public init(access: any ContainerAccess, snapshotRoot: URL) {
        self.access = access
        self.snapshotRoot = snapshotRoot
    }

    public func accounts() async throws -> [ChatAccount] {
        let containers = try await WeChatDiscovery.containerPaths(access: access)
        var result: [ChatAccount] = []
        for container in containers {
            guard await WeChatDiscovery.looksLikeWeChat(access: access, container: container) else { continue }
            let dirs = await WeChatDiscovery.databaseDirectories(access: access, container: container)
            for dir in dirs {
                let scope = try? await access.grantScope(forPath: container)
                guard let scope else { continue }
                defer { Task { await scope.close() } }
                let entries = await WeChatDiscovery.entries(scope, rel(container: container, dir: dir))
                let msgCount = entries.filter { $0.name.hasPrefix("message_") && $0.name.hasSuffix(".sqlite") }.count
                // 通过 scope 的 stat 取最新修改时间（ScopeEntry 无 mtime，用文件大小近似即可；时间取目录本身）
                let latest = Date(timeIntervalSince1970: 0)
                let parentPath = ((dir as NSString).lastPathComponent == "DB"
                                  ? (dir as NSString).deletingLastPathComponent : dir)
                let hash = (parentPath as NSString).lastPathComponent

                let account = ChatAccount(
                    id: "\(container)|\(dir)",
                    appName: "微信",
                    bundleID: "com.tencent.xin",
                    containerPath: container,
                    dbDirPath: dir,
                    accountHash: hash,
                    lastModified: latest == .distantPast ? Date(timeIntervalSince1970: 0) : latest,
                    messageFileCount: msgCount
                )
                result.append(account)
            }
        }
        return result
    }

    private func rel(container: String, dir: String) -> String {
        let c = container.hasSuffix("/") ? String(container.dropLast()) : container
        return dir.hasPrefix(c + "/") ? String(dir.dropFirst(c.count + 1)) : dir
    }

    /// 把账号数据库复制到本地快照目录，返回快照目录 URL。
    public func snapshot(account: ChatAccount) async throws -> URL {
        let safe = account.id.replacingOccurrences(of: "/", with: "_")
        let dest = snapshotRoot.appendingPathComponent("snap-\(abs(account.id.hashValue))-\(safe.hashValue)", isDirectory: true)
        try? FileManager.default.removeItem(at: dest)
        _ = try await WeChatSnapshot.copy(account: account, access: access, into: dest)
        return dest
    }

    public func contacts(account: ChatAccount) async throws -> [ChatContact] {
        guard let dir = try? await snapshot(account: account) else { throw WeChatDataError.noSnapshot }
        return try ReadOnlyReader(dir: dir).contacts()
    }

    public func messages(account: ChatAccount, chatID: String, since: Date?, until: Date?) async throws -> [ChatMessage] {
        guard let dir = try? await snapshot(account: account) else { throw WeChatDataError.noSnapshot }
        return try ReadOnlyReader(dir: dir).messages(chatID: chatID, since: since, until: until)
    }

    public func chatImages(account: ChatAccount, chatID: String, since: Date?, until: Date?) async throws -> [ChatImageRef] {
        guard let dir = try? await snapshot(account: account) else { throw WeChatDataError.noSnapshot }
        return try ReadOnlyReader(dir: dir).imageRefs(chatID: chatID, since: since, until: until)
    }
}

// MARK: - 本地快照数据源（手动导入 / 临时快照）

public final class SnapshotChatDataSource: ChatDataSource, @unchecked Sendable {
    private let dir: URL
    public init(directory: URL) { self.dir = directory }

    public func accounts() async throws -> [ChatAccount] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.appendingPathComponent("WCDB_Contact.sqlite").path) else {
            throw WeChatDataError.noSnapshot
        }
        let files = WeChatSnapshot.messageFiles(in: dir)
        let attrs = (try? fm.attributesOfItem(atPath: dir.appendingPathComponent("WCDB_Contact.sqlite").path)) ?? [:]
        return [ChatAccount(id: "imported|\(dir.path)", appName: "导入", bundleID: "", containerPath: dir.path,
                            dbDirPath: dir.path, accountHash: "imported",
                            lastModified: (attrs[.modificationDate] as? Date) ?? Date(),
                            messageFileCount: files.count, isImported: true)]
    }

    public func contacts(account: ChatAccount) async throws -> [ChatContact] {
        try ReadOnlyReader(dir: dir).contacts()
    }

    public func messages(account: ChatAccount, chatID: String, since: Date?, until: Date?) async throws -> [ChatMessage] {
        try ReadOnlyReader(dir: dir).messages(chatID: chatID, since: since, until: until)
    }

    public func chatImages(account: ChatAccount, chatID: String, since: Date?, until: Date?) async throws -> [ChatImageRef] {
        try ReadOnlyReader(dir: dir).imageRefs(chatID: chatID, since: since, until: until)
    }
}

// MARK: - 只读快照读取器（联系人与消息，纯 SQLite）

/// 对已复制到本地的微信数据库目录的只读读取。所有连接都是 SQLITE_OPEN_READONLY。
struct ReadOnlyReader: Sendable {
    let dir: URL

    init(dir: URL) { self.dir = dir }

    // 内置会话名（与 v1.0.4 相同）
    static let builtinNames: [String: String] = [
        "filehelper": "文件传输助手", "weixin": "微信团队", "notifymessage": "服务通知",
        "qqmail": "QQ邮箱提醒", "fmessage": "朋友推荐消息", "qmessage": "QQ离线消息",
        "floatbottle": "漂流瓶", "medianote": "语音记事本", "newsapp": "腾讯新闻",
        "mphelper": "公众平台安全助手", "brandsessionholder": "订阅号消息",
        "brandservicesessionholder": "服务号消息", "officialaccounts": "公众号",
        "appbrandcustomerservicemsg": "小程序客服消息", "opencustomerservicemsg": "微信客服",
    ]

    static func md5Hex(_ s: String) -> String {
        // 用 CryptoKit 前先做最小实现：MD5 通过 CommonCrypto 更方便（CryptoKit 无 MD5）
        return md5(s)
    }

    func contacts() throws -> [ChatContact] {
        var out: [ChatContact] = []
        out.reserveCapacity(256)
        let db = try SQLDB(path: dir.appendingPathComponent("WCDB_Contact.sqlite").path)
        let tables = Set(try db.tableNames())

        var tagsByUser: [String: [String]] = [:]
        if tables.contains("ContactTagTable"), tables.contains("ContactTagRelationTable"),
           let tc = try? db.columnNames(table: "ContactTagTable"),
           let rc = try? db.columnNames(table: "ContactTagRelationTable"),
           let idCol = tc.first(where: { $0.lowercased() == "tagid" || $0.lowercased().contains("id") }),
           let nameCol = tc.first(where: { $0.lowercased().contains("name") }),
           let uCol = rc.first(where: { $0.lowercased().contains("user") }),
           let tCol = rc.first(where: { $0.lowercased().contains("tag") || $0.lowercased().contains("id") }) {
            var names: [String: String] = [:]
            try? db.query("SELECT \"\(idCol)\", \"\(nameCol)\" FROM ContactTagTable") { s in
                let id = SQLDB.columnType(s, 0) == SQLITE_INTEGER ? String(SQLDB.int64(s, 0) ?? 0) : (SQLDB.text(s, 0) ?? "")
                if let n = SQLDB.text(s, 1)?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { names[id] = n }
            }
            try? db.query("SELECT \"\(uCol)\", \"\(tCol)\" FROM ContactTagRelationTable") { s in
                guard let u = SQLDB.text(s, 0), !u.isEmpty else { return }
                let id = SQLDB.columnType(s, 1) == SQLITE_INTEGER ? String(SQLDB.int64(s, 1) ?? 0) : (SQLDB.text(s, 1) ?? "")
                if let t = names[id] { tagsByUser[u, default: []].append(t) }
            }
        }

        if tables.contains("Friend") {
            let cols = Set(try db.columnNames(table: "Friend"))
            let select = ["userName", cols.contains("dbContactRemark") ? "dbContactRemark" : "NULL",
                          cols.contains("dbContactChatRoom") ? "dbContactChatRoom" : "NULL",
                          cols.contains("encodeUserName") ? "encodeUserName" : "NULL"]
            try db.query("SELECT \(select.joined(separator: ", ")) FROM Friend") { s in
                guard let u = SQLDB.text(s, 0), !u.isEmpty else { return }
                let remark = WeChatContactParser.parseRemark(SQLDB.data(s, 1))
                let room = WeChatContactParser.parseChatRoom(SQLDB.data(s, 2))
                let isGroup = u.hasSuffix("@chatroom") || !room.memberUserNames.isEmpty
                let name = remark.bestDisplayName ?? Self.builtinNames[u] ?? u
                out.append(ChatContact(userName: u, name: name, isGroup: isGroup,
                                       isOpenIM: u.hasSuffix("@openim"),
                                       tags: tagsByUser[u] ?? [],
                                       memberUserNames: room.memberUserNames,
                                       memberDisplayNames: room.memberDisplayNames))
            }
        }
        return out
    }

    func messages(chatID: String, since: Date?, until: Date?) throws -> [ChatMessage] {
        let parts = chatID.split(separator: "#", maxSplits: 1)
        guard parts.count == 2 else { throw WeChatDataError.db("chatID 格式不对：\(chatID)") }
        let file = String(parts[0]); let table = String(parts[1])
        let db = try SQLDB(path: dir.appendingPathComponent(file).path)
        let cols = Set(try db.columnNames(table: table))
        let usesMS: Bool = { var v: Int64 = 0; try? db.query("SELECT CreateTime FROM \"\(table)\" LIMIT 1") { s in v = SQLDB.int64(s, 0) ?? 0 }; return v > 100_000_000_000 }()
        let idExpr = cols.contains("MesLocalID") ? "MesLocalID" : "rowid"
        let quoted = table.replacingOccurrences(of: "\"", with: "\"\"")
        var whereParts: [String] = []
        var bind: [Any?] = []
        if let since { whereParts.append("CreateTime >= ?"); bind.append(Int64(since.timeIntervalSince1970) * (usesMS ? 1000 : 1)) }
        if let until { whereParts.append("CreateTime <= ?"); bind.append(Int64(until.timeIntervalSince1970) * (usesMS ? 1000 : 1)) }
        let whereSQL = whereParts.isEmpty ? "" : "WHERE " + whereParts.joined(separator: " AND ")
        var out: [ChatMessage] = []
        try db.query("SELECT CreateTime, \(idExpr), Type, Des, Message FROM \"\(quoted)\" \(whereSQL) ORDER BY CreateTime ASC, \(idExpr) ASC", bind: bind) { s in
            var t = SQLDB.int64(s, 0) ?? 0
            if t > 100_000_000_000 { t /= 1000 }
            let lid = SQLDB.int64(s, 1) ?? 0
            let type = SQLDB.int(s, 2) ?? 0
            let des = SQLDB.int(s, 3) ?? 0
            let isSelf = des == 0
            let raw: String
            if SQLDB.columnType(s, 4) == SQLITE_BLOB {
                raw = MessageCleaner.decodePayload(text: nil, blob: SQLDB.data(s, 4), compressionType: nil)
            } else {
                raw = SQLDB.text(s, 4) ?? ""
            }
            var sender = isSelf ? "我" : "对方"
            var payload = raw
            if !isSelf, let r = raw.range(of: ":\n") {
                let p = String(raw[..<r.lowerBound])
                if !p.isEmpty, p.count <= 64, !p.contains(" "), !p.contains("<") {
                    sender = p; payload = String(raw[r.upperBound...])
                }
            }
            guard let cleaned = MessageCleaner.clean(type: type, content: payload, forLLM: false) else { return }
            out.append(ChatMessage(chatID: chatID, localID: lid, time: Date(timeIntervalSince1970: TimeInterval(t)),
                                   sender: sender, isSelf: isSelf, text: cleaned.body, extractedURL: cleaned.extractedURL))
        }
        return out
    }

    func imageRefs(chatID: String, since: Date?, until: Date?) throws -> [ChatImageRef] {
        let parts = chatID.split(separator: "#", maxSplits: 1)
        guard parts.count == 2 else { return [] }
        let file = String(parts[0]); let table = String(parts[1])
        let db = try SQLDB(path: dir.appendingPathComponent(file).path)
        let quoted = table.replacingOccurrences(of: "\"", with: "\"\"")
        var out: [ChatImageRef] = []
        try db.query("SELECT MesLocalID, CreateTime FROM \"\(quoted)\" WHERE Type=3 ORDER BY CreateTime ASC") { s in
            guard let lid = SQLDB.int64(s, 0) else { return }
            let t = SQLDB.int64(s, 1) ?? 0
            let date = Date(timeIntervalSince1970: TimeInterval(t > 100_000_000_000 ? t / 1000 : t))
            if let since, date < since { return }
            if let until, date > until { return }
            out.append(ChatImageRef(chatID: chatID, localID: lid, relativePath: "", byteCount: 0))
        }
        return out
    }
}

import CommonCrypto
func md5(_ s: String) -> String {
    let data = Data(s.utf8)
    var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
    _ = data.withUnsafeBytes { CC_MD5($0.baseAddress, CC_LONG(data.count), &digest) }
    return digest.map { String(format: "%02x", $0) }.joined()
}
