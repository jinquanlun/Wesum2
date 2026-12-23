# P0-2 真机 Spike：微信容器可达性（DemoHarness）

状态：**已构建未真机验证**。本文件记录 harness 设计、每个按钮回答的命题、判定标准；真机输出回来后把结论补进 §4 与 `grantScope(forPath:)` 草稿。

## 1. 产物

- `spike/DemoHarness/`：XcodeGen 工程（`project.yml` + `DemoHarness.xcodeproj`），Swift 6 严格并发。
- `spike/DemoHarness/dist/Wesum2Spike-unsigned.ipa`：unsigned IPA（bundle `com.quan.wesum2.spike`，arm64，iOS 17+）。
- `spike/DemoHarness/dist/DemoHarness.entitlements`：签名时需合并的 entitlements。

## 2. 签名要求（必须照做，否则第 1 步就会失败）

1. 开发者证书对应的 App ID `com.quan.wesum2.spike` 在 developer.apple.com 上勾选：
   - **App Groups**：`group.com.quan.wesum2`、`group.com.quan.wesum2.spare`（两个都要，且 spare **不能**被其他 App / 扩展使用，必须保持空）。
   - **Siri**（`com.apple.developer.siri`）——27.3+ 的 hotd0g 连接依赖它。
2. 用你的签名工具（Sideloadly / AltStore / SideStore 的自定义 entitlements 或 Xcode 自动签名）给 IPA 注入 `DemoHarness.entitlements` 里的全部内容。
   - Sideloadly：`--entitlements dist/DemoHarness.entitlements`（或 Sideloadly 的 "Enable Siri" / "Add App Group" 需手工指定两个组）。
   - AltStore / SideStore 的签名是在电脑端用 AltServer 签，需要自定义 entitlements 才能加 Siri；如果你的工具不支持额外 entitlement，就把 `project.yml` 的 team 填上后用 Xcode 直接 Run。
3. `group.com.quan.wesum2` 是本 App 的活跃组（ContainerAccessKit 的 journal 将来放这里）；`group.com.quan.wesum2.spare` 是空置备用组（只被 swap）。**spare 不要放任何数据**，否则 harness 会因「非空组」拒绝 swap（这是设计上的安全阀）。

## 3. 真机操作步骤（按顺序点，每步把输出整段发回）

| 步骤 | 按钮 | 回答的命题 | 判定标准 |
|---|---|---|---|
| 1 | 连接 + 签名组 + 父目录写权限 | ① 双 App Group + Siri 下 `hd_connect`/`hd_photos_grant` 是否生效；`hd_photos_grant(AppGroup 父目录)` 能否写父目录 | `hd_connect ok=True`；签名组列出两个；`parent grant ok=True urlMatches=True W_OK=True`；选定备用组显示 `group.com.quan.wesum2.spare` |
| 2 | 发现微信容器 | ③(a) 用 PhotosFileProvider 授权 `Data/Application` 后能否枚举 UUID 并找到 `com.tencent.xin` | 出现 `★ com.tencent.xin @ <UUID>` |
| 3 | 读微信库 | ④ 拿到容器级 scope 后能否列 `Documents`/`Library/WechatPrivate`；复制 sqlite±wal±shm 到 tmp 后 `sqlite3` 能读表名；`message_*.sqlite` 存在且 ±wal/±shm | 打印出 `WCDB_Contact.sqlite 表(...)` 与 `message_*.sqlite 表(...)`；若 `hd_photos_grant(微信容器)` 失败则命题 ③(a) 失败，转 ③(b)/(c) |
| 4 | swap 矩阵 | ② swap 目标能否改成任意路径；`part` 0..3 各自签发的 token 路径；flags `0xA300000000` 与 `0x8100000000` | 末尾有 `ok=True` 且 `tokenPath` 以目标开头、`tokenPathIsDir=True` 的行；每行后容器应为 `containerIsDir=True backupExists=False` |
| 5 | 稳定性 | ⑤ 连续 5 次 swap→恢复，inode 是否回到初始值 | 5 行全部 `恢复=True` |
| 6 | 恢复与清理 | 残留备份/临时链接 | 所有组 `backupExists=False tempFiles=[]` |

