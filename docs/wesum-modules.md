# 旧 Wesum（WQSummary）模块盘点与移植对照（P0-1）

来源：`ref/wqsummary`（`jinquanlun/WQSummary`，v1.0.4 / `ddea6b3`）。行号以该 clone 为准。
旧工程：Swift 5 + SwiftUI，XcodeGen（`project.yml`），单一 target `WQSummary`，bridging header `Sources/Bridge.h`，GPL-3.0。无 SPM 包、无测试。

---

## 1. 每个文件职责

### 1.1 访问层（依赖 worse_query，必须重写）

| 文件 | 行数 | 职责 | 依赖 |
|---|---|---|---|
| `WeChatAccess.swift` | 369 | 通过 WCSandbox 对所有微信容器（含多开）授权，枚举账号目录（`WCDB_Contact.sqlite` 所在目录），`scanIntoTempSnapshot` 复制 `WCDB_Contact.sqlite` / `message_*` / `WCDB_Session.sqlite` / `OpenIMContact.sqlite` ±wal/shm 到 tmp；`readChatImages` 直接读 `<accountDir>/Img/<chatMD5>/<localID>.pic*`；`Status` 诊断 | `WCResolvedAppGroup/WCWeChatApps/WCGrantAccess/WCReleaseAccess`（Vendored/WCLab）、`AppError` |
| `Snapshot.swift` | 205 | 双模式目录：`liveDir`（临时副本，进后台即清）或 `importedDir`（`Application Support/snapshot` 持久化导入兜底）。`scanLive` 调 WeChatAccess；`importFiles` 支持 `.sqlite`/`-wal`/`-shm`/`.zip`（用 `MiniZip` 解），对导入副本做 `PRAGMA wal_checkpoint`；`messageFiles()` | WeChatAccess、MiniZip、SQLDB |
| `Vendor/WCLab/worse_query.{h,m}` | — | 旧机制核心：class 7 group 查询 + `Library/Caches` symlink（flags `0x8000000000` / alt `0x800000000`）→ consume type3 scope；`worse_query_release` | container_manager 私有 API |
| `Vendor/WCLab/WCSandbox.{h,m}` | — | App Group 解析（entitlement → 内嵌签名）、逐组逐 flag 授权、微信 app 枚举（LaunchServices → SpringBoardServices → 绕过沙盒直接列 → LS 数据库 `WCLSParser`）、`WCWeChatApps` 按安装包名认微信（多开） | worse_query、WCLSDatabase、objc runtime |
| `Vendor/WCLab/WCLSDatabase.{h,m}`, `WCLSParser.{h,m}` | — | 直接解析 LaunchServices `.csstore` 数据库（移植自 GestaltX） | 仅当 LS 列举失败时 |
| `Sources/Bridge.h` | 4 | bridging header：引入三个头文件 | — |
| `Sources/Vendor/WCLab/WCLSDatabase.h` 等 | — | 同上 | — |

> 旧 `WCSandbox.m` 里的 `WCExptDirectoriesInContainer`、`WCSetCacheFilesLocked`（mmexpt 实验表解锁）等能力与「读聊天」无关，Wesum2 **不移植**。

### 1.2 数据解析层（纯逻辑，可移植）

| 文件 | 行数 | 职责 | 主要符号 |
|---|---|---|---|
| `WeChatParser.swift` | 531 | 手写 Protobuf length-delimited 读取；`parseRemark`（备注）、`parseChatRoom`（群名+成员 XML）；`MessageCleaner`（消息类型、appmsg XML 清洗、链接提取、`mergeConsecutive`）；`ZstdHelper`-外置 | `ProtobufReader`、`WeChatContactParser`、`MessageCleaner`、`RoomDataXMLParser`、`AppMsgXMLParser` |
| `ZstdHelper.swift` | 67 | 封装 `wq_zstd_*`：`is_frame` / `dict_id` / `decompress`；返回 `.text/.needsDictionary(id)/.failed` | `ZstdHelper` |
| `Vendor/zstd/wq_zstd.{c,h}`、`zstddeclib.c` | ~3KB / 大文件 | 单文件 zstd 解压库（Facebook zstd，BSD/GPLv2），导出 `wq_zstd_*` | 原样保留 |
| `SQLDB.swift` | 163 | sqlite3 C API 薄封装：exec/query/bind、表名、列名、类型读取；`AppError` | `SQLDB`、`AppError` |
| `ChatRepo.swift` | 796 | 读联系人（`Friend` 表 + Protobuf 备注 + 标签表 + `OpenIMContact`），`listChats`（遍历 `message_*.sqlite` 的 `Chat_<md5>` 表），`messages`（按时间/`LocalID` 过滤，`WCDB_CT_Message` zstd 解压，改走缓存），`enrichImagesWithOCR`，`diagnostics` | `ChatItem`、`Msg`、`Contact`、`ChatRepo` |
| `MiniZip.swift` | 99 | 纯 Swift zip 解析（只做 stored/deflate 读取），给导入 `.zip` 用 | `MiniZip` |
| `ImageOCR.swift` | 60 | Apple Vision `VNRecognizeTextRequest`，本地离线，取 `zh-Hans/zh-Hant/en-US`，maxChars | `ImageOCR` |

