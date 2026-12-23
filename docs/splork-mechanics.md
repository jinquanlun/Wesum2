# splork 机制侦察（P0-1）

来源：`ref/splork`（clone 自 `huami1314/splork`，HEAD 即本次 clone 的默认分支），文件行号以该 clone 为准。
上游：`lostfnm/hotd0g`（Hotd0gShim.h/.m），`forcequitOS/worse_query`（Taj C），`huami1314/GestaltX`。全部 GPL-3.0-only。

> 结论分两类：**源码事实**（有行号）与 **推断/待真机验证**（标 ⚠️）。P0-2 真机 spike 逐条核验。

---

## 1. 文件分工

| 文件 | 行数 | 作用 |
|---|---|---|
| `splork/Hotd0gShim.h` | 45 | 暴露 `hd_*` C API（第 29–44 行） |
| `splork/Hotd0gShim.m` | 1292 | XPC 连接、bookmark 伪造、PhotosFileProvider 穿越、fid= 路线、只读文件原语 |
| `splork/CacheTokenAccess.h/.m` | 33 / 1122 | 在 hotd0g 之上做 MobileGestalt 缓存读写（本项目的 swap 逻辑只在这里） |
| `splork/ContentView.swift` | 202 | 演示 UI；`inLiveContainer` 判定（第 27–31 行）；reach 按钮（第 71–83 行） |
| `splork/README.md` | — | 机制说明与签名要求 |

`CacheTokenAccess.m` 内部全部 `static`，只导出 4 个 `hd_cache_*` 函数（`CacheTokenAccess.h` 第 25–28 行）。**本项目不链接 CacheTokenAccess.m**，只借用它的 swap 时序与安全判定思路，写入 `ContainerAccessKit` 的 Swift 实现。

---

## 2. `hd_*` API 逐个说明

所有返回均为 `NSDictionary`；下列键名来自源码字面量。

### 2.1 `hd_set_logger(void (^)(NSString *))` — Hotd0gShim.h:29，实现 :80
- 设置日志回调；`L()`（:82）同时 `fprintf(stdout)`、`NSLog`、调回调。
- 注意：回调在**后台线程**被调用（XPC 回调线程 / 竞态查询线程），UI 层必须自行切主线程。

### 2.2 `hd_connect()` — :309
- `dlopen` VoiceShortcuts / LinkServices / LinkMetadata / WorkflowKit / FileProvider（:288–300）。
- 建 `NSXPCConnection` 到 `com.apple.siri.VoiceShortcuts.xpc`（:327），interface 优先用真实的 `VCVoiceShortcutManagerXPCInterface` 协议（:330–336），否则用本地 `HDVoiceShortcuts`（:47–52）。
- **跳过**受 VCAccessSpecifier 门控的 `getVoiceShortcutsWithCompletion:`（:348–353），直接 `resume`。
- 重复调用安全：已有 `gProxy && gConn` 时复用（:317–322）。
- 返回：`ok`、`protocolReal`、`control`（"reused"/"skipped"）、`shortcutCount`(-1)。
- 失败模式：无 NSXPCConnection（不会发生）；⚠️ 真机 27.3 上若缺 Siri/VoiceShortcuts 例外，连接本身可能 resume 成功，但第一次 `resolveBookmarkData:` 才被拒（README 第 77–79 行；ContentView 第 138 行只打印 proxy error）。**probe 必须发一次真实 resolve 才能判断是否生效。**

### 2.3 `hd_grant(NSString *path)` — :359「the bug」
- 流程：先 `hd_status(path)`；路径 `lstat` 不到 → 直接返回 `stage:lstat`（errno=2 表示 UNTESTED 而非拒绝，:381–389）。
- 对 path 调 `bookmarkDataWithOptions:0`（:392–398）；失败返回 `stage:bookmark`（沙盒内对跨容器路径通常 NSCocoaError 260）。
- 调 `resolveBookmarkData:`，KVC 取 wrapper 的 `scope`、`url`（:403–415），8 秒超时（:418）。
- token 里字符串判断 `com.apple.app-sandbox.read-write` > `read` > `exception`（`TokenClass` :273–285）。
- `sandbox_extension_consume` 得到 handle（:439），返回 `ok/stage/resolvedPath/tokenClass/tokenBytes/handle/gainedAccess/tokenPreview/before/after`。
- **局限**：只能授权「本 App 能 lstat 且能建 bookmark」的路径；对沙盒里看不到的微信容器路径直接 UNTESTED。⚠️ 不能作为直达微信的主路线，但**对已能看见的路径（本 App 自己的 App Group）可用**。
- **副作用**：handle 由调用方负责 `sandbox_extension_release`（shim 里没有 expose release；用 `dlsym(RTLD_DEFAULT, "sandbox_extension_release")` 或直接声明）。不释放 = 扩展泄漏。

