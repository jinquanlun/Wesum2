// SPDX-License-Identifier: GPL-3.0-only
//
//  AccessConfig.swift
//  ContainerAccessKit
//
//  App Group 配置。活跃组 = 本 App 存数据（journal、自检记录），备用组 = 空置、
//  只用于（可选）容器根 swap。两者都必须出现在签名 entitlement 里。
//

import Foundation

public struct AccessConfig: Sendable, Codable, Hashable {
    /// 活跃组：ContainerAccessKit 的 journal 落在这里（+ 最终 App 的本地数据）。
    public var activeGroup: String
    /// 备用组：必须为空、非本 App 活跃容器、非受保护组；直接 PhotosFileProvider 路线时用不到它，
    /// 只有退化到参数化 swap 才作为被替换的容器根。
    public var spareGroup: String?
    /// 是否允许在直接授权失败时退到参数化 swap（默认关，诊断页手动开）。
    public var allowContainerRootSwap: Bool
    /// 直接 PhotosFileProvider 授权的超时（秒）。
    public var grantTimeout: TimeInterval

    public init(activeGroup: String, spareGroup: String?, allowContainerRootSwap: Bool = false, grantTimeout: TimeInterval = 12) {
        self.activeGroup = activeGroup
        self.spareGroup = spareGroup
        self.allowContainerRootSwap = allowContainerRootSwap
        self.grantTimeout = grantTimeout
    }

    /// WeSum2 默认配置（与 Wesum2.entitlements 一致）。
    public static let wesum2 = AccessConfig(
        activeGroup: "group.com.quan.wesum2",
        spareGroup: "group.com.quan.wesum2.spare"
    )
}

/// 授权结果的描述性信息（诊断/日志）。
public struct GrantDiagnostics: Sendable, Codable {
    public let requestedPath: String
    public let resolvedPath: String
    public let tokenClass: String
    public let route: String          // "photos-direct" / "container-root-swap" / "legacy-cache-symlink"
    public let attempts: Int
    public let elapsed: TimeInterval
    public let log: [String]
    public init(requestedPath: String, resolvedPath: String, tokenClass: String, route: String, attempts: Int, elapsed: TimeInterval, log: [String]) {
        self.requestedPath = requestedPath; self.resolvedPath = resolvedPath; self.tokenClass = tokenClass
        self.route = route; self.attempts = attempts; self.elapsed = elapsed; self.log = log
    }
}
