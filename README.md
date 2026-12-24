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
- 一次请求联合提取：群聊日报（热点、资源、重要消息、金句、Q&A、已拍板决策、未决分歧、词云，支持吸顶目录跳转、一键转灵感/转待办与生成分享长图）+ 待办（AI 待确认收件箱、快捷提醒、完成/删除 4.5 秒撤销）+ 灵感笔记
- 独立「问答」Tab：多轮对话持久化、未缓存群聊按需静默拉取、点击引用角标直达原群前后文上下文
- 非阻塞后台分析：一键更新重点关注直接后台运行，顶部实时进度胶囊可随时停止，不锁屏；首次启动 3 步配置向导
- 真实微信头像同步：优先直读微信本地容器 `HeadImg`（离线、含群九宫格），辅以 `dbContactHeadImage` 兜底持久化展示
- 启动自动静默更新与推送：支持设置间隔（6h / 12h / 24h）打开 App 自动提炼重点关注并发送本地通知、每日定时提醒
- 富媒体解析与省 Token 引擎：离线读取微信 PDF / Word / Excel / PPT / TXT（扫描版 PDF 自动走 Apple Vision OCR）+ 可选抓取网页/公众号正文；内置静态 Prompt 缓存复用、水词折叠、本地 `NLTokenizer` 词云、长昵称短代号与低信号闲聊跳过（可省 55%~75% Token）
- 通用 OpenAI `/v1` 兼容多模型配置（`/models` 拉取、渐进披露高级参数），API Key 只进 Keychain
- 本地 Apple Vision 图片 OCR、手动导入 `.sqlite`/`.zip` 兜底、原生左/右滑手势与单会话专属规则
- 全新极简白绿 / OLED 黑绿视觉与原生 App 图标；右上角齿轮「设置 → 高级诊断（开发者）」隔离底层自检日志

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
