// SPDX-License-Identifier: GPL-3.0-only
//
//  Snapshot.swift
//  Wesum2
//
//  双模式快照目录：
//   - live：WeChatAccess（ContainerAccessKit + WeChatData）把微信容器数据库复制到本 App 临时目录；
//           进后台即删（硬性约束 5：只读副本）。
//   - imported：用户手动导入的 .sqlite/.zip 兜底，存在 Application Support/snapshot。
//  旧实现里的 SQLDB / MiniZip 来自 WeChatData 包；这里保持旧版对 Views / ChatRepo 的静态 API 不变。
//
//  与旧版的唯一语义差别：`scanLive` 不再自己 checkpoint（副本是只读用途），检查改在读取器内。
//

import Foundation
import SQLite3
import WeChatData

enum Snapshot {
    nonisolated(unsafe) private static var liveDir: URL?

    private static var importedDir: URL {
        let base = try! FileManager.default.url(for: .applicationSupportDirectory,
                                                in: .userDomainMask,
                                                appropriateFor: nil, create: true)
        return base.appendingPathComponent("snapshot", isDirectory: true)
    }

    static var dir: URL { liveDir ?? importedDir }
    static var isLive: Bool { liveDir != nil }
    static var currentAccountKey: String {
        if let id = liveAccount?.id { return id }
        if isLive == false, exists { return "imported" }
        return UserDefaults.standard.string(forKey: "selectedWeChatAccountID") ?? "default"
    }

    /// Ensures a readable WeChat DB snapshot is ready, scanning live automatically if needed.
    static func ensureAvailable() throws {
        if exists { return }
        _ = try scanLive()
    }

    static var exists: Bool {
        FileManager.default.fileExists(atPath: dir.appendingPathComponent("WCDB_Contact.sqlite").path)
    }

    static var importedAt: Date? {
        let url = dir.appendingPathComponent("WCDB_Contact.sqlite")
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    static func messageFiles() throws -> [String] {
        guard FileManager.default.fileExists(atPath: dir.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix("message_") && $0.hasSuffix(".sqlite") }
            .sorted()
    }

    /// Clears whichever snapshot is active (live temp copy, or the imported fallback).
    static func clear() {
        if let liveDir {
            try? FileManager.default.removeItem(at: liveDir)
            self.liveDir = nil
        }
        liveAccount = nil
        try? FileManager.default.removeItem(at: importedDir)
    }

    static func clearLiveOnly() {
        guard let liveDir else { return }
        try? FileManager.default.removeItem(at: liveDir)
        self.liveDir = nil
        liveAccount = nil
    }

    nonisolated(unsafe) static var liveAccount: WeChatAccount?

    @discardableResult
    static func scanLive(preferredAccountID: String? = nil) throws -> Int {
        clearLiveOnly()
        let result = try WeChatAccess.scanIntoTempSnapshot(preferredAccountID: preferredAccountID)
        liveDir = result.tempDir
        liveAccount = result.account
        let files = try FileManager.default.contentsOfDirectory(atPath: result.tempDir.path)
        return files.filter { $0.hasSuffix(".sqlite") }.count
    }

    /// Copies the picked files (and, for any .zip, the .sqlite/.sqlite-wal/.sqlite-shm entries
    /// inside it) into the persistent fallback folder, then checkpoints the copies' WAL.
    @discardableResult
    static func importFiles(_ urls: [URL]) throws -> Int {
        let fm = FileManager.default
        liveDir = nil
        try? fm.removeItem(at: importedDir)
        try fm.createDirectory(at: importedDir, withIntermediateDirectories: true)

        var copied = 0
        var skipped: [String] = []
        for url in urls {
            let name = url.lastPathComponent
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                if name.lowercased().hasSuffix(".zip") {
                    copied += try importZip(url)
                } else if isDatabaseFile(name) {
                    try copyCoordinated(from: url, to: importedDir.appendingPathComponent(name))
                    copied += 1
                } else {
                    skipped.append(name)
                }
            } catch {
                throw AppError.db("导入 \(name) 失败：\(error.localizedDescription)")
            }
        }
        guard exists else {
            let hint = skipped.isEmpty ? "" : "（忽略了不认识的文件：\(skipped.joined(separator: ", "))）"
            try? fm.removeItem(at: importedDir)
            throw AppError.db("选的文件里没有 WCDB_Contact.sqlite\(hint)")
        }
        for name in ["WCDB_Contact.sqlite"] + (try messageFiles()) {
            try checkpoint(importedDir.appendingPathComponent(name).path)
        }
        return copied
    }

    private static func isDatabaseFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".sqlite") || lower.hasSuffix(".sqlite-wal") || lower.hasSuffix(".sqlite-shm")
    }

    private static func copyCoordinated(from url: URL, to dest: URL) throws {
        try? waitForUbiquitousDownload(url)
        var coordError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
            do {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: readURL, to: dest)
            } catch { copyError = error }
        }
        if let coordError { throw coordError }
        if let copyError { throw copyError }
    }

    private static func waitForUbiquitousDownload(_ url: URL, timeout: TimeInterval = 20) throws {
        guard (try url.resourceValues(forKeys: [.isUbiquitousItemKey])).isUbiquitousItem == true else { return }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            if status == .current { return }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    private static func importZip(_ url: URL) throws -> Int {
        try? waitForUbiquitousDownload(url)
        var coordError: NSError?
        var zipData: Data?
        var readError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
            do { zipData = try Data(contentsOf: readURL) } catch { readError = error }
        }
        if let coordError { throw coordError }
        if let readError { throw readError }
        guard let zipData else { throw AppError.db("读不到 \(url.lastPathComponent)") }
        let entries = try MiniZip.entries(in: zipData).filter {
            isDatabaseFile(($0.name as NSString).lastPathComponent) && !$0.name.contains("__MACOSX")
        }
        var count = 0
        for entry in entries {
            let flatName = (entry.name as NSString).lastPathComponent
            let data = try MiniZip.extractData(entry, from: zipData)
            try data.write(to: importedDir.appendingPathComponent(flatName))
            count += 1
        }
        return count
    }

    private static func checkpoint(_ path: String) throws {
        let db = try SQLDB(path: path, readWrite: true)
        try db.query("PRAGMA wal_checkpoint(TRUNCATE)") { _ in }
        var result = ""
        try db.query("PRAGMA quick_check") { s in
            if result.isEmpty { result = SQLDB.text(s, 0) ?? "" }
        }
        guard result == "ok" else {
            throw AppError.db("副本 quick_check 失败：\(result) (\((path as NSString).lastPathComponent))")
        }
    }
}
