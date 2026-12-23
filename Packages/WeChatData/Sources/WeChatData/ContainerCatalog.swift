// SPDX-License-Identifier: GPL-3.0-only
//
//  ContainerCatalog.swift
//  WeChatData
//
//  微信容器发现：通过 ContainerAccessKit 的 scope 列目录（不使用 LaunchServices / metadata plist）。
//
//  P0-2 真机结论（iOS 27.3.1）：
//   - `grantScope(forPath: /private/var/mobile/Containers/Data/Application)` 一次授权覆盖整个
//     Data/Application 子树（type3 read-write，进程内有效）。**后续所有探测都在这一个 scope 里用相对路径做**
//     POSIX 调用，不再对每个容器单独 hd_photos_grant —— 那才是之前「整次读取很慢」的原因：
//     472 个容器 × 单容器授权（每走一次 VoiceShortcuts XPC）。
//   - metadata.plist 读不到（errno=1），识别微信靠内容特征：
//       Documents/mmdatastorage、Documents/LocalInfo.dat、Documents/MMResourceMgr、Library/WechatPrivate
//   - 账号数据库目录有两种布局，真机两种都出现：
//       Library/WechatPrivate/<accountHash>/DB/   ← 当前微信（优先）
//       Documents/<accountHash>/DB/               ← 旧版
//     同一个账号哈希可能两处都有（Documents 里是旧副本），所以每个「账号哈希」只取优先级最高的一处。
//   - 账号由「最近活跃（DB 目录里 message_*.sqlite 的最大 mtime）」排序，默认选最近活跃的那个。
//

import Foundation
import ContainerAccessKit

public enum WeChatDiscovery {

    public static let dataApplicationRoot = "/private/var/mobile/Containers/Data/Application"

    /// 一个账号的两个候选目录里，优先取这个前缀（相对容器）。
    static let preferredAccountPrefix = "Library/WechatPrivate/"

    static func entries(_ scope: any ContainerScope, _ rel: String) async -> [ScopeEntry] {
        (try? await scope.list(rel)) ?? []
    }

    static func statOf(_ scope: any ContainerScope, _ rel: String) async -> ScopeEntry? {
        try? await scope.stat(rel)
    }

    static func isDirectory(_ scope: any ContainerScope, _ rel: String) async -> Bool {
        (try? await scope.stat(rel))?.isDirectory ?? false
    }

    // MARK: - 一次性扫描

    /// 一个候选账号数据库目录（相对 Data/Application 根的路径，如 "<UUID>/Library/WechatPrivate/<hash>/DB"）。
    public struct AccountDir: Sendable, Hashable {
        public let containerRel: String    // "<UUID>"，相对 Data/Application
        public let dbDirRel: String        // "<UUID>/Library/WechatPrivate/<hash>/DB"
        public let accountHash: String
        public let messageFileCount: Int
        public let lastModified: Date
        public let containerPath: String   // 绝对路径
        public let dbDirPath: String       // 绝对路径
    }