### 2.4 `hd_status(path)` — :164
- 只读 `lstat/stat/access(R_OK/W_OK)/opendir 计数`；**不写任何东西**。
- 返回：`exists/errnoValue/isDir/readable/writable/listable/entryCount/size/modeString/uid/gid/mtime`。
- `writable` 只是 `access(W_OK)`，可作为「已拿到 read-write scope」的弱证据。symlink 会解引用判断 `isDir`，但 `modeString` 是链接本身的。

### 2.5 `hd_list(path)` — :166
- `opendir` 一层；每项 `name/path/isDir/isLink/linkTarget/linkIsDir/size/mode/modeString/uid/gid/mtime/readable/writable/statted`。
- 返回 `ok/complete/skippedNames/errnoValue/entries`；目录在前，按本地化比较排序（:228–234）。
- 失败：`ok=NO` + `errnoValue`。**不递归**。

### 2.6 `hd_read(path, offset, maxBytes)` — :240
- `open O_RDONLY` → `fstat` 得 `size` → `lseek` → 单次 `read(maxBytes)` → close。
- 返回 `ok/errnoValue/size/data`。单次 read 可能短读，**调用方需按 offset 循环**。

### 2.7 `hd_identity()` — :466
- 返回 `machine/os/build/bundleID/pid/uid`。只读，用于诊断页。

### 2.8 `hd_photos_grant(path)` — :1265 **（P0-2 关键）**
- 把 `path` 转成相对**PhotosFileProvider 域**的 `fp:` item 字符串，注入 carrier bookmark 的 `0x2070` 记录（`RebuildWithKey` :658），再调 `resolveBookmarkData:` 换取带 scope 的 wrapper；随后 `ConsumeScope` 消费（在 `ReplyShapeResolveWithReplyTimeout` :1139 内），并实际 `open()` 一次目标验证。
- 路径规则（:1271–1284）：
  - `Media` 子树：item = `../../../../../Media<rest>`
  - `Containers` 子树：item = `../../../../<rest>`（比 Media 少爬一级）
  - 其他路径 → `ok:NO error:"path must be under .../Media or .../Containers"`
- ⚠️ **只接受 `/private/var/mobile/Media/**` 与 `/private/var/mobile/Containers/**`**。`/private/var/containers/Shared/SystemGroup/...`（小写 containers）不在范围内 —— 那正是 CacheTokenAccess 用 legacy 路线的原因。
- carrier bookmark 来自 `Library/Mobile Documents/com~apple~CloudDocs`（`FPCarrier` :877–894），且先 `hd_grant` 了 `/private/var/mobile/Library/Mobile Documents`。
- 返回：`ok/state(error|wrapper|refused|timeout)/url/urlMatches/afterOpenError/afterInode/newOpenAccess/tokenClass/tokenBytes/...`。
- **已验证的历史用法**：`ContentView.reachContainers()`（:113–118）用 `hd_photos_grant("/private/var/mobile/Containers/Data/Application")` 声称可遍历到所有 App 容器。⚠️ 是否在 27.3.1 上仍成立是本项目 P0-2 命题 ③(a) 的核心。
- scope 语义：type3 目录级 read-write，**覆盖该子树**（README 第 43–46 行；⚠️ 是否覆盖子目录下的 `-wal`/`-shm` 与 `Img/` 需真机验证）。