**异常处理**：如果步骤 4 跑到一半 App 被杀或崩溃，**先重新打开 App 点步骤 6**，确认 `containerIsDir=True ∧ backupExists=False` 后再继续；`ss_restore_backup` 会把 `.wesum_swap_backup_*` 合并回容器根。

**预期耗时**：步骤 4 会做最多 2 目标 × (3 part × 80 次 + 1 part × 80 次) 的尝试，每次尝试有 0–2µs×n 延迟和一次 XPC 往返，最坏约 1–3 分钟。若某个组合前 10 次都没命中，通常说明该 part 不签发目标路径，可以停止并告诉我。

## 4. 结论（真机回填，2026-12-23 设备 iOS 27.3.1）

- ① `hd_connect`/Siri 例外：**生效**。`hd_photos_grant` 返回 `token=read-write`。
- ② 容器根 swap 目标：**不再需要**。PhotosFileProvider 直接授权即为答案；参数化 swap 仍保留在
  `Hotd0gContainerAccess` 里作为默认关闭的兜底（`access.allowContainerRootSwap`）。
- ③(a) **成功**：`hd_photos_grant("/private/var/mobile/Containers/Data/Application")` → ok，可列 UUID；
  每个容器的 metadata plist 经授权后读取报 `errno=1`（EPERM），不能靠 `MCMMetadataIdentifier`；
  改用内容特征（`Documents/mmdatastorage`、`Library/WechatPrivate`）匹配到 **2 个微信容器**。
  对具体容器 `hd_photos_grant(<container>)` → ok，能列 `Documents/`、`Library/`、`Library/WechatPrivate/`（含账号哈希目录 `42f3f903…`）。
- ③(b) `hd_fid_grant` / inode sweep：未使用。
- ④ 容器级 scope 覆盖 `Library/WechatPrivate/<hash>/DB` 与 `-wal`/`-shm`：**成立**（scope 为目录级 read-write，token 路径 `.../File Provider Storage/../../../../Data/Application/<UUID>`）。
- ⑤ 5 次稳定性：直接授权无状态，无需 swap 稳定性测试。
- 关键 `hd_photos_grant` 返回示例：`ok=true url=/private/var/mobile/Containers/Shared/AppGroup/548C2821-.../File Provider Storage/../../../../Data/Application/03C64320-... token=read-write`。
- 遗留不确定：`message_*.sqlite` 的实际目录与表名在本次截图中被截断，`diagnostics` 可在真机确认；发现逻辑同时兼容
  `<hash>/DB` 与 `<hash>` 两种布局。

## 5. `grantScope(forPath:)` 草稿（待 §4 结论后定稿）

```swift
// ContainerAccessKit 草稿 —— 仅在真机确认 ③(a) 后启用此路径
func grantScope(forPath path: String) async throws -> any ContainerScope {
    // 1. 备用空组 + 父目录写权限（hd_photos_grant(AppGroup 父目录)）
    // 2. 若 path 在 /private/var/mobile/Containers 下：
    //      hd_photos_grant(path) → type3 scope 覆盖该子树 → 包成 PhotosScope
    //    （步骤 2/3 已验证该路线；swap 路线只有 part=3 命中 Library/Caches，不足以覆盖 DB）
    // 3. 否则抛 .unsupportedPath
}
```

## 6. 与 prompt 的差异说明

- harness 的 swap 实现（`Hotd0gExtra.m`）是从 `splork/CacheTokenAccess.m` 的 `MGRaceTokenForGroup` 参数化改写而来：目标不再硬编码 MobileGestalt，`part`/`flags` 可调，备份前缀改为 `.wesum_swap_backup_`，**不含** MobileGestalt 读写。
- 没有把 `hd_fid_grant` / `hd_inode_sweep` 做成按钮：它们的首次调用会触发 10 秒、120 万 inode 的 `fsgetpath` 扫描，只在 ③(a) 失败时才值得跑。`hd_inode_sweep` 已在 `Hotd0gExtra.h` 声明，下一轮可直接加按钮。
