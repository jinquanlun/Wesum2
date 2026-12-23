// SPDX-License-Identifier: GPL-3.0-only
//
//  ContainerCatalog.swift
//  WeChatData
//
//  微信容器发现：通过 ContainerAccessKit 的 scope 列目录（不使用 LaunchServices / metadata plist）。
//
//  P0-2 真机结论（iOS 27.3.1）：
//   - `grantScope(forPath: "/private/var/mobile/Containers/Data/Application")` 返回 ok，可列全部 UUID 目录；
//   - 每个容器的 `.com.apple.mobile_container_manager.metadata.plist` 经 scope 读取时 errno=1（EPERM），
//     不能靠 MCMMetadataIdentifier 认微信；改用内容特征：`Documents/mmdatastorage` 或 `Library/WechatPrivate`。
//     真机示例中这样匹配到 2 个微信容器（本机 + 可能的多开分身）。
//   - 对具体容器路径 `grantScope(forPath: container)` 即可列出 Documents / Library / Library/WechatPrivate。
//   - 账号数据库目录：`<container>/Library/WechatPrivate/<accountHash>/DB/`（`WCDB_Contact.sqlite` 所在），
//     同时兼容旧版 `<container>/{Documents,Library/Caches,Library}/<hash>/DB/` 与 `<base>/<hash>` 两种形态。
//

import Foundation
import ContainerAccessKit

public enum WeChatDiscovery {

    public static let dataApplicationRoot = "/private/var/mobile/Containers/Data/Application"

    /// 列出一层目录（名字 + 是否目录）。
    static func entries(_ scope: any ContainerScope, _ rel: String) async -> [ScopeEntry] {
        (try? await scope.list(rel)) ?? []
    }

    static func isDirectory(_ scope: any ContainerScope, _ rel: String) async -> Bool {
        (try? await scope.stat(rel))?.isDirectory ?? false
    }

    /// 列出 Data/Application 下所有容器 UUID 路径。
    public static func containerPaths(access: any ContainerAccess) async throws -> [String] {
        let scope = try await access.grantScope(forPath: dataApplicationRoot)
        defer { Task { await scope.close() } }
        let root = dataApplicationRoot
        let list = await entries(scope, "")
        return list.filter(\.isDirectory).map { root + "/" + $0.name }
    }

    /// 判断容器是否像微信：`Documents/mmdatastorage` 或 `Library/WechatPrivate` 存在，或 Library/Caches/com.tencent.xin 存在。
    public static func looksLikeWeChat(access: any ContainerAccess, container: String) async -> Bool {
        guard let scope = try? await access.grantScope(forPath: container) else { return false }
        defer { Task { await scope.close() } }
        let docs = await entries(scope, "Documents").map(\.name)
        if docs.contains("mmdatastorage") || docs.contains("LocalInfo.dat") || docs.contains("MMResourceMgr") { return true }
        if await isDirectory(scope, "Library/WechatPrivate") { return true }
        let caches = await entries(scope, "Library/Caches").map(\.name)
        if caches.contains("com.tencent.xin") { return true }
        let prefs = await entries(scope, "Library/Preferences").map(\.name)
        if prefs.contains("com.tencent.xin.plist") { return true }
        return false
    }

    /// 在容器里找所有含 WCDB_Contact.sqlite 的数据库目录。
    public static func databaseDirectories(access: any ContainerAccess, container: String) async -> [String] {
        guard let scope = try? await access.grantScope(forPath: container) else { return [] }
        defer { Task { await scope.close() } }
        return await databaseDirectories(scope: scope)
    }

    /// 逻辑同上，但复用已授权 scope（相对 base = container）。
    static func databaseDirectories(scope: any ContainerScope) async -> [String] {
        var seen = Set<String>()
        var dirs: [String] = []

        func addIfValid(_ rel: String) async {
            let std = rel
            guard !seen.contains(std) else { return }
            let list = await entries(scope, rel)
            if list.contains(where: { $0.name == "WCDB_Contact.sqlite" && !$0.isDirectory }) {
                seen.insert(std); dirs.append(std)
            }
        }

        let bases = ["Documents", "Library/WechatPrivate", "Library/Caches", "Library"]
        for base in bases {
            for child in await entries(scope, base) where child.isDirectory {
                let childRel = base + "/" + child.name
                let sub = await entries(scope, childRel).map(\.name)
                if sub.contains("DB") {
                    await addIfValid(childRel + "/DB")
                }
                await addIfValid(childRel)
            }
        }

        // 兜底：浅层递归找 WCDB_Contact.sqlite（深度 <= 5，预算 3000 次 list）
        if dirs.isEmpty {
            var budget = 3000
            func walk(_ rel: String, _ depth: Int) async {
                guard depth <= 5, budget > 0 else { return }
                for e in await entries(scope, rel) where e.isDirectory && budget > 0 {
                    budget -= 1
                    let childRel = rel.isEmpty ? e.name : rel + "/" + e.name
                    if e.name == "Img" || e.name == "mmexpt" || e.name == "Message" || e.name == "Audio" { continue }
                    await addIfValid(childRel)
                    if !seen.contains(childRel) { await walk(childRel, depth + 1) }
                }
            }
            await walk("", 0)
        }
        return dirs.sorted()
    }

    /// 只读快照所需的文件名单：WCDB_Contact.sqlite / message_* / 会话与联系人附属库（含 -wal/-shm）。
    static func wantedDatabaseFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        let isDB = lower.hasSuffix(".sqlite") || lower.hasSuffix(".sqlite-wal") || lower.hasSuffix(".sqlite-shm")
            || lower.hasSuffix(".db") || lower.hasSuffix(".db-wal") || lower.hasSuffix(".db-shm")
        guard isDB else { return false }
        let prefixes = ["WCDB_Contact.sqlite", "message_", "WCDB_Session.sqlite", "session", "OpenIMContact.sqlite"]
        return prefixes.contains { name.hasPrefix($0) }
    }
}
