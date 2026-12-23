// SPDX-License-Identifier: GPL-3.0-only
//
//  ChatModels.swift
//  WeChatData —— 冻结协议（prompt 第 6 节）的数据类型。
//

import Foundation

/// 一个微信「账号实例」：微信容器 + 数据库目录。
/// 多账号（多开/切换）表现为同一容器下的多个 `<accountHash>/DB` 目录，或多个微信容器。
public struct ChatAccount: Sendable, Hashable, Identifiable, Codable {
    /// "<containerPath>|<dbDirPath>"
    public let id: String
    public let appName: String
    public let bundleID: String
    /// 微信数据容器根，如 /private/var/mobile/Containers/Data/Application/<UUID>
    public let containerPath: String
    /// 数据库目录（包含 WCDB_Contact.sqlite 与 message_*.sqlite）
    public let dbDirPath: String
    /// 账号哈希（dbDirPath 的父目录名或自身名）
    public let accountHash: String
    public let lastModified: Date
    public let messageFileCount: Int
    /// 手动导入模式：不是从真机容器来的，而是用户导入的快照目录。
    public let isImported: Bool

    public init(id: String, appName: String, bundleID: String, containerPath: String, dbDirPath: String,
                accountHash: String, lastModified: Date, messageFileCount: Int, isImported: Bool = false) {
        self.id = id; self.appName = appName; self.bundleID = bundleID; self.containerPath = containerPath
        self.dbDirPath = dbDirPath; self.accountHash = accountHash; self.lastModified = lastModified
        self.messageFileCount = messageFileCount; self.isImported = isImported
    }

    public var label: String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        let shortHash = String(accountHash.prefix(8))
        return "\(appName) · \(shortHash) (\(messageFileCount)库, \(f.string(from: lastModified)))"
    }
}

public struct ChatContact: Sendable, Hashable {
    public let userName: String
    public let name: String
    public let isGroup: Bool
    public let isOpenIM: Bool
    public let tags: [String]
    public let memberUserNames: [String]
    public let memberDisplayNames: [String: String]

    public init(userName: String, name: String, isGroup: Bool, isOpenIM: Bool, tags: [String],
                memberUserNames: [String], memberDisplayNames: [String: String]) {
        self.userName = userName; self.name = name; self.isGroup = isGroup; self.isOpenIM = isOpenIM
        self.tags = tags; self.memberUserNames = memberUserNames; self.memberDisplayNames = memberDisplayNames
    }
}

public struct ChatMessage: Sendable, Hashable, Identifiable {
    public let chatID: String
    public let localID: Int64
    public let time: Date
    public let sender: String
    public let isSelf: Bool
    public let text: String
    public let extractedURL: String?

    public var id: String { "\(chatID)-\(localID)" }

    public init(chatID: String, localID: Int64, time: Date, sender: String, isSelf: Bool, text: String, extractedURL: String?) {
        self.chatID = chatID; self.localID = localID; self.time = time; self.sender = sender
        self.isSelf = isSelf; self.text = text; self.extractedURL = extractedURL
    }
}

/// 引用一张微信聊天图片（原图字节按需再取）。
public struct ChatImageRef: Sendable, Hashable {
    public let chatID: String
    public let localID: Int64
    public let relativePath: String     // 相对数据库目录的图片路径，如 Img/<chatMD5>/<localID>.pic
    public let byteCount: UInt64

    public init(chatID: String, localID: Int64, relativePath: String, byteCount: UInt64) {
        self.chatID = chatID; self.localID = localID; self.relativePath = relativePath; self.byteCount = byteCount
    }
}

/// 冻结协议：唯一数据入口（见 prompt 第 6 节）。
public protocol ChatDataSource: Sendable {
    func accounts() async throws -> [ChatAccount]
    func contacts(account: ChatAccount) async throws -> [ChatContact]
    func messages(account: ChatAccount, chatID: String, since: Date?, until: Date?) async throws -> [ChatMessage]
    func chatImages(account: ChatAccount, chatID: String, since: Date?, until: Date?) async throws -> [ChatImageRef]
}

public enum WeChatDataError: LocalizedError, Sendable {
    case noWeChatContainer(String)
    case noAccount
    case noSnapshot
    case db(String)
    case io(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .noWeChatContainer(let d): return "没有找到微信容器：\(d)"
        case .noAccount: return "没有找到任何微信账号目录（WCDB_Contact.sqlite）"
        case .noSnapshot: return "还没有可读的聊天快照"
        case .db(let s): return "数据库：\(s)"
        case .io(let p, let e): return "I/O 失败 \(p) errno=\(e)"
        }
    }
}

/// 清洗后的消息（供 MessageCleaner.mergeConsecutive 与 App 层共用；字段与旧版 Msg 一致）。
public struct Msg: Hashable, Identifiable, Sendable {
    public var id: String { "\(Int64(time.timeIntervalSince1970))-\(localID)-\(sender)" }
    public let localID: Int64
    public let time: Date
    public let sender: String
    public let isSelf: Bool
    public let text: String
    public let extractedURL: String?

    public init(localID: Int64, time: Date, sender: String, isSelf: Bool, text: String, extractedURL: String?) {
        self.localID = localID; self.time = time; self.sender = sender
        self.isSelf = isSelf; self.text = text; self.extractedURL = extractedURL
    }
}