### 1.3 存储层

| 文件 | 行数 | 职责 |
|---|---|---|
| `LocalStore.swift` | 1458 | 单例 `LocalStore`，SQLite 本地库：迁移、`ChatMeta`（自定义名/分组/置顶/隐藏/专属提示词/日报模式/模型覆盖）、缓存会话列表、缓存消息（保留天数）、消息搜索（关键词）、OCR 映射、watermark（增量分析游标）、todos / inspirations / summaries 的 CRUD 与去重、`SummaryDigest`（日报结构，含 `toMarkdown`/`toHTML`）、`SummaryRecord`、`StorageBreakdown`、统计清理。`@Published` 无 — 纯同步 |
| 数据模型（同文件） | — | `PipelineKind`、`ChatCategory`、`ReportMode`、`ChatMeta`、`Watermark`、`TodoItem`、`TodoPriority/Status`、`InspirationCard`、`SummaryDigest`（Topic/ResourceItem/ImportantMessage/DialogueQuote/QAPair/SpeakerStat/NightOwl/WordItem）、`SummaryRecord` |

### 1.4 AI 管线

| 文件 | 行数 | 职责 |
|---|---|---|
| `DeepSeek.swift` | 577 | `Keychain`（service `WQSummary`）、`LLMProfile`（baseURL/model/temperature/maxTokens/supportsJSONMode/customHeaders）、`LLMPreset`、`LLMConfigStore`（profiles 存 UserDefaults，key 存 Keychain，`llm_api_key_<id>`）、`DeepSeekClient`（OpenAI `/v1/chat/completions` + `/v1/models` 拉取、`chat`、`chatJSONObject`、URLSession）、`FlexibleJSON`（宽松取值、`repairTruncatedJSON`） |
| `Pipelines.swift` | 965 | `AnalysisRange`/`MessageCapOption`/`AnalysisOptions`、`ChatSessionStats.compute`（**本地精确统计**：活跃人数、时间跨度、话唠榜、熬夜冠军 23:00–06:00）、`Pipelines.prepareUnified`（按窗口筛消息、分块 ≤14000 字符、OCR、估算）、`runUnified`（**单次请求联合提取** 日报+待办+灵感；简化/完整双模式；per-chat 模型/提示词覆盖；`parseDigest`；`attachDeterministicStats`） |
| `QAEngine.swift` | 297 | `QAKeywordExtractor`、`QAScope`（全局 / 单会话）、`QAEngine.scopeStats`、`ask`：本地 `LocalStore.searchMessages` 检索 + 摘要/灵感上下文 → 模型回答 + `QACitation`；可存为灵感 |
| `NotificationManager.swift` | 53 | `UNUserNotificationCenter` 待办到期本地通知（schedule/cancel） |

### 1.5 App 层与 UI

| 文件 | 行数 | 职责 |
|---|---|---|
| `WQSummaryApp.swift` | 50 | `@main`，5 Tab（会话/待办/灵感/日报/设置），外观 `AppAppearance`，后台清 live 快照 |
| `AppModel.swift` | 210 | `@MainActor ObservableObject` 全局状态：chats/selected/todos/inspirations/summaries、同步微信、增删改查转发 LocalStore |
| `Views/Theme.swift` | 410 | `AppAppearance`、`WQTheme` 颜色/字体、卡片修饰、徽章、头像、Markdown 渲染块、热力条 |
| `Views/ChatsView.swift` | 1594 | 会话列表、搜索/分组、多选同步与分析 sheet（`UnifiedAnalysisSheet`）、会话工作区/自定义编辑 sheet、配置 sheet |
| `Views/SummariesView.swift` | 671 | 日报列表与详情（Markdown/HTML 导出） |
| `Views/TodosView.swift` | 356 | 待办列表、详情、提醒设置 |
| `Views/InspirationsView.swift` | 375 | 灵感卡片墙、编辑 |
| `Views/QAView.swift` | 575 | 问答面板（全局/单会话）、引用、存灵感 |
| `Views/SettingsView.swift` | 636 | 模型配置增删改（`LLMProfileEditorSheet`）、默认分析偏好、外观、存储、诊断 |
| `Assets.xcassets` | — | App 图标 |

