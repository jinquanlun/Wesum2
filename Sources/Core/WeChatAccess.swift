// SPDX-License-Identifier: GPL-3.0-only
//
//  WeChatAccess.swift
//  Wesum2
//
//  旧版通过 worse_query 直读微信容器；本版改为 ContainerAccessKit（25.3+ PhotosFileProvider 直授 /
//  <=27.2 legacy cache symlink）+ WeChatData 的容器发现。对外的类型签名保持旧版形状，Views 无需改。
//

import Foundation
import ContainerAccessKit
import WeChatData

struct WeChatAccount: Identifiable, Hashable, Sendable {
    let id: String
    let appName: String
    let bundleID: String
    let containerPath: String
    let dbDirPath: String
    let accountHash: String
    let lastModified: Date
    let messageFileCount: Int

    var label: String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        let shortHash = String(accountHash.prefix(8))
        return "\(appName) · \(shortHash) (\(messageFileCount)库, \(f.string(from: lastModified)))"
    }
}

/// 全局 ContainerAccess 单例与 lastGood 记录。
enum Access {
    static let config: AccessConfig = {
        // 诊断页可以让用户改「允许 swap」；默认关闭。存 UserDefaults 便于 UI 切换。
        var c = AccessConfig.wesum2
        if UserDefaults.standard.bool(forKey: "access.allowContainerRootSwap") { c.allowContainerRootSwap = true }
        return c
    }()
    static let containerAccess = Hotd0gContainerAccess(config: AccessConfig.wesum2)
    static var snapshotRoot: URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("Wesum2Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
}

enum WeChatAccess {
    static let selectedAccountKey = "selectedWeChatAccountID"

    struct Status {
        var buildPatched: Bool
        var buildString: String
        var appGroup: String?
        var apps: [String]
        var accounts: [WeChatAccount]
        var activeAccountID: String?
        var containerPath: String?
        var dbFound: Bool
        var detail: String
    }

