// SPDX-License-Identifier: GPL-3.0-only
//
//  Hotd0gAccess.swift
//  ContainerAccessKit
//
//  `ContainerAccess` 的默认实现：封装 CHotd0g（hotd0g shim + 参数化 swap + legacy worse_query）。
//  所有 ObjC/C 调用都在这里；包外不直接碰 CHotd0g。
//
//  策略分派（按 ProcessInfo.operatingSystemVersion）：
//   - <= 27.2：legacyCacheSymlink。对每个签名里的可用 App Group 调 wesum_legacy_query(
//     target, group, alt) 尝试拿到覆盖 target 的 sandbox extension。
//     ⚠️ 该路线在 27.3+ 已被 Apple 修补（canonicalURLForPart 规范化），只做历史兼容。
//   - >= 27.3：containerRootSwap 策略族。
//     1) 首选 photos-direct：hd_photos_grant(path) → scope 覆盖 path 子树（P0-2 真机已验证：
//        path=/private/var/mobile/Containers/Shared/AppGroup 与 Data/Application/<UUID> 都成功）。
//     2) 仅当 allowContainerRootSwap 且 spareGroup 为空、非受保护：ss_swap_grant 参数化 swap
//        （part=3 只覆盖 <target>/Library/Caches，所以只当兜底，不用于微信数据库）。
//
//  注意：本文件不含任何 MobileGestalt 读写逻辑（明确不做）。
//

import Foundation
#if canImport(CHotd0g)
import CHotd0g
#endif
#if canImport(UIKit)
import UIKit
#endif

/// 进程级沙盒扩展句柄登记：hd_photos_grant 的 scope 已在内部 consume（没有 handle 可释放，
/// 生命周期 = 进程）；ss_swap_grant 返回的 handle 由 Scope.close() 释放。
public final class ScopeRegistry: @unchecked Sendable {
    public static let shared = ScopeRegistry()
    private let lock = NSLock()
    private var handles: [Int64] = []
    private init() {}
    func add(_ h: Int64) { lock.lock(); handles.append(h); lock.unlock() }
    func remove(_ h: Int64) { lock.lock(); handles.removeAll { $0 == h }; lock.unlock() }
    public func releaseAll() {
        lock.lock(); let hs = handles; handles.removeAll(); lock.unlock()
        for h in hs { ss_release_handle(h) }
    }
}

public final class Hotd0gContainerAccess: ContainerAccess, Sendable {
    public let config: AccessConfig
    public let strategy: AccessStrategy

    /// 最近一次成功授权的诊断（诊断页读取；进程内有效）。
    private let diagBox = DiagBox()
    /// 所有会触碰进程级全局状态（hotd0g 的 gConn/gProxy、container_query、swap）的操作串行化。
    private static let operationLock = NSLock()

    public init(config: AccessConfig = .wesum2) {
        self.config = config
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let needsNew = os.majorVersion > 27 || (os.majorVersion == 27 && os.minorVersion >= 3)
        self.strategy = needsNew ? .containerRootSwap : .legacyCacheSymlink
    }

    public var lastDiagnostics: GrantDiagnostics? {
        get { diagBox.value }
    }

    /// 是否已经「预热」过 VoiceShortcuts XPC（第一次 resolveBookmarkData 冷启动可能 >5 秒，
    /// 而 shim 的 ReplyShapeResolve 超时是 5 秒、会返回 state=timeout 且无 error 键）。
    private nonisolated(unsafe) static var warmed = false

    /// 预热：先用对本 App 自己容器路径的 hd_grant 做若干次 resolveBookmarkData 往返，
    /// 把 VoiceShortcuts.xpc 拉起来。这样后续 FPCarrier 里的 hd_grant(Mobile Documents)
    /// （在 dispatch_once 里只做一次，失败就永久 no carrier）和 hd_photos_grant 能在超时内完成。
    private func warmUpIfNeeded() {
        if Self.warmed { return }
        _ = hd_connect()
        let own = ss_group_container(config.activeGroup) ?? ""
        if !own.isEmpty {
            for attempt in 0..<3 {
                let r = asDict(hd_grant(own))
                if (r["ok"] as? Bool) == true { break }
                if attempt < 2 { usleep(300_000) }
            }
        }
        Self.warmed = true
    }

