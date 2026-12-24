// SPDX-License-Identifier: GPL-3.0-only
//
//  WeChatAccess.swift
//  Wesum2
//
//  ContainerAccessKit（25.3+ PhotosFileProvider 直授 / <=27.2 legacy cache symlink）+ WeChatData 容器发现，
//  同时提供只读读取微信本地头像（HeadImg）、聊天图片（Img）、接收文档（OpenData）以及持久本地头像缓存 AvatarStore。
//

import Foundation
import UIKit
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

// MARK: - Persistent Local Avatar Store (1A: WeChat HeadImg + dbContactHeadImage Fallback)

final class AvatarStore: @unchecked Sendable {
    static let shared = AvatarStore()

    private let cache = NSCache<NSString, UIImage>()
    private let dir: URL

    private init() {
        cache.countLimit = 300
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                in: .userDomainMask,
                                                appropriateFor: nil,
                                                create: true))
            ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("avatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.dir = folder
    }

    static func md5FromChatID(_ chatID: String) -> String? {
        guard let hashIdx = chatID.lastIndex(of: "#") else { return nil }
        let table = String(chatID[chatID.index(after: hashIdx)...])
        if table.hasPrefix("Chat_") {
            return String(table.dropFirst(5)).lowercased()
        }
        return table.lowercased()
    }

    func fileURL(forMD5 md5: String) -> URL {
        dir.appendingPathComponent("\(md5.lowercased()).img")
    }

    func hasAvatar(md5: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(forMD5: md5).path)
    }

    func image(forMD5 md5: String) -> UIImage? {
        let key = md5.lowercased() as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let url = fileURL(forMD5: md5)
        guard let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }

    func image(forChatID chatID: String) -> UIImage? {
        guard let md5 = Self.md5FromChatID(chatID) else { return nil }
        return image(forMD5: md5)
    }

    @discardableResult
    func save(data: Data, forMD5 md5: String) -> Bool {
        guard Self.looksLikeImage(data), let img = UIImage(data: data) else { return false }
        let url = fileURL(forMD5: md5)
        do {
            try data.write(to: url, options: .atomic)
            cache.setObject(img, forKey: md5.lowercased() as NSString)
            return true
        } catch {
            return false
        }
    }

    func clearAll() {
        cache.removeAllObjects()
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    static func looksLikeImage(_ data: Data) -> Bool {
        guard data.count >= 16 else { return false }
        let b = [UInt8](data.prefix(12))
        // JPEG
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return true }
        // PNG
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return true }
        // GIF
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 { return true }
        // RIFF....WEBP
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 &&
           b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50 { return true }
        // HEIC/HEIF/AVIF (....ftyp)
        if b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70 { return true }
        return false
    }
}

struct ChatFileAttachment: Sendable {
    let localID: Int64
    let fileName: String
    let ext: String
    let data: Data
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
        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T
        init(_ v: T) { value = v }
        func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
        func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// 候选账号根目录（现代微信 DB 在 Library/WechatPrivate/<hash>/DB，而 Img/OpenData/HeadImg 可能在 Documents/<hash> 或 Library/WechatPrivate/<hash>）
    private static func candidateAccountDirs(for live: WeChatAccount) -> [URL] {
        let container = URL(fileURLWithPath: live.containerPath, isDirectory: true)
        let dbDir = URL(fileURLWithPath: live.dbDirPath, isDirectory: true)
        let parentOfDB = dbDir.lastPathComponent == "DB" ? dbDir.deletingLastPathComponent() : dbDir
        var dirs: [URL] = [
            container.appendingPathComponent("Documents", isDirectory: true).appendingPathComponent(live.accountHash, isDirectory: true),
            container.appendingPathComponent("Library/WechatPrivate", isDirectory: true).appendingPathComponent(live.accountHash, isDirectory: true),
            parentOfDB
        ]
        var seen: Set<String> = []
        dirs = dirs.filter { seen.insert($0.path).inserted }
        return dirs
    }

    /// 在 ContainerAccessKit 的已授权 scope 内执行同步读取闭包（确保 iOS 27.3+ POSIX 访问畅通）
    private static func withActiveContainerScope<T: Sendable>(for live: WeChatAccount, _ work: @Sendable @escaping () -> T) -> T {
        let sema = DispatchSemaphore(value: 0)
        let resultBox = Box<T?>(nil)
        let path = live.containerPath
        Task.detached(priority: .userInitiated) {
            let scope = try? await Access.containerAccess.grantScope(forPath: path)
            let value = work()
            if let scope { await scope.close() }
            resultBox.set(value)
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 45)
        if let v = resultBox.get() { return v }
        return work()
    }