    private static func osBuild() -> String {
        var size: Int = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("kern.osversion", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    /// 桥接容器（避免在 Task.detached 里改捕获的 var，Swift 6 严格并发）。
    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T
        init(_ v: T) { value = v }
        func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
        func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// 环境与权限检查（不真正读数据）。可能耗时数秒（列 Data/Application 并逐个容器授权）。
    static func checkStatus() -> Status {
        let build = osBuild()
        let access = Access.containerAccess
        var detail = "build=\(build) strategy=\(access.strategy.rawValue)"

        let sema = DispatchSemaphore(value: 0)
        let accountsBox = Box<[WeChatAccount]>([])
        let containersBox = Box<[String]>([])
        let errorBox = Box<String?>(nil)
        let detailBox = Box(detail)

        Task.detached {
            do {
                // 先做一次 probe（内部会 hd_connect + 对 AppGroup 父目录授权），与真机 spike 的调用顺序一致；
                // 首次 XPC resolve 可能较慢，预热后 Data/Application 的授权更稳。
                _ = await access.probe()
                // 只授权一次 Data/Application → 在同一个 scope 内一次扫出所有微信容器与账号
                let found = await WeChatDiscovery.scan(access: access)
                let containers = Array(Set(found.map(\.containerPath))).sorted()
                containersBox.set(containers)
                accountsBox.set(found.map { d in
                    WeChatAccount(id: "\(d.containerPath)|\(d.dbDirPath)", appName: "微信", bundleID: "com.tencent.xin",
                                  containerPath: d.containerPath, dbDirPath: d.dbDirPath, accountHash: d.accountHash,
                                  lastModified: d.lastModified, messageFileCount: d.messageFileCount)
                })
            } catch {
                errorBox.set(error.localizedDescription)
            }
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 60)

        let accounts = accountsBox.get()
        let containerPaths = containersBox.get()
        detail += "\nData/Application 容器数=\(containerPaths.count)"
        detail += "\n发现账号数=\(accounts.count)"
        if let e = errorBox.get() { detail += "\n错误：\(e)" }
        let active = activeID(accounts)
        for acc in accounts { detail += "\n \(acc.id == active ? "*" : " ") \(acc.label) -> \(acc.dbDirPath)" }

        return Status(buildPatched: false, buildString: build, appGroup: Access.config.activeGroup,
                      apps: containerPaths, accounts: accounts, activeAccountID: active,
                      containerPath: accounts.first(where: { $0.id == active })?.containerPath ?? accounts.first?.containerPath,
                      dbFound: !accounts.isEmpty, detail: detail)
    }

    private static func activeID(_ accounts: [WeChatAccount]) -> String? {
        // accounts 已按最近活跃（DB 目录里 message_*.sqlite 的最大 mtime）降序；
        // 默认选最近活跃的那个；若用户保存的 id 还在就尊重它。
        let saved = UserDefaults.standard.string(forKey: selectedAccountKey)
        return accounts.first(where: { $0.id == saved })?.id ?? accounts.first?.id
    }

    private static func accountsFromDiscovery() async throws -> [WeChatAccount] {
        let src = LiveWeChatDataSource(access: Access.containerAccess, snapshotRoot: Access.snapshotRoot)
        return try await src.accounts().map { a in
            WeChatAccount(id: a.id, appName: a.appName, bundleID: a.bundleID,
                          containerPath: a.containerPath, dbDirPath: a.dbDirPath,
                          accountHash: a.accountHash, lastModified: a.lastModified,
                          messageFileCount: a.messageFileCount)
        }
    }

    /// 扫描微信容器并把选中账号的数据库复制到临时快照目录（只读副本）。
    static func scanIntoTempSnapshot(preferredAccountID: String? = nil) throws -> (tempDir: URL, account: WeChatAccount) {
        let access = Access.containerAccess
        let sema = DispatchSemaphore(value: 0)
        let box = Box<Result<(URL, WeChatAccount), WeChatDataError>?>(nil)

        Task.detached {
            do {
                let all = try await accountsFromDiscovery().sorted { $0.lastModified > $1.lastModified }
                let target = preferredAccountID ?? UserDefaults.standard.string(forKey: selectedAccountKey)
                guard let chosen = all.first(where: { $0.id == target }) ?? all.first else {
                    box.set(.failure(.noAccount)); sema.signal(); return
                }
                let snapshot = try await LiveWeChatDataSource(access: access, snapshotRoot: Access.snapshotRoot)
                    .snapshot(account: ChatAccount(id: chosen.id, appName: chosen.appName, bundleID: chosen.bundleID,
                                                   containerPath: chosen.containerPath, dbDirPath: chosen.dbDirPath,
                                                   accountHash: chosen.accountHash, lastModified: chosen.lastModified,
                                                   messageFileCount: chosen.messageFileCount, isImported: false))
                box.set(.success((snapshot, chosen)))
            } catch let e as WeChatDataError {
                box.set(.failure(e))
            } catch {
                box.set(.failure(.db(error.localizedDescription)))
            }
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 180)

        switch box.get() {
        case .success(let pair):
            UserDefaults.standard.set(pair.1.id, forKey: selectedAccountKey)
            return pair
        case .failure(let e):
            throw AppError.db("读取微信容器失败：\(e.localizedDescription)")
        case .none:
            throw AppError.db("读取微信容器超时")
        }
    }

    /// 读取聊天图片原始字节（.pic_hd / .pic / .pic_thum / .jpg / .heic）用于本地 OCR。
    /// 只在当前快照对应的账号目录里按 chatMD5 找 `<accountDir>/Img/<chatMD5>/<localID>.*`。
    static func readChatImages(chatMD5: String, localIDs: [Int64]) -> [Int64: Data] {
        guard !localIDs.isEmpty else { return [:] }
        // 通过 Snapshot 的账号信息（或导入目录）定位 accountDir
        let dbDir: URL
        if let live = Snapshot.liveAccount {
            dbDir = URL(fileURLWithPath: live.dbDirPath, isDirectory: true)
        } else {
            // 导入模式没有原始 Img 目录
            let imported = Snapshot.dir
            let possible = imported.appendingPathComponent("Img", isDirectory: true).appendingPathComponent(chatMD5)
            return readImages(in: possible, localIDs: localIDs)
        }
        let accountDir = dbDir.lastPathComponent == "DB" ? dbDir.deletingLastPathComponent() : dbDir
        let imgDir = accountDir.appendingPathComponent("Img", isDirectory: true).appendingPathComponent(chatMD5.lowercased())
        return readImages(in: imgDir, localIDs: localIDs)
    }

    private static func readImages(in imgDir: URL, localIDs: [Int64]) -> [Int64: Data] {
        var out: [Int64: Data] = [:]
        let fm = FileManager.default
        for lid in localIDs {
            for ext in [".pic_hd", ".pic", ".pic_thum", ".jpg", ".heic"] {
                let p = imgDir.appendingPathComponent("\(lid)\(ext)")
                if fm.fileExists(atPath: p.path),
                   let attrs = try? fm.attributesOfItem(atPath: p.path),
                   let size = attrs[.size] as? Int, size > 64, size <= 15 * 1024 * 1024,
                   let data = try? Data(contentsOf: p) {
                    out[lid] = data
                    break
                }
            }
        }
        return out
    }
}