    // MARK: - ContainerAccess

    public func probe() async -> CapabilityReport {
        Self.operationLock.withLock { probeLocked() }
    }

    private func probeLocked() -> CapabilityReport {
        let started = Date()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osStr = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        var lines: [String] = ["OS \(osStr)，策略 \(strategy.rawValue)"]

        hd_set_logger { line in /* 诊断日志由 shim 的 HDLogBox 收集 */ hdProbeLog.append(line ?? "") }
        warmUpIfNeeded()
        let conn = asDict(hd_connect())
        lines.append("hd_connect ok=\(conn["ok"] as? Bool ?? false) control=\(conn["control"] ?? "?")")
        guard (conn["ok"] as? Bool) == true else {
            return CapabilityReport(strategy: strategy, available: false, detail: lines.joined(separator: "\n"))
        }

        let signed = ss_signed_groups() as? [String] ?? []
        lines.append("签名 App Group: \(signed.isEmpty ? "无" : signed.joined(separator: ", "))")

        let os0 = ProcessInfo.processInfo.operatingSystemVersion
        let isNew = os0.majorVersion > 27 || (os0.majorVersion == 27 && os0.minorVersion >= 3)
        if isNew {
            // 直接路线：给 AppGroup 父目录做一次 PhotosFileProvider 授权，看 access(W_OK)
            let parent = "/private/var/mobile/Containers/Shared/AppGroup"
            let g = asDict(hd_photos_grant(parent))
            let ok = g["ok"] as? Bool ?? false
            let w = access(parent, W_OK) == 0
            lines.append("PhotosFileProvider grant(\(parent)): ok=\(ok) token=\(g["tokenClass"] ?? "-") W_OK=\(w) state=\(g["state"] ?? "?") url=\(g["url"] ?? "-") urlMatches=\(g["urlMatches"] ?? "?") afterOpenError=\(g["afterOpenError"] ?? "?") error=\(g["error"] ?? "-")")
            lines.append("耗时 \(String(format: "%.0fms", Date().timeIntervalSince(started) * 1000))")
            diagBox.value = GrantDiagnostics(requestedPath: parent, resolvedPath: (g["url"] as? String) ?? "",
                                             tokenClass: (g["tokenClass"] as? String) ?? "none", route: "photos-direct",
                                             attempts: 1, elapsed: Date().timeIntervalSince(started), log: lines)
            return CapabilityReport(strategy: strategy, available: ok && w, detail: lines.joined(separator: "\n"))
        }

        // 旧路线：App Group 的 Library/Caches + worse_query
        lines.append("旧路线：尝试对 /private/var/mobile/Library 授权以验证 legacy cache symlink")
        let probeTarget = "/private/var/mobile/Library"
        var anyOK = false
        for g in signed {
            for alt in [false, true] {
                let canWrite = access(["/var/mobile/Library", probeTarget].last!, R_OK) == 0
                _ = canWrite
                let h = wesum_legacy_query(probeTarget, g, alt)
                lines.append("  \(g) alt=\(alt): \(h >= 0 ? "ok handle=\(h)" : "fail(\(h))")")
                if h >= 0 { anyOK = true; wesum_legacy_release(h) }
                if anyOK { break }
            }
            if anyOK { break }
        }
        lines.append("耗时 \(String(format: "%.0fms", Date().timeIntervalSince(started) * 1000))")
        return CapabilityReport(strategy: strategy, available: anyOK, detail: lines.joined(separator: "\n"))
    }

    public func grantScope(forPath path: String) async throws -> any ContainerScope {
        try Self.operationLock.withLock { try grantScopeLocked(path) }
    }

