// SPDX-License-Identifier: GPL-3.0-only
//
//  ContainerAccess.swift
//  ContainerAccessKit —— 冻结协议（prompt 第 6 节）与共享值类型。
//

import Foundation

/// 访问策略。
/// - `legacyCacheSymlink`：iOS <= 27.2 的旧路线（App Group 的 `Library/Caches` symlink + class7/part3 flags 0x8100000000）。
/// - `containerRootSwap`：iOS >= 27.3 的新路线族。
///   ⚠️ 实测结论（P0-2）：27.3+ 上**不需要真的 swap** —— PhotosFileProvider 路线
///   `hd_photos_grant(<某容器路径>)` 直接拿到覆盖该子树（含 `Documents`/`Library`）的
///   type3 read-write scope（token 路径形如 `.../File Provider Storage/../../../../Data/Application/<UUID>`）。
///   策略名保留 `containerRootSwap` 以保持冻结协议不变，但 `Hotd0gContainerAccess` 会**优先**走
///   「直接 PhotosFileProvider 授权」；只有在直接授权失败且调用方显式允许时才退到参数化 swap（实验路径）。
public enum AccessStrategy: String, Sendable, CaseIterable {
    case legacyCacheSymlink
    case containerRootSwap
}

public struct ScopeEntry: Sendable, Hashable {
    public let name: String
    public let isDirectory: Bool
    public let size: UInt64
    /// 修改时间（lstat 的 mtime；拿不到为 nil）。用于账号「最近活跃」排序。
    public let modified: Date?
    public init(name: String, isDirectory: Bool, size: UInt64, modified: Date? = nil) {
        self.name = name; self.isDirectory = isDirectory; self.size = size; self.modified = modified
    }
}

public struct CapabilityReport: Sendable {
    public let strategy: AccessStrategy
    public let available: Bool
    public let detail: String
    public init(strategy: AccessStrategy, available: Bool, detail: String) {
        self.strategy = strategy; self.available = available; self.detail = detail
    }
}

public protocol ContainerAccess: Sendable {
    var strategy: AccessStrategy { get }
    func probe() async -> CapabilityReport
    func grantScope(forPath path: String) async throws -> any ContainerScope
}

public protocol ContainerScope: Sendable {
    func list(_ relativePath: String) async throws -> [ScopeEntry]
    func read(_ relativePath: String, offset: UInt64, length: Int) async throws -> Data
    func stat(_ relativePath: String) async throws -> ScopeEntry
    func close() async
}

/// 统一错误类型（带足量诊断信息，诊断页直接展示）。
public enum ContainerAccessError: LocalizedError, Sendable {
    case unsupportedOS(AccessStrategy, String)
    case noUsableAppGroup(String)
    case notGrantable(String)
    case io(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .unsupportedOS(let s, let d): return "访问策略不可用(\(s.rawValue))：\(d)"
        case .noUsableAppGroup(let d): return "没有可用的 App Group：\(d)"
        case .notGrantable(let d): return "未能授权该路径：\(d)"
        case .io(let p, let e): return "I/O 失败：\(p) errno=\(e)"
        }
    }
}