---

## 2. 移植判定表

| 旧文件 | 去向（Wesum2） | 判定 | 理由 / 改造点 |
|---|---|---|---|
| `WeChatAccess.swift` | `Packages/WeChatData`（容器发现） | **重写** | 授权全部改走 `ContainerAccess`；容器发现按 P0-2 结论（`Data/Application` 枚举 + `MCMMetadataIdentifier`）+ 旧 iOS 路径兜底；`findAllAccounts` 的目录探测逻辑（`Documents`/`Library/WechatPrivate`/`Library/Caches`/`Library` + `DB` + 递归兜底）直接移植为对 `ContainerScope` 的 list 调用 |
| `Snapshot.swift` | `Packages/WeChatData` | **重写接口，保留策略** | 去掉静态全局可变状态（Swift 6 并发）；`ChatDataSource` 实现内做「复制 sqlite±wal±shm → tmp 只读打开」；导入模式保留 |
| `Vendor/WCLab/*` | —（不拷贝） | **废弃** | `worse_query` 在 27.3.1 失效；WCSandbox 的 LS 枚举不再需要（改走 scope 列目录 + metadata plist）；`WCLSDatabase/WCLSParser` 不移植 |
| `WeChatParser.swift` | `Packages/WeChatData` | **可移植** | 纯 Foundation；补中文注释与 `Sendable` 标注；类型改 `public` |
| `ZstdHelper.swift` | `Packages/WeChatData` 或 App `Vendor/zstd` | **可移植** | 与 `wq_zstd` 一起；C 代码保持不变，桥接层放 `Packages/WeChatData`（或单独 `CZstd` target） |
| `Vendor/zstd/*` | `Sources/Vendor/zstd/` | **原样保留** | 保留 LICENSE 与出处说明 |
| `SQLDB.swift` | `Packages/WeChatData`（只读） + App 本地存储（读写） | **拆分移植** | 读微信快照用只读打开（`SQLITE_OPEN_READONLY` + immutable 可选）；本地库用读写；加 `Sendable`/actor 边界 |
| `ChatRepo.swift` | `Packages/WeChatData` | **重写** | 实现冻结协议 `ChatDataSource`（`accounts/contacts/messages/chatImages`）；`listChats`、`loadContacts`、`messages`、`readChatImages` 读逻辑移植；`Msg`/`ChatItem`/`Contact` 转成 `ChatMessage`/`ChatAccount`/`ChatContact` 公开类型；OCR 属于 App 层（Vision 不在数据包） |
| `MiniZip.swift` | `Packages/WeChatData` | **可移植** | 手动导入 `.zip` 兜底 |
| `ImageOCR.swift` | App `Core/ImageOCR.swift` | **可移植** | 纯本地 Vision；保持离线 |
| `LocalStore.swift` | App `Core/LocalStore.swift` | **重写** | 保留全部表结构与语义（迁移 SQL 可复用）；改为 `actor` 或 `@MainActor`；补批量写入；数据目录放本 App 活跃 App Group 以便扩展与数据自保 |
| 数据模型（`LocalStore.swift` 内） | App `Core/Models.swift` | **可移植** | `Codable`/`Sendable`；`SummaryDigest.toMarkdown/toHTML` 原样移植 |
| `DeepSeek.swift` | App `AI/` | **可移植** | `Keychain` service 改为新 bundle 前缀；`LLMProfile` 等保留；`DeepSeekClient` 补 `Sendable`；网络层标注 `@unchecked Sendable` 需谨慎；不引入第三方依赖 |
| `Pipelines.swift` | App `AI/Pipelines.swift` | **可移植** | 提示词、`ChatSessionStats.compute`、`runUnified`、`parseDigest`、`attachDeterministicStats` 原样搬家；来源 `Snapshot` 的调用改走 `ChatDataSource` |
| `QAEngine.swift` | App `AI/QAEngine.swift` | **可移植** | 同上，数据来源改为 `ChatDataSource` + LocalStore |
| `NotificationManager.swift` | App `Core/NotificationManager.swift` | **可移植** | — |
| `WQSummaryApp.swift` | App `App/Wesum2App.swift` | **重写** | 新增「诊断/自检」页入口（或并入设置）；`scenePhase` 后台清理 live 临时副本 |
| `AppModel.swift` | App `Core/AppModel.swift` | **重写** | `@Observable`（iOS 17+）优先；Swift 6 严格并发；接入 `ContainerAccessKit` 与 `WeChatData` |
| `Views/Theme.swift` | App `Views/Theme.swift` | **可移植/微调** | 主题色保留白绿/黑绿，深浅模式 |
| `Views/ChatsView.swift` 等 5 个 | App `Views/` | **重写结构、可搬样式** | 页面多、耦合 `Snapshot` 静态状态；按 P2-2 重写；可复用布局代码与文案 |
| `project.yml` | 新 `project.yml` | **重写** | 加 SPM local packages、Swift 6、双 App Group + Siri entitlement、bridging header（仅 ContainerAccessKit 的 ObjC 桥接） |
| `scripts/build_ipa.sh` | 新 `scripts/build_ipa.sh` | **重写** | 适配新 bundle、SPM 包、unsigned IPA |
| `WQSummary.entitlements` | `Wesum2.entitlements` | **重写** | 两个 App Group + `com.apple.developer.siri` |