    private func grantScopeLocked(_ path: String) throws -> any ContainerScope {
        let started = Date()
        let canonical = Self.canonical(path)
        var lines: [String] = []
        warmUpIfNeeded()

        // 0. 自愈：上次若停在 swap 中间，先恢复。
        let healed = selfHealIfNeeded()
        if healed != "无需恢复" { lines.append("自愈: \(healed)") }

        if strategy == .legacyCacheSymlink {
            return try legacyGrant(path: canonical, started: started, lines: lines)
        }

        // 1. 首选：PhotosFileProvider 直接授权（27.3+）
        //    先确保 XPC 连接已建立；首次 resolve 可能因 daemon 唤醒慢而超时，失败时重试。
        var last = asDict(hd_photos_grant(canonical))
        var attempts = 1
        while (last["ok"] as? Bool) != true && attempts < 3 {
            _ = hd_connect()
            usleep(250_000)
            last = asDict(hd_photos_grant(canonical))
            attempts += 1
        }
        let g = last
        // 完整诊断：state / url / urlMatches / afterOpenError / expectedPath / tokenClass
        let detailLine = "photos-direct state=\(g["state"] ?? "?") ok=\(g["ok"] ?? "?") url=\(g["url"] ?? "-") urlMatches=\(g["urlMatches"] ?? "?") afterOpenError=\(g["afterOpenError"] ?? "?") beforeOpenError=\(g["beforeOpenError"] ?? "?") token=\(g["tokenClass"] ?? "-") expected=\(g["expectedPath"] ?? "-") error=\(g["error"] ?? "-") attempts=\(attempts)\n  raw=\(String(describing: g).prefix(1500))"
        lines.append(detailLine)
        if (g["ok"] as? Bool) == true {
            let resolved = (g["url"] as? String) ?? canonical
            lines.append("photos-direct ok url=\(resolved) token=\(g["tokenClass"] ?? "-")")
            let scope = PosixScope(basePath: canonical, handle: nil, route: "photos-direct")
            diagBox.value = GrantDiagnostics(requestedPath: path, resolvedPath: resolved,
                                             tokenClass: (g["tokenClass"] as? String) ?? "none", route: "photos-direct",
                                             attempts: attempts, elapsed: Date().timeIntervalSince(started), log: lines)
            return scope
        }

        // 2. 兜底：参数化 swap（实验路径，仅当调用方允许且备用组合法且为空）
        if config.allowContainerRootSwap, let spare = config.spareGroup, !spare.isEmpty {
            lines.append("尝试 container-root-swap（备用组 \(spare)）")
            if let scope = tryAttemptSwap(group: spare, target: canonical, lines: &lines, started: started) {
                return scope
            }
        } else {
            lines.append("container-root-swap 未启用（allowContainerRootSwap=\(config.allowContainerRootSwap)）")
        }

        diagBox.value = GrantDiagnostics(requestedPath: path, resolvedPath: "", tokenClass: "none", route: "failed",
                                         attempts: 1, elapsed: Date().timeIntervalSince(started), log: lines)
        throw ContainerAccessError.notGrantable(lines.joined(separator: " | "))
    }

    // MARK: - legacy

    private func legacyGrant(path: String, started: Date, lines: [String]) throws -> any ContainerScope {
        var lines = lines
        let signed = (ss_signed_groups() as? [String]) ?? []
        var candidates: [String] = []
        for g in signed where !ss_group_protected(g) { candidates.append(g) }
        // 活跃组也算候选（旧路线的 Caches symlink 只动 Library/Caches）
        if let active = Optional(config.activeGroup), !candidates.contains(active), signed.contains(active) {
            candidates.append(active)
        }
        for g in candidates {
            for alt in [false, true] {
                let h = wesum_legacy_query(path, g, alt)
                if h >= 0 {
                    lines.append("legacy ok group=\(g) alt=\(alt) handle=\(h)")
                    let scope = PosixScope(basePath: path, handle: h, route: "legacy-cache-symlink")
                    diagBox.value = GrantDiagnostics(requestedPath: path, resolvedPath: path, tokenClass: "unknown",
                                                     route: "legacy-cache-symlink", attempts: 1,
                                                     elapsed: Date().timeIntervalSince(started), log: lines)
                    return scope
                }
                lines.append("legacy \(g) alt=\(alt): fail(\(h))")
            }
        }
        throw ContainerAccessError.notGrantable("legacy 全部失败: " + lines.joined(separator: " | "))
    }

    // MARK: - swap（兜底）

