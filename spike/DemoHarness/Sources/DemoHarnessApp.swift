import SwiftUI

@main
struct DemoHarnessApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct Step: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let run: @Sendable () -> [String]
}

struct ContentView: View {
    @State private var output = ""
    @State private var running = false

    private let steps: [Step] = [
        Step(title: "1. 连接 + 签名组 + 父目录写权限",
             detail: "hd_connect / hd_identity / 签名 App Group / 选空备用组 / hd_photos_grant(AppGroup 父目录) & access(W_OK)",
             run: { Harness.basic() }),
        Step(title: "2. 发现微信容器（PhotosFileProvider）",
             detail: "hd_photos_grant(Data/Application) → 列 UUID → 读每个容器的 metadata plist 找 com.tencent.xin",
             run: { Harness.discoverWeChat() }),
        Step(title: "3. 读微信库（只读快照）",
             detail: "hd_photos_grant(微信容器) → 列 Documents/Library/WechatPrivate → 复制 sqlite±wal±shm 到 tmp → 表名",
             run: { Harness.readWeChat() }),
        Step(title: "4. swap 矩阵（目标 × part × flags）",
             detail: "对 Data/Application 与微信容器各做 part 0..3、flags 0xA300000000 / 0x8100000000(仅 part3) 的 swap；记录 tokenPath 是否落在目标内",
             run: { Harness.swapMatrix() }),
        Step(title: "5. 稳定性：连续 5 次 swap→恢复",
             detail: "用步骤 4 第一个成功组合，检查每次容器 inode 恢复一致、无残留备份",
             run: { Harness.stability() }),
        Step(title: "6. 恢复与清理",
             detail: "ss_restore_backup 所有签名组 + 清理临时符号链接",
             run: { Harness.recover() }),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section("P0-2 真机 Spike（每步执行后把输出整段发回）") {
                    ForEach(steps) { s in
                        Button {
                            runStep(s)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.title).font(.headline).foregroundStyle(.primary)
                                Text(s.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(running)
                    }
                }
                Section("输出") {
                    ScrollView {
                        Text(output.isEmpty ? "（空）" : output)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 320)
                    Button("清空输出") { output = "" }
                    Button("查看 hotd0g 日志") {
                        output += "\n── hotd0g log ──\n" + Harness.drainHotd0gLog().joined(separator: "\n") + "\n"
                    }
                }
            }
            .navigationTitle("Wesum2 Spike")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func runStep(_ s: Step) {
        running = true
        output += "\n==================== \(s.title) ====================\n"
        Task.detached(priority: .userInitiated) {
            let lines = s.run()
            let log = Harness.drainHotd0gLog()
            await MainActor.run {
                output += lines.joined(separator: "\n") + "\n"
                if !log.isEmpty { output += "-- hotd0g log (\(log.count)) --\n" + log.joined(separator: "\n") + "\n" }
                running = false
            }
        }
    }
}