### 2.9 `hd_fid_grant(path)` — :977 **（LocalStorage 路线）**
- `LocalStorage` provider 的 `fid=<inode>` 命名空间；inode 来源三级：sweep 缓存 map → `lstat(path)` → 逐级 `GrantFid` 走（`ResolveInodeByWalk` :1009–1064）。
- 首次调用会触发 `hd_inode_sweep(1_200_000, 10)`（:956），**耗时可达 10 秒、遍历 120 万 inode**，务必只在诊断/spike 里调且带超时。
- scope 在 `ProbeProviderDomain` 内部已消费，返回只是描述（`resolved/tokenClass/tokenBytes/writable/entries/stage/detail`），没有 handle 可释放 → 扩展留到进程结束。
- ⚠️ 只能解析 sweep 可见的 inode；对藏在沙盒后的微信容器路径能否成功待验证。

### 2.10 `hd_inode_sweep(maxInodes, seconds)` — :792
- 注意：**未在 `Hotd0gShim.h` 声明**（只有 .m）。Swift 侧要用需自行 `extern` 或改头文件（ContainerAccessKit 内做）。
- `SYS_fsgetpath` (557) 遍历 inode，分类到「other apps' data containers / app groups / user Media …」，返回 `paths[{ino,path,accessible}]`。
- ⚠️ 这是「不靠 swap 就拿路径清单」的备选：能给出 `Data/Application/<UUID>` 列表，但 `accessible=false` 不代表读不到（要先拿 scope）。

---

## 3. iOS 27.3+ 的 swap 时序（CacheTokenAccess.m）

### 3.1 版本分派（:338–340, :836–839）
```
needRace = (os.major > 27) || (os.major == 27 && os.minor >= 3)
```
27.3.1 → `race` 模式。旧模式（<=27.2）见 §4。

### 3.2 可用/受保护 App Group 判定（:357–411, :263–336）
- `MGUsableAppGroups()`：先 `SecTaskCopyValueForEntitlement(com.apple.security.application-groups)`，失败再解析 `embedded.mobileprovision` 的 plist 文本；只留 `group.` 前缀且 `containerURLForSecurityApplicationGroupIdentifier` 存在的。
- `MGProtectedAppGroup(group, container)` 返回 YES 的情形：
  1. group 名含 `livecontainer`；
  2. 非 LiveContainer 环境但 group 名含 `sidestore` 或 `altstore`（:266–267）；
  3. 等于 LiveContainer 当前活跃组（`LCSharedUtils.appGroupID`，:231–240）；
  4. 容器路径等于/位于 `lcAppGroupPath` 内（:242–249）；
  5. 容器路径包含本 App 的 `NSHomeDirectory()` 或 `bundlePath`（:277–282）；
  6. 根下有 `LiveContainer`/`Apps`/`Database` 目录（:285–287）；
  7. `Library/Preferences/*.plist` 含 `LCCertificateData`/`LCCertificatePassword`（:251–261, :289–298）；
  8. LiveContainer 下根条目除 metadata/`GestaltX`/`Splork` 外还有任何非空内容（:300–332）。
- LiveContainer 检测 `MGLiveContainerDetected`（:223–229）：`getenv("LC_HOME_PATH")`、`NSClassFromString("LCSharedUtils")`、`NSUserDefaults.responds(lcAppGroupPath)`。
- **对 Wesum2 的结论**：我们的「备用组」判定要更严 —— 除了不活跃，还必须**为空**（见 §3.4）。splork 的 `MGProtectedAppGroup` 只保护别人，不检查「空」，我们在 P1-1 自己加。

### 3.3 race 的前置：拿到父目录写权限（:865–875）
1. `hd_photos_grant("/private/var/mobile/Containers/Shared/AppGroup")` → 拿到覆盖 AppGroup 父目录的 scope（`info[parentGrant]`）。
2. `MGTestParentWrite`（:413–425）：在父目录建一个指向 `/private/tmp` 的临时 symlink 再 `unlink`。成功才 `canRace=YES`。
   - ⚠️ 这一步是**真写**（建+删一个 symlink，名字 `.mgpoc_perm_<pid>`）。Wesum2 的 probe 应避免写，或只在自检时做一次并记录。
3. `MGRecoverPendingSwapBackups()`（:563–572）：扫父目录里 `.splork_swap_backup_*`，自动恢复上次崩溃残留。