    /// 环境与权限检查（不真正读数据）。
    static func checkStatus() -> Status {
        let build = osBuild()
        let access = Access.containerAccess
        var detail = "build=\(build) strategy=\(access.strategy.rawValue)"

        let sema = DispatchSemaphore(value: 0)
        let accountsBox = Box<[WeChatAccount]>([])
        let containersBox = Box<[String]>([])

        Task.detached {
            _ = await access.probe()
            let found = await WeChatDiscovery.scan(access: access)
            let containers = Array(Set(found.map(\.containerPath))).sorted()
            containersBox.set(containers)
            accountsBox.set(found.map { d in
                WeChatAccount(id: "\(d.containerPath)|\(d.dbDirPath)", appName: "微信", bundleID: "com.tencent.xin",
                              containerPath: d.containerPath, dbDirPath: d.dbDirPath, accountHash: d.accountHash,
                              lastModified: d.lastModified, messageFileCount: d.messageFileCount)
            })
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 60)

        let accounts = accountsBox.get()
        let containerPaths = containersBox.get()
        detail += "\nData/Application 容器数=\(containerPaths.count)"
        detail += "\n发现账号数=\(accounts.count)"
        let active = activeID(accounts)
        for acc in accounts { detail += "\n \(acc.id == active ? "*" : " ") \(acc.label) -> \(acc.dbDirPath)" }

        return Status(buildPatched: false, buildString: build, appGroup: Access.config.activeGroup,
                      apps: containerPaths, accounts: accounts, activeAccountID: active,
                      containerPath: accounts.first(where: { $0.id == active })?.containerPath ?? accounts.first?.containerPath,
                      dbFound: !accounts.isEmpty, detail: detail)
    }

