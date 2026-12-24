// SPDX-License-Identifier: GPL-3.0-only
//
//  DiagnosticsView.swift
//  Wesum2
//
//  「诊断 / 自检」页：
//   - 显示当前数据读取策略与备用组状态
//   - 提供面向用户的连接自检与备份状态查看（详细技术日志可复制）
//   - 为实验性容器根 swap 开关增加风险提示与二次确认（反锁保护）
//

import SwiftUI
import ContainerAccessKit
import WeChatData
import CHotd0g
import Foundation

struct DiagnosticsView: View {
    @State private var output = "点击「运行连接自检」开始检查本地微信容器读取状态。"
    @State private var running = false
    @State private var allowSwap = UserDefaults.standard.bool(forKey: "access.allowContainerRootSwap")
    @State private var showSwapRiskAlert = false
    @State private var copied = false

    private let access = Access.containerAccess

    var body: some View {
        List {
            Section {
                LabeledContent("当前访问策略") {
                    Text(strategyLabel(access.strategy.rawValue))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("活跃 App Group") {
                    Text(Access.config.activeGroup)
                        .font(.caption)
                        .monospaced()
                        .foregroundStyle(.secondary)
                }
                LabeledContent("备用 App Group") {
                    Text(Access.config.spareGroup ?? "未配置")
                        .font(.caption)
                        .monospaced()
                        .foregroundStyle(.secondary)
                }
                Toggle("允许容器根交换（实验）", isOn: Binding(
                    get: { allowSwap },
                    set: { newValue in
                        if newValue {
                            showSwapRiskAlert = true
                        } else {
                            allowSwap = false
                            UserDefaults.standard.set(false, forKey: "access.allowContainerRootSwap")
                        }
                    }
                ))
            } header: {
                Text("连接方式")
            } footer: {
                Text("默认使用只读授权方式读取微信数据；仅当常规扫描失败且确认了解风险时，再开启实验性交换。")
            }

            Section("检测操作") {
                Button {
                    runSelfTest()
                } label: {
                    HStack(spacing: 8) {
                        if running { ProgressView().controlSize(.small) }
                        Text(running ? "正在检测连接…" : "运行连接自检")
                    }
                }
                .disabled(running)

                Button("查看备份与恢复状态（只读）") {
                    inspectJournal()
                }
                .disabled(running)
            }

            Section {
                ScrollView {
                    Text(output)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 240)
            } header: {
                HStack {
                    Text("详细输出")
                    Spacer()
                    Button(copied ? "已复制" : "复制") {
                        UIPasteboard.general.string = output
                        copied = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                    .font(.caption.weight(.medium))
                }
            }
        }
        .navigationTitle("诊断 / 自检")
        .navigationBarTitleDisplayMode(.inline)
        .alert("开启实验性容器交换？", isPresented: $showSwapRiskAlert) {
            Button("取消", role: .cancel) {
                allowSwap = false
            }
            Button("了解风险并开启", role: .destructive) {
                allowSwap = true
                UserDefaults.standard.set(true, forKey: "access.allowContainerRootSwap")
            }
        } message: {
            Text("该模式属于实验功能，仅用于常规授权无法发现微信数据库时。每次操作会先备份并自动恢复；若遇异常，请回到此页运行「运行连接自检」。")
        }
        .sensoryFeedback(.success, trigger: copied)
    }

    private func strategyLabel(_ raw: String) -> String {
        switch raw {
        case "containerRootSwap": return "PhotosFileProvider 直读"
        case "legacyCacheSymlink": return "旧版缓存链接（iOS 17–27.2）"
        default: return raw
        }
    }

    private func runSelfTest() {
        running = true
        output = "=== 连接自检 ==="
        Task { @MainActor in
            var lines: [String] = []
            let report = await access.probe()
            lines.append("策略: \(report.strategy.rawValue) | 可用: \(report.available ? "是" : "否")")
            lines.append(report.detail)

            lines.append("--- 备份状态 ---")
            for g in (ss_signed_groups() as? [String]) ?? [] {
                lines.append("group \(g) protected=\(ss_group_protected(g)) empty=\(ss_group_is_empty(g))")
                lines.append("  \(ss_backup_state(g))")
            }

            do {
                let scope = try await access.grantScope(forPath: WeChatDiscovery.dataApplicationRoot)
                let entries = try await scope.list("")
                await scope.close()
                lines.append("容器授权成功: \(entries.count) 项")
                for e in entries.prefix(8) {
                    lines.append("  \(e.isDirectory ? "d" : "-") \(e.name) size=\(e.size)")
                }

                let src = LiveWeChatDataSource(access: access, snapshotRoot: Access.snapshotRoot)
                let accs = try await src.accounts()
                lines.append("发现微信账号数: \(accs.count)")
                for a in accs {
                    lines.append("  \(a.label) -> \(a.dbDirPath)")
                }
            } catch {
                lines.append("容器授权失败: \(error.localizedDescription)")
            }

            lines.append("--- 残留恢复检查 ---")
            let healed = (access as? Hotd0gContainerAccess)?.recoverEverything() ?? [:]
            if healed.isEmpty {
                lines.append("无残留备份，无需恢复。")
            } else {
                for (k, v) in healed {
                    lines.append("restore \(k): \(v ? "ok" : "无需恢复/失败")")
                }
            }

            output += "\n" + lines.joined(separator: "\n")
            running = false
        }
    }

    private func inspectJournal() {
        let store = JournalStore.defaultStore(activeGroup: Access.config.activeGroup)
        let j = store.load()
        var s = "journal path: \(store.url.path)\nphase: \(j.phase.rawValue)\ngroup: \(j.group)\ncontainer: \(j.containerPath)\ntarget: \(j.targetPath)\nupdatedAt: \(j.updatedAt)"
        if let data = try? Data(contentsOf: store.url), let raw = String(data: data, encoding: .utf8) {
            s += "\n--- raw ---\n" + raw
        } else {
            s += "\n（尚无交换记录，说明从未触发过实验模式）"
        }
        for g in (ss_signed_groups() as? [String]) ?? [] {
            s += "\n\(g): \(ss_backup_state(g))"
        }
        output += "\n=== 备份与恢复状态 ===\n" + s
    }
}
