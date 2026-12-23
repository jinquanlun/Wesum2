# Wesum2（Wesum）— 本地微信聊天 AI 日报 / 待办 / 灵感 / 问答（iOS 17+，iOS 27.3.1 可用）

在旧版 **Wesum（WQSummary，v1.0.4）** 基础上重写：数据访问层从 `worse_query`（27.3 起被修补）换成
`huami1314/splork`（基于 `lostfnm/hotd0g`）的 PhotosFileProvider 路线，其余解析、统计、AI 管线、UI 沿用。

## 直接下载（无需编译）

前往 [Releases](https://github.com/jinquanlun/Wesum2/releases/latest) 下载：

- `Wesum-unsigned.ipa`（需自行签名）
- `Wesum2.entitlements`（签名时要合并的两个 App Group + Siri）

签名要求见下方「签名要求」。环境：iOS 17+；本次发布在 iOS 27.3.1 真机验证了数据访问链路。

## 功能

- 直接读取 iOS 27.3+ 微信容器：`Library/WechatPrivate/<账号哈希>/DB/WCDB_Contact.sqlite` 与 `message_*.sqlite`（只读快照，含 `-wal`/`-shm`）
- 解析 Protobuf（备注/群名/群成员）、`OpenIMContact`、微信标签、Zstd 压缩消息（`WCDB_CT_Message`）
- 本地精确统计：活跃人数、时间跨度、话唠榜、熬夜冠军（23:00–06:00）
- 一次请求联合提取：群聊日报（热点、资源、重要消息、金句、Q&A、已拍板决策、未决分歧、词云）+ 待办（本地通知）+ 灵感票根；简化/完整双模式；任意历史/自定义日期区间
- 通用 OpenAI `/v1` 兼容多模型配置（`/models` 拉取、Temperature、Max Tokens、`response_format` 开关、自定义请求头），API Key 只进 Keychain
- 本地缓存 AI 问答（全局 / 问本群）、本地 Apple Vision 图片 OCR、手动导入 `.sqlite`/`.zip` 兜底
- 会话自定义配置（显示名、分组、专属模型/提示词/日报模式）、浅色/深色主题
- 「设置 → 诊断 / 自检」页：访问策略、probe 结果、swap 备份/恢复状态、一键自检

## 签名要求（必须保留，否则无法直读微信容器）

`Wesum2.entitlements`：

```xml
<key>com.apple.security.application-groups</key>
<array>
  <string>group.com.quan.wesum2</string>
  <string>group.com.quan.wesum2.spare</string>
</array>
<key>com.apple.developer.siri</key><true/>
```

- 需在 developer.apple.com 为 App ID `com.quan.wesum2` 勾选 **App Groups（两个，均由本账号独占，spare 保持为空）** 与 **Siri**。
- 用 Sideloadly / AltStore / SideStore 等工具签名时，将 `Wesum2.entitlements` 的全部内容合并进签名。
- 签名后若「设置 → 扫描微信」找不到容器：先看「设置 → 诊断 / 自检」页的 probe 结果；确认签名带了上面三项。

## 构建

```bash
./scripts/build_ipa.sh          # 输出 ./Wesum-unsigned.ipa（bundle id com.quan.wesum2，显示名 Wesum）
```

环境：macOS + Xcode 27+；可选 `brew install xcodegen`（仓库已提交 `Wesum2.xcodeproj`）。

## 版本矩阵

| 系统 | 数据访问 | 说明 |
|---|---|---|
| iOS 17 – 27.2 | `legacyCacheSymlink`（`worse_query` class7/part3） | 理论兼容；本机未测 |
| iOS 27.3+（含 27.3.1） | `containerRootSwap` 策略族：PhotosFileProvider 直接授权（主）+ 参数化容器根 swap（可选，默认关闭） | 27.3.1 真机已验证可授权微信容器并列出 Documents/Library/WechatPrivate |

## 目录

```
Wesum2/
├── project.yml / Wesum2.xcodeproj     XcodeGen 工程
├── Wesum2.entitlements                两个 App Group + Siri
├── scripts/build_ipa.sh               一键 unsigned IPA
├── Packages/
│   ├── ContainerAccessKit/            唯一碰 hotd0g/splork/worse_query 的包
│   └── WeChatData/                    容器发现 + 快照 + SQLite/Protobuf/Zstd 解析
├── Sources/                           App 本体（SwiftUI）
│   ├── App/ Core/ AI/ Views/
├── docs/                              机制文档、spike 记录、测试清单
└── spike/                             P0-2 真机 harness（历史产物）
```

## 许可与致谢

- 本项目整体 **GPL-3.0-only**。
- 数据访问层：`lostfnm/hotd0g`（Simon Münch，GPL-3.0）、`huami1314/splork`（GPL-3.0）、`forcequitOS/worse_query`（Taj C，GPL-3.0）、`huami1314/GestaltX`（GPL-3.0）。
- Zstd 解压：Facebook Zstandard（BSD-3-Clause / GPLv2），`Packages/WeChatData/Sources/CZstd/LICENSE`。
- 旧版 Wesum（WQSummary）与 WCLab 原作者的解析、提示词与 UI 设计。
- 不包含任何遥测、上报、云端代理；不含 MobileGestalt 修改功能。

## 隐私

- 聊天数据库只在本 App 临时目录做只读副本，进后台即删；API Key 只存 Keychain。
- 只有点击「分析 / 提问」时才向用户配置的模型接口发送清洗后的文本；OCR 完全本地。