---

## 3. 关键逻辑摘录（提示给 P1/P2 实现）

- **账号目录探测**（`WeChatAccess.swift:127–170`）：基目录 `Documents`、`Library/WechatPrivate`、`Library/Caches`、`Library`，每个子目录看 `<child>/DB/WCDB_Contact.sqlite` 或 `<child>/WCDB_Contact.sqlite`（`R_OK`）；都没有则 POSIX 递归深度 10、预算 60000 条。→ 在 `ContainerScope.list` 上实现同等逻辑（以路径字符串为 key）。
- **文件清单**（`WeChatAccess.swift:257–267`）：前缀 `WCDB_Contact.sqlite`、`message_`、`WCDB_Session.sqlite`、`session`、`OpenIMContact.sqlite`，后缀 `.sqlite/.sqlite-wal/.sqlite-shm/.db/.db-wal/.db-shm`。
- **消息表**：`message_*.sqlite` 内每会话一张 `Chat_<md5(accountHash)>` 表；列含 `LocalID`、`CreateTime`（秒或毫秒由 `> 100_000_000_000` 判断，`ChatRepo.swift:580–588`）、`Message`、`WCDB_CT_Message`（压缩类型）、`Type`、`Des`、`ImgStatus`。
- **联合提取**：`Pipelines.runUnified`（`Pipelines.swift:363`）按会话循环、分块（`maxChunkChars=14_000`）多次请求同一模型，最后合并 digest；本地统计 `ChatSessionStats.compute`（`Pipelines.swift:134`）在 prompt 里作为「本地精确统计」注入，解析后再 `attachDeterministicStats` 覆盖 AI 结果。
- **缓存键**：`Snapshot.currentAccountKey` 决定 LocalStore 的缓存分区（live 账号 id 或 `"imported"`）。
- **增量游标**：`LocalStore.watermark(chatID:pipeline:)` + `afterTime/afterLocalID`。
- **OCR 触发点**：`Pipelines.prepareUnified` 中对 `Type == 3` 的图片消息调 `ChatRepo.enrichImagesWithOCR`（需读图 → 本地 Vision）；导入模式下无原图，应降级跳过。

---

## 4. 遗留风险 / 后续要验证

1. `ChatRepo` 里的表结构细节（`Friend` 表的字段名、`OpenIMContact`、标签表名、`Chat_<md5>` 命名）依赖真实微信库；P1-2 需要**合成 fixture** 覆盖这些路径，并在真机上用 `diagnostics` 输出核对。
2. 旧代码 `Snapshot` 是静态可变全局，Swift 6 严格并发下不能照搬；`ChatDataSource` 的 actor 实现要承担「一次性快照生命周期」。
3. `DeepSeekClient` 基于 `URLSession` + 逃逸闭包；迁移到 `async/await` 时要注意 `Sendable`。
4. `Pipelines` / `LocalStore` 的字符串键（UserDefaults key、表名）保持与旧版一致便于兼容，但新仓库是全新安装，不强制。