    private static func activeID(_ accounts: [WeChatAccount]) -> String? {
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

    // MARK: - 1A: Local WeChat Avatars (HeadImg / MMHeadImg) + dbContactHeadImage URL Fallback

    /// 同步微信真实头像到本地持久化目录 `Application Support/avatars/`。
    /// 优先直接读取微信容器本地缓存（离线、含群九宫格），未命中的用 `dbContactHeadImage` URL 兜底。
    @discardableResult
    static func syncAvatars(chatMD5s: [String], headURLsByMD5: [String: String]) async -> Int {
        let missing = chatMD5s.map { $0.lowercased() }.filter { !AvatarStore.shared.hasAvatar(md5: $0) }
        guard !missing.isEmpty else { return 0 }

        var copiedCount = 0

        // Priority 1 (1A): Read directly from WeChat container local HeadImg directories
        if let live = Snapshot.liveAccount {
            let liveCopy = live
            let targets = missing
            let localCopied = await Task.detached(priority: .utility) { () -> Int in
                withActiveContainerScope(for: liveCopy) {
                    copyLocalHeadImages(for: liveCopy, md5s: targets)
                }
            }.value
            copiedCount += localCopied
        }

        // Priority 2: Download missing avatars from `dbContactHeadImage` URLs (capped to 45 per sync)
        let stillMissing = missing.filter { !AvatarStore.shared.hasAvatar(md5: $0) }
        if !stillMissing.isEmpty {
            let candidates = stillMissing.compactMap { md5 -> (String, URL)? in
                guard let raw = headURLsByMD5[md5], let url = URL(string: raw) else { return nil }
                return (md5, url)
            }.prefix(45)

            for (md5, url) in candidates {
                if Task.isCancelled { break }
                var req = URLRequest(url: url)
                req.timeoutInterval = 8
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   (resp as? HTTPURLResponse)?.statusCode == 200,
                   data.count <= 300 * 1024,
                   AvatarStore.shared.save(data: data, forMD5: md5) {
                    copiedCount += 1
                }
            }
        }
        return copiedCount
    }

    private static func copyLocalHeadImages(for live: WeChatAccount, md5s: [String]) -> Int {
        let fm = FileManager.default
        let container = URL(fileURLWithPath: live.containerPath, isDirectory: true)
        var headDirs: [URL] = []
        for accDir in candidateAccountDirs(for: live) {
            headDirs.append(accDir.appendingPathComponent("HeadImg", isDirectory: true))
            headDirs.append(accDir.appendingPathComponent("MMHeadImg", isDirectory: true))
        }
        headDirs.append(container.appendingPathComponent("Documents/MMHeadImg", isDirectory: true))
        headDirs.append(container.appendingPathComponent("Library/Caches/HeadImg", isDirectory: true))
        headDirs.append(container.appendingPathComponent("Library/WechatPrivate/HeadImg", isDirectory: true))

        let existingDirs = headDirs.filter { fm.fileExists(atPath: $0.path) }
        guard !existingDirs.isEmpty else { return 0 }

        var count = 0
        let suffixes = [".pic", ".pic_hd", ".jpg", ".png", ""]
        for md5 in md5s {
            let prefix2 = String(md5.prefix(2))
            var saved = false
            for baseDir in existingDirs where !saved {
                let candidates = [baseDir, baseDir.appendingPathComponent(prefix2, isDirectory: true)]
                for folder in candidates where !saved {
                    for ext in suffixes {
                        let p = folder.appendingPathComponent(md5 + ext)
                        if fm.fileExists(atPath: p.path),
                           let attrs = try? fm.attributesOfItem(atPath: p.path),
                           let size = attrs[.size] as? Int, size > 64, size <= 2 * 1024 * 1024,
                           let data = try? Data(contentsOf: p),
                           AvatarStore.shared.save(data: data, forMD5: md5) {
                            count += 1
                            saved = true
                            break
                        }
                    }
                }
            }
        }
        return count
    }

    // MARK: - Chat Images (Img/<chatMD5>) for Local Vision OCR

    static func readChatImages(chatMD5: String, localIDs: [Int64]) -> [Int64: Data] {
        guard !localIDs.isEmpty else { return [:] }
        let md5 = chatMD5.lowercased()
        if let live = Snapshot.liveAccount {
            return withActiveContainerScope(for: live) {
                var out: [Int64: Data] = [:]
                for accDir in candidateAccountDirs(for: live) {
                    let imgDir = accDir.appendingPathComponent("Img", isDirectory: true).appendingPathComponent(md5, isDirectory: true)
                    let found = readImages(in: imgDir, localIDs: localIDs.filter { out[$0] == nil })
                    for (k, v) in found { out[k] = v }
                    if out.count == localIDs.count { break }
                }
                return out
            }
        } else {
            let possible = Snapshot.dir.appendingPathComponent("Img", isDirectory: true).appendingPathComponent(md5, isDirectory: true)
            return readImages(in: possible, localIDs: localIDs)
        }
    }

    private static func readImages(in imgDir: URL, localIDs: [Int64]) -> [Int64: Data] {
        guard !localIDs.isEmpty else { return [:] }
        var out: [Int64: Data] = [:]
        let fm = FileManager.default
        guard fm.fileExists(atPath: imgDir.path) else { return [:] }
        for lid in localIDs {
            for ext in [".pic_hd", ".pic", ".pic_thum", ".jpg", ".heic", ".png"] {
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

    // MARK: - Chat Document Files (OpenData/<chatMD5>) for Local PDF / Word / Excel / PPT / TXT Extraction

    static func readChatDocumentFiles(chatMD5: String, localIDs: [Int64]) -> [ChatFileAttachment] {
        guard !localIDs.isEmpty else { return [] }
        let md5 = chatMD5.lowercased()
        let wantedSet = Set(localIDs)
        if let live = Snapshot.liveAccount {
            return withActiveContainerScope(for: live) {
                var results: [Int64: ChatFileAttachment] = [:]
                for accDir in candidateAccountDirs(for: live) {
                    let dir = accDir.appendingPathComponent("OpenData", isDirectory: true).appendingPathComponent(md5, isDirectory: true)
                    for item in scanDocumentDir(in: dir, wantedIDs: wantedSet) where results[item.localID] == nil {
                        results[item.localID] = item
                    }
                }
                return Array(results.values)
            }
        } else {
            let dir = Snapshot.dir.appendingPathComponent("OpenData", isDirectory: true).appendingPathComponent(md5, isDirectory: true)
            return scanDocumentDir(in: dir, wantedIDs: wantedSet)
        }
    }

    private static func scanDocumentDir(in openDataDir: URL, wantedIDs: Set<Int64>) -> [ChatFileAttachment] {
        let allowedExts: Set<String> = ["pdf", "docx", "xlsx", "pptx", "txt", "md", "csv", "json", "rtf"]
        let fm = FileManager.default
        guard fm.fileExists(atPath: openDataDir.path),
              let names = try? fm.contentsOfDirectory(atPath: openDataDir.path) else { return [] }
        var found: [ChatFileAttachment] = []
        for name in names {
            let ns = name as NSString
            let base = ns.deletingPathExtension
            let ext = ns.pathExtension.lowercased()
            guard allowedExts.contains(ext), let lid = Int64(base), wantedIDs.contains(lid) else { continue }
            let fileURL = openDataDir.appendingPathComponent(name)
            if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
               let size = attrs[.size] as? Int, size > 16, size <= 25 * 1024 * 1024,
               let data = try? Data(contentsOf: fileURL) {
                found.append(ChatFileAttachment(localID: lid, fileName: name, ext: ext, data: data))
            }
        }
        return found
    }
}