### 3.4 单次竞态 `MGRaceTokenForGroup`（:594–757）
对每个 safe group 依次尝试：
1. 双重 `MGProtectedAppGroup` 校验（组名、容器）。
2. `MGRestoreSwapBackup(container)`：有残留备份先合并恢复（:519–554）。
3. `MGRecoverStaleCachesBackup`：清理 legacy 路线的 `.mgpoc_bak`。
4. 最多 **120 次尝试**，第 `attempt` 次延迟 `delay = attempt*2 + rand(0..1)` 微秒（扫 0–240µs）：
   - 校验 `container` 当前必须是**真实目录**（不是链接）。
   - `MGEnsureRealCaches(container)`：确保 `Library/Caches` 是真实目录（若残留 symlink 就删掉重建）。
   - 在父目录建临时 symlink `.splork_sw_<pid>_<attempt>` → **`kMGContainer`**（:20–21，硬编码 MobileGestalt 容器）。
   - 启线程 `MGQueryThread`（:436–476）：`container_query_create` → class 7 → group_identifiers=[group] → part=3 → flags=**0xA300000000** → `iterate_results_sync`，同时记下每个结果 `container_object_get_path` 和 `container_copy_sandbox_token`，并记 `gRaceStart`。
   - 主线程自旋等到 `gRaceStart + delay`，`rename(container → backup)`，`rename(symlink → container)`（:642–655）。
   - `pthread_join`，等 daemon 完成查询。
   - 清理：若是链接则 `unlink(container)`，`MGRestoreSwapBackupQuiet(container)` 把 `backup` 目录换回来。任何清理失败 → 返回 -1 并**保留 backup**（:684–686）。
   - 校验 container 已恢复为真实目录。
   - 成功判据：某个 token 字符串包含 `systemgroup.com.apple.mobilegestaltcache`（:710），且 token 的路径段（`MGTokenPath` :105–110，取第一个以 `/` 开头的 `;` 分段）以 `kMGCaches` 为前缀（:718）。才 `consume` 返回 handle。
   - 若 verify miss（daemon 在 rename 前就校验了组）：不移动容器直接重试；必要时重新解析容器路径（:738–753）。
5. 名次：`safeGroups.firstObject`（:864）。

**时序要点（从代码读出）**：
- `part=3` 让 containermanagerd 以 `Library/Caches` 为 base path 签发 token ⇒ 拿到的是 `<resolved container>/Library/Caches` 的沙盒扩展。
- 竞态窗口是「daemon **verify 完成**（确认 group 存在、检查 class 权限）之后、**编码 token 路径**之前」。rename 掉 container 并用 symlink 占据同路径，daemon 后续按路径 `realpath`/`canonical` 生成 token 时就落到了 symlink 目标上。
- `0xA300000000` = type3 + includePath + includeInfo + includeCreator（源码注释 :609）。
- 因为 symlink 指向哪个容器，token 就和那个容器绑定 —— **把 `kMGContainer` 换成任意目标路径，token 就指向目标的 `Library/Caches`**（⚠️ 但只到 `Library/Caches`，见 §6 命题 ③ 的影响）。

### 3.5 备份与恢复（:513–554）
- 备份位置：`<AppGroup 父目录>/.splork_swap_backup_<container 的 lastPathComponent>`，即和容器同级、同卷，`rename` 原子。
- 恢复 `MGRestoreSwapBackupInternal(container)`：
  - 备份不存在 → 视为无需恢复，返回 YES。
  - 备份不是目录 → NO。
  - container 当前是 symlink → `unlink`。
  - container 不存在 → `rename(backup → container)`。
  - container 是真实目录 → `MGMergeDirectoryContents(backup, container)` 递归合并后删备份（:478–511）。**同名目录合并、同名文件以 container 现有为准覆盖**（备份中的被移到 container 覆盖）。
- 恢复失败 → 保留备份并返回 NO；上层停止。
- **对 Wesum2 的改进要求（prompt 硬性约束 4）**：splork 的备份在 AppGroup 父目录里；我们要「先落盘备份到本 App 沙盒固定路径 + journal 状态机」。P1-1 设计：journal 存 App 自己的 App Group（活跃组）`Library/Application Support/ContainerAccess/journal.json`，状态 `idle → backedUp → swapped → restored`；启动自愈根据 journal 决定是否做 restore。