    /// 只授权一次 Data/Application，然后在同一 scope 内扫描所有微信容器与账号目录。
    /// 不再对每个容器单独 grant。
    public static func scan(access: any ContainerAccess) async -> [AccountDir] {
        guard let rootScope = try? await access.grantScope(forPath: dataApplicationRoot) else { return [] }
        defer { Task { await rootScope.close() } }
        let rootEntries = await entries(rootScope, "")
        var result: [AccountDir] = []

        for container in rootEntries where container.isDirectory {
            let base = container.name

            // 1. 微信特征：Library/WechatPrivate 存在，或 Documents 下任意微信文件名
            var isWeChat = await isDirectory(rootScope, base + "/Library/WechatPrivate")
            if !isWeChat {
                let docs = await entries(rootScope, base + "/Documents").map(\.name)
                isWeChat = docs.contains("mmdatastorage") || docs.contains("LocalInfo.dat") || docs.contains("MMResourceMgr")
            }
            guard isWeChat else { continue }

            // 2. 找账号目录
            var hashes = Set<String>()
            // 2a. Library/WechatPrivate/<hash>/DB
            let wpBase = base + "/Library/WechatPrivate"
            for child in await entries(rootScope, wpBase) where child.isDirectory {
                let dbRel = wpBase + "/" + child.name + "/DB"
                if (await statOf(rootScope, dbRel + "/WCDB_Contact.sqlite")) != nil { hashes.insert(child.name) }
            }
            // 2b. Documents/<hash>/DB（旧布局；同一 hash 已被 WechatPrivate 命中则跳过）
            let docBase = base + "/Documents"
            for child in await entries(rootScope, docBase) where child.isDirectory && !hashes.contains(child.name) {
                let dbRel = docBase + "/" + child.name + "/DB"
                if (await statOf(rootScope, dbRel + "/WCDB_Contact.sqlite")) != nil { hashes.insert(child.name) }
            }
            // 2c. 极端兜底：Documents/<hash> 自身带 WCDB_Contact.sqlite（无 DB 子目录）
            if hashes.isEmpty {
                for child in await entries(rootScope, docBase) where child.isDirectory {
                    if (await statOf(rootScope, docBase + "/" + child.name + "/WCDB_Contact.sqlite")) != nil { hashes.insert(child.name) }
                }
            }

            for hash in hashes {
                // 确定唯一的 dbDirRel：优先 Library/WechatPrivate/<hash>/DB，其次 Documents/<hash>/DB
                var dbDirRel: String?
                for candidate in ["\(base)/Library/WechatPrivate/\(hash)/DB", "\(base)/Documents/\(hash)/DB", "\(base)/Documents/\(hash)"] {
                    if (await statOf(rootScope, candidate + "/WCDB_Contact.sqlite")) != nil { dbDirRel = candidate; break }
                }
                guard let dbDirRel else { continue }
                let dirEntries = await entries(rootScope, dbDirRel)
                let msgFiles = dirEntries.filter { $0.name.hasPrefix("message_") && $0.name.hasSuffix(".sqlite") }
                let tracked = dirEntries.filter { $0.name.hasPrefix("WCDB_Contact.sqlite") || $0.name.hasPrefix("message_") }
                let latest = tracked.compactMap(\.modified).max() ?? Date(timeIntervalSince1970: 0)
                result.append(AccountDir(containerRel: base,
                                         dbDirRel: dbDirRel,
                                         accountHash: hash,
                                         messageFileCount: msgFiles.count,
                                         lastModified: latest,
                                         containerPath: dataApplicationRoot + "/" + base,
                                         dbDirPath: dataApplicationRoot + "/" + dbDirRel))
            }
        }
        // 最近活跃在前
        result.sort { $0.lastModified > $1.lastModified }
        return result
    }

    /// 只读快照需要的文件名：WCDB_Contact.sqlite / message_* / 会话与联系人附属库（含 -wal/-shm）。
    static func wantedDatabaseFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        let isDB = lower.hasSuffix(".sqlite") || lower.hasSuffix(".sqlite-wal") || lower.hasSuffix(".sqlite-shm")
            || lower.hasSuffix(".db") || lower.hasSuffix(".db-wal") || lower.hasSuffix(".db-shm")
        guard isDB else { return false }
        let prefixes = ["WCDB_Contact.sqlite", "message_", "WCDB_Session.sqlite", "session", "OpenIMContact.sqlite"]
        return prefixes.contains { name.hasPrefix($0) }
    }

    /// 兼容旧调用：列出 Data/Application 下所有容器 UUID（为了诊断仍可用）。
    public static func containerPaths(access: any ContainerAccess) async throws -> [String] {
        let scope = try await access.grantScope(forPath: dataApplicationRoot)
        defer { Task { await scope.close() } }
        return await entries(scope, "").filter(\.isDirectory).map { dataApplicationRoot + "/" + $0.name }
    }
}
