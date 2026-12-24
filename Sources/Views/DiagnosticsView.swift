// SPDX-License-Identifier: GPL-3.0-only
//
//  DiagnosticsView.swift
//  Wesum2
//
//  开发者诊断与自检页（从主设置页隔离，保持普通设置简洁无极客黑话）：
//   - 显示访问策略（legacyCacheSymlink / containerRootSwap）与 probe 结果
//   - 显示 swap 备份与恢复状态（journal 状态、备用组是否为空、是否有残留备份）
//   - 一键自检：probe → grantScope(Data/Application) → list → 恢复（不写任何数据）
//   - 生成 DB Schema 诊断并一键复制
//

import SwiftUI
import ContainerAccessKit
import WeChatData
import CHotd0g
import Foundation

struct DiagnosticsView: View {
    @EnvironmentObject var model: AppModel
    @State private var output = "点「一键自检」或「导出 DB 结构诊断」开始。"
    @State private var running = false

    private let access = Access.containerAccess

    var body: some View {
        List {
            Section("访问策略") {
                LabeledContent("当前策略") { Text(access.strategy.rawValue).monospaced() }
                LabeledContent("活跃 App Group") { Text(Access.config.activeGroup).font(.caption).monospaced() }
                LabeledContent("备用 App Group") { Text(Access.config.spareGroup ?? "无").font(.caption).monospaced() }
                Toggle("允许 container-root swap（实验）", isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: "access.allowContainerRootSwap") },
                    set: { UserDefaults.standard.set($0, forKey: "access.allowContainerRootSwap") }))
            }

            Section("自检工具") {
                Button {
                    runSelfTest()
                } label: {
                    HStack {
                        if running { ProgressView() }
                        Text(running ? "自检中…" : "一键自检（probe → grantScope → list → 恢复）")
                    }
                }
                .disabled(running)

                Button("只读：查看备份 / journal 状态") { inspectJournal() }
                    .disabled(running)

                Button("生成 DB Schema 诊断（不含聊天内容）") {
                    Task {
                        let wc = await Task.detached(priority: .utility) { WeChatAccess.checkStatus().detail }.value
                        let schema = await Task.detached(priority: .utility) { ChatRepo.diagnostics() }.value
                        output = "-- WeChat access --\n\(wc)\n\n-- DB schema --\n\(schema)"
                    }
                }
                .disabled(running)
            }

            Section {
                ScrollView {
                    Text(output)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 280)

                Button("复制诊断日志") {
                    UIPasteboard.general.string = output
                    model.showToast("已复制诊断日志", icon: "doc.on.doc")
                }
            } header: {
                Text("输出日志")
            }
        }
        .navigationTitle("高级诊断（开发者）")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runSelfTest() {
        running = true
        output = "=== 一键自检 ==="
        Task { @MainActor in
            var lines: [String] = []
            let report = await access.probe()
            lines.append("probe: strategy=\(report.strategy.rawValue) available=\(report.available)")
            lines.append(report.detail)

            lines.append("--- backup state ---")
            for g in (ss_signed_groups() as? [String]) ?? [] {
                lines.append("group \(g) protected=\(ss_group_protected(g)) empty=\(ss_group_is_empty(g))")
                lines.append("  \(ss_backup_state(g))")
            }

            do {
                let scope = try await access.grantScope(forPath: WeChatDiscovery.dataApplicationRoot)
                let entries = try await scope.list("")
                await scope.close()
                lines.append("grantScope(Data/Application): entries=\(entries.count)")
                for e in entries.prefix(8) { lines.append("  \(e.isDirectory ? "d" : "-") \(e.name) size=\(e.size)") }

                let src = LiveWeChatDataSource(access: access, snapshotRoot: Access.snapshotRoot)
                let accs = try await src.accounts()
                lines.append("accounts=\(accs.count)")
                for a in accs { lines.append("  \(a.label) -> \(a.dbDirPath)") }
            } catch {
                lines.append("grantScope(Data/Application) 失败: \(error.localizedDescription)")
            }

            lines.append("--- recover ---")
            let healed = (access as? Hotd0gContainerAccess)?.recoverEverything() ?? [:]
            for (k, v) in healed { lines.append("restore \(k): \(v ? "ok" : "无需恢复/失败")") }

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
            s += "\n(尚无 journal 文件，说明从未触发过 swap)"
        }
        for g in (ss_signed_groups() as? [String]) ?? [] {
            s += "\n\(g): \(ss_backup_state(g))"
        }
        output += "\n=== journal / backup ===\n" + s
    }
}