    private func tryAttemptSwap(group: String, target: String, lines: inout [String], started: Date) -> (any ContainerScope)? {
        // 安全闸：备用组必须为空、非受保护、非活跃组、容器是真实目录
        guard !ss_group_protected(group) else { lines.append("swap 拒绝：受保护组"); return nil }
        if group == config.activeGroup { lines.append("swap 拒绝：备用组 == 活跃组"); return nil }
        guard ss_group_is_empty(group) else { lines.append("swap 拒绝：备用组非空"); return nil }
        let state = asDict(ss_backup_state(group))
        guard (state["containerIsDir"] as? Bool) == true, (state["backupExists"] as? Bool) != true else {
            lines.append("swap 拒绝：容器状态异常 \(state)"); return nil
        }
        let container = (state["container"] as? String) ?? ss_group_container(group) ?? ""

        let journalStore = JournalStore.defaultStore(activeGroup: config.activeGroup)
        let journal = Journal(phase: .backedUp, group: group, containerPath: container,
                              backupPath: Self.swapBackupPath(container: container), symlinkPath: "",
                              targetPath: target)
        // 备份由 ss_swap_grant 内部 rename(container→backup) 完成；这里先把意图落盘。
        try? journalStore.save(journal)

        let r = asDict(ss_swap_grant(group, target, 3, 0xA300000000, 120))
        let ok = (r["ok"] as? Bool) ?? false
        if ok, let h = (r["handle"] as? NSNumber)?.int64Value {
            var j = journal
            j.phase = .swapped
            j.symlinkPath = container
            try? journalStore.save(j)
            // ss_swap_grant 结束时已把容器恢复为真实目录；journal 回到 restored
            j.phase = .restored
            try? journalStore.save(j)
            ScopeRegistry.shared.add(h)
            lines.append("swap ok tokenPath=\(r["tokenPath"] ?? "?") attempts=\(r["attempts"] ?? "?")")
            diagBox.value = GrantDiagnostics(requestedPath: target, resolvedPath: (r["tokenPath"] as? String) ?? "",
                                             tokenClass: (r["tokenClass"] as? String) ?? "none", route: "container-root-swap",
                                             attempts: (r["attempts"] as? Int) ?? 1,
                                             elapsed: Date().timeIntervalSince(started), log: lines + (r["log"] as? [String] ?? []))
            return PosixScope(basePath: target, handle: h, route: "container-root-swap")
        }
        lines.append("swap 失败: \(r["error"] ?? "?")")
        try? journalStore.reset()
        return nil
    }

    /// 启动自愈：若 journal 停在 backedUp/swapped，调用 ss_restore_backup 恢复备用组容器根。
    @discardableResult
    public func selfHealIfNeeded() -> String {
        let store = JournalStore.defaultStore(activeGroup: config.activeGroup)
        // 同步读（actor 不可重入，直接读文件，避免死锁）
        guard let data = try? Data(contentsOf: store.url),
              let j = try? JSONDecoder().decode(Journal.self, from: data) else { return "无需恢复" }
        guard j.isPending else { return "无需恢复" }
        if j.group.isEmpty { return "journal 为空" }
        let ok = ss_restore_backup(j.group)
        if ok { _ = ss_cleanup_temp_files(); try? store.reset() }
        return ok ? "已恢复 \(j.group)（phase=\(j.phase.rawValue)）" : "恢复失败 \(j.group)，备份保留"
    }

    /// 兜底时可手动清理：恢复所有签名组残留备份 + 临时链接。
    @discardableResult
    public func recoverEverything() -> [String: Bool] {
        var out: [String: Bool] = [:]
        for g in (ss_signed_groups() as? [String]) ?? [] { out[g] = ss_restore_backup(g) }
        _ = ss_cleanup_temp_files()
        return out
    }

    static func swapBackupPath(container: String) -> String {
        "/private/var/mobile/Containers/Shared/AppGroup/.wesum_swap_backup_" + (container as NSString).lastPathComponent
    }

    static func canonical(_ path: String) -> String {
        var p = (path as NSString).standardizingPath
        if p.hasPrefix("/var/") { p = "/private" + p }
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}

// MARK: - POSIX scope

/// 基于「进程级 sandbox extension 已 consume 后 POSIX 可直接打开权限内路径」的 Scope。
/// 直接路线（photos-direct）没有 handle 可释放：close() 为空操作（扩展留在进程内）。
public final class PosixScope: ContainerScope, @unchecked Sendable {
    public let basePath: String
    private let handle: Int64?
    public let route: String
    private var closed = false
    private let lock = NSLock()