---

## 4. iOS <= 27.2 旧路线（:166–213, :760–817）

- `MGEnterCachesSymlink`：把 App Group 容器的 `Library/Caches` 改名为 `Caches.mgpoc_bak`，再 `symlink(kMGCaches, Caches)`。
- `MGLegacyTokenForGroup`：flags 依次试 `0x8100000000` / `0x0900000000` / `0x0800000000`（iOS 26 用 alt 高位），`part=3`，class 7；成功后 `MGRestoreCachesSymlink` 还原。
- 旧 `worse_query`（wqsummary `Vendor/WCLab/worse_query.m`）用 `0x8000000000` / `0x0800000000`，无 include* 位。**iOS 27.3 起 `-canonicalURLForPart:partDomain:error:` 会规范化，symlink 不再生效**（splork README 第 52 行），所以旧路线要在 `<=27.2` 才尝试。
- LiveContainer 下旧路线允许用活跃组的 `Library/Caches`（仅 Caches，不动容器根，`MGLegacyProtectedGroupAllowed` :343–355）。

---

## 5. MobileGestalt 硬编码清单（需要改的位置）

| 位置 | 常量/逻辑 | Wesum2 处置 |
|---|---|---|
| CacheTokenAccess.m:20 | `kMGContainer = /private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache` | 改为运行时可配置的 `swapTarget`（微信容器或 Data/Application 根） |
| :22 | `kMGCaches` | 改为 `swapTarget + "/Library/Caches"`（若 part=3 语义）或按真机验证调整 |
| :24 | `kMGPlist` | 删除（不读 MG） |
| :28 | `kMGRemoteKey`（区域码 key） | 删除 |
| :630 | `symlink(kMGContainer, symbolic)` | `symlink(swapTarget, symbolic)` |
| :712 | token 里判 `systemgroup.com.apple.mobilegestaltcache` | 改为判目标路径前缀 |
| :718 | tokenPath `hasPrefix kMGCaches` | 改为 `hasPrefix swapTarget` 校验 |
| :865–868 | `hd_photos_grant(kMGAppGroupParent)` | 保留：父目录写权限是 race 前提；改用 `grantScope` 语义 |
| :951–1122 | `hd_cache_read_info/rw_test/write_region/restore_backup` | **全部不移植**（写 MobileGestalt 属「明确不做」） |
| :413–425 | `MGTestParentWrite` 写临时 symlink | 只在自检显式执行；probe 默认不写 |
| ContentView.swift:113–118 | `reachContainers` = `hd_photos_grant(".../Data/Application")` | 直接对应 P0-2 命题 ③(a)，复用 |
| Hotd0gShim.m:881 | `hd_grant("/private/var/mobile/Library/Mobile Documents")` 作为 FPCarrier 前置 | 原样保留（PhotosFileProvider carrier 依赖） |

---

## 6. 对 P0-2 命题的直接预判（待真机确认）

