// SPDX-License-Identifier: GPL-3.0-only
//
//  Journal.swift
//  ContainerAccessKit
//
//  「先落盘备份 → 操作 → 可一键恢复」的状态机（prompt 硬性约束 4）。
//  只有容器根 swap（实验路径）会用到 backedUp/swapped 状态；直接授权路线只写 idle。
//
//  状态迁移：idle → backedUp → swapped → restored → idle
//  自愈：App 启动时（以及每次 grant 前）读 journal；若上次停在 backup/swap 中间，
//  用备份恢复备用组容器根并回到 idle。journal 存放在**活跃组**的
//  Library/Application Support/ContainerAccess/journal.json（不依赖备用组，因为备用组
//  在被 swap 期间根本不可用）。
//

import Foundation

public enum JournalPhase: String, Sendable, Codable {
    case idle
    case backedUp
    case swapped
    case restored
}

public struct Journal: Sendable, Codable, Equatable {
    public var phase: JournalPhase
    /// 被操作的备用组。
    public var group: String
    /// 备用组容器根路径（真实路径）。
    public var containerPath: String
    /// 同级备份目录（rename 原子性要求同卷，所以备份只能放 AppGroup 父目录）。
    public var backupPath: String
    /// 临时 symlink 路径。
    public var symlinkPath: String
    /// swap 目标。
    public var targetPath: String
    public var startedAt: Date
    public var updatedAt: Date

    public init(phase: JournalPhase = .idle, group: String = "", containerPath: String = "", backupPath: String = "", symlinkPath: String = "", targetPath: String = "", startedAt: Date = Date(), updatedAt: Date = Date()) {
        self.phase = phase; self.group = group; self.containerPath = containerPath; self.backupPath = backupPath
        self.symlinkPath = symlinkPath; self.targetPath = targetPath; self.startedAt = startedAt; self.updatedAt = updatedAt
    }

    public var isPending: Bool { phase == .backedUp || phase == .swapped }
}

public final class JournalStore: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()

    public init(url: URL) {
        self.url = url
    }

    /// 活跃组容器内的固定 journal 路径；组不可用时退到临时目录（仍是本 App 沙盒）。
    public static func defaultStore(activeGroup: String) -> JournalStore {
        let fm = FileManager.default
        let base: URL
        if let groupURL = fm.containerURL(forSecurityApplicationGroupIdentifier: activeGroup) {
            base = groupURL.appendingPathComponent("Library/Application Support/ContainerAccess", isDirectory: true)
        } else {
            base = fm.temporaryDirectory.appendingPathComponent("ContainerAccessJournal", isDirectory: true)
        }
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return JournalStore(url: base.appendingPathComponent("journal.json"))
    }

    public func load() -> Journal {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url),
              let j = try? JSONDecoder().decode(Journal.self, from: data) else { return Journal() }
        return j
    }

    public func save(_ journal: Journal) throws {
        lock.lock(); defer { lock.unlock() }
        var j = journal
        j.updatedAt = Date()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(j).write(to: url, options: .atomic)
    }

    public func reset() throws {
        try save(Journal())
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
}