    init(basePath: String, handle: Int64?, route: String) {
        self.basePath = basePath; self.handle = handle; self.route = route
    }

    private func full(_ rel: String) -> String {
        rel.isEmpty || rel == "." ? basePath : (basePath as NSString).appendingPathComponent(rel)
    }

    private func lstatPath(_ p: String) -> (Int32, StatBuf) {
        var st = StatBuf()
        let rc = lstat(p, &st)
        return (rc, st)
    }

    private func statPath(_ p: String) -> (Int32, StatBuf) {
        var st = StatBuf()
        let rc = lstat(p, &st)
        return (rc, st)
    }

    private func closeFD(_ fd: Int32) { Darwin.close(fd) }

    public func list(_ relativePath: String) async throws -> [ScopeEntry] {
        let dir = full(relativePath)
        guard let d = opendir(dir) else {
            throw ContainerAccessError.io(dir, errno)
        }
        defer { closedir(d) }
        var out: [ScopeEntry] = []
        while let e = readdir(d) {
            let name = withUnsafePointer(to: e.pointee.d_name) { p in
                p.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
            }
            if name == "." || name == ".." || name.isEmpty { continue }
            let path = (dir as NSString).appendingPathComponent(name)
            let (rc, st) = statPath(path)
            let ok = rc == 0
            let isDir = ok && (st.st_mode & S_IFMT) == S_IFDIR
            let (lrc, lst) = lstatPath(path)
            let isLink = lrc == 0 && (lst.st_mode & S_IFMT) == S_IFLNK
            let used = isLink ? lst : st
            let mtime = Date(timeIntervalSince1970: TimeInterval(used.st_mtimespec.tv_sec) + TimeInterval(used.st_mtimespec.tv_nsec) / 1_000_000_000)
            out.append(ScopeEntry(name: name, isDirectory: isDir || isLink, size: UInt64(max(0, st.st_size)), modified: mtime))
        }
        return out.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    public func read(_ relativePath: String, offset: UInt64, length: Int) async throws -> Data {
        let p = full(relativePath)
        let fd = open(p, O_RDONLY)
        guard fd >= 0 else { throw ContainerAccessError.io(p, errno) }
        defer { closeFD(fd) }
        if offset > 0 {
            guard lseek(fd, off_t(offset), SEEK_SET) == off_t(offset) else {
                throw ContainerAccessError.io(p, errno)
            }
        }
        var data = Data(count: max(0, length))
        var total = 0
        try data.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) in
            guard let base = buf.baseAddress else { return }
            while total < length {
                let n = Darwin.read(fd, base + total, length - total)
                if n < 0 { if errno == EINTR { continue }; throw ContainerAccessError.io(p, errno) }
                if n == 0 { break }
                total += n
            }
        }
        data.removeSubrange(total..<data.count)
        return data
    }

    public func stat(_ relativePath: String) async throws -> ScopeEntry {
        let p = full(relativePath)
        let (rc, st) = statPath(p)
        guard rc == 0 else { throw ContainerAccessError.io(p, errno) }
        let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000)
        return ScopeEntry(name: (p as NSString).lastPathComponent,
                          isDirectory: (st.st_mode & S_IFMT) == S_IFDIR,
                          size: UInt64(max(0, st.st_size)), modified: mtime)
    }

    public func close() async {
        let h: Int64? = lock.withLock {
            if closed { return nil }
            closed = true
            return handle
        }
        if let h {
            ss_release_handle(h)
            ScopeRegistry.shared.remove(h)
        }
    }
}

// MARK: - helpers

private func asDict(_ v: Any?) -> [String: Any] { (v as? [String: Any]) ?? [:] }

typealias StatBuf = stat

final class DiagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: GrantDiagnostics?
    var value: GrantDiagnostics? {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

/// hotd0g 的 hd_set_logger 回调是后台线程；probe 时把日志收集到一个全局数组（简单够用）。
nonisolated(unsafe) var hdProbeLog: [String] = []