| 命题 | 源码依据 | 预判 |
|---|---|---|
| ① 双 App Group + Siri 例外下 `hd_connect` 与 `resolveBookmarkData` 生效 | :309–353；README 77–79 | 需要 `com.apple.developer.siri` 或 VoiceShortcuts mach-lookup 例外；缺则不保证 |
| ② swap 目标可任意 | :630 `symlink(kMGContainer, ...)`，token 路径校验 :718 | 机制上只是把 symlink 目标换掉，**但 `part=3` 决定 token 是 `<target>/Library/Caches`**，不是容器根。若只想拿微信 `Library/WechatPrivate/.../DB`，需：a) swap 目标设为微信容器根，只能拿 `Library/Caches`；b) 尝试其他 part（0/1/2/3）看能否签发别的子树；c) 先用 Photos 路线直达容器。**这是 P0-2 必答项** |
| ③(a) swap/Photos 指向 `Data/Application` 枚举 UUID | ContentView :113–118；Hotd0gShim :1265–1284 | 最可行。`hd_photos_grant(".../Data/Application")` 是 type3 目录级 scope，能 `opendir` 所有 UUID（需真机确认）。拿到 `MCMMetadataIdentifier` 找 `com.tencent.xin` 后再对具体 `<UUID>` 路径单独 `hd_photos_grant`（一次只覆盖该容器子树） |
| ③(b) `hd_grant`/`hd_fid_grant`/`hd_photos_grant` 直达 | :359 / :977 / :1265 | `hd_grant` 对不可见路径 UNTESTED，基本不行；`hd_fid_grant` 依赖 10s inode sweep + LocalStorage fid，可行但慢；`hd_photos_grant` 要求路径已知，**不能发现 UUID**，但发现后能直达 |
| ③(c) 其他 | `hd_inode_sweep` :792 | 用 `fsgetpath` 扫出 `Data/Application/<UUID>` 列表，再按 `hd_photos_grant(具体 UUID)` 授权 |
| ④ 句柄后列 `Documents/`、读 `WCDB_Contact.sqlite` 表名、`message_*.sqlite` ±wal/shm | — | 取决于 ③ 的 scope 粒度；若 scope 仅到 `Library/Caches`，微信 DB 在 `Library/WechatPrivate/<hash>/DB`（旧读码 `WeChatAccess.swift` 的 bases 含 `Library/WechatPrivate`）则覆盖不到，必须回到 ③(a) 的容器级授权 |
| ⑤ 5 次 swap→恢复、中途杀进程自恢复 | :563–572, :606–686 | 机制上 `MGRecoverPendingSwapBackups` 扫父目录 `.splork_swap_backup_*`；Wesum2 改为 journal 驱动。杀进程如果发生在 `rename(container→backup)` 之后 `rename(symlink→container)` 之前：AppGroup 父目录里 container 名消失、backup 存在、`.splork_sw_*` 残留 → 下次 `MGRestoreSwapBackup` 识别 backup 并 rename 回来，可自愈。⚠️ 需真机验证 |

---

## 7. 需要在 P1-1 加严的地方（与 splork 的差异）

1. **备用组必须为空**：splork 只保护已知非目标组；Wesum2 的备用组在 swap 前要求根目录除 `.com.apple.mobile_container_manager.metadata.plist` 外无任何条目（或仅空 `Library/Caches`），且不是本 App 活跃组。不满足即拒绝并报诊断。
2. **备份位置**：除保持同卷 rename 的临时备份（容器根与原路径必须同卷），额外在 App 沙盒写 `journal.json` 记录 `strategy/group/containerPath/backupPath/phase/timestamp`。恢复是 `defer` 且启动时 `recoverIfNeeded()`。
3. **不写 MobileGestalt**：不移植 CacheTokenAccess 的 `hd_cache_*`。
4. **错误分类**：明确区分「策略不可用 / 无权限 / 竞态未赢 / token 路径不符 / 恢复失败」，诊断页逐项展示。
5. **操作串行**：swap 期间不能并发查询，`ContainerAccessKit` 用 actor 串行化。
6. **只读快照**：拿到 scope 后立刻按 `Snapshot` 方式复制 sqlite ± wal ± shm 到本 App tmp，再 `open` 只读副本；不对微信原文件做任何写。

---

## 8. 不确定点（写入 P0-2 真机验证）

- U1：27.3.1 上 `hd_connect` 是否需 Siri  entitlement 才能 resolve 成功。
- U2：`part=3` 能否换成别的 part 让 token 覆盖容器根（读取 container_manager 头文件/私有 API 文档不可得，只能试）。
- U3：`hd_photos_grant(".../Containers/Shared/AppGroup")` 是否在 27.3.1 仍能拿到父目录写权限（splork 整个 race 的前提）。
- U4：拿到微信容器级 scope 后，`Documents/`、`Library/WechatPrivate/<hash>/DB/`、以及 `-wal`/`-shm` 是否都在同一 scope 覆盖下。
- U5：`hd_photos_grant` 对同一路径重复调用是否幂等；scope 是否需要显式 release。
- U6：`hd_fid_grant` 的 10s sweep 在 27.3.1 的耗时与成功率。
