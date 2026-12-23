// SPDX-License-Identifier: GPL-3.0-only
//
//  Hotd0gExtra.h
//  DemoHarness (Wesum2 spike)
//
//  在 hotd0g/splork 之上加的两类实验能力（不改 Hotd0gShim.m 本体）：
//   1) hd_inode_sweep —— Hotd0gShim.m 里有实现但 Hotd0gShim.h 没有声明，这里补声明；
//   2) ss_* —— 「任意目标路径」的 container-root swap 通用实现（splork 的
//      MGRaceTokenForGroup 是写死 MobileGestalt 的，这里把目标、part、flag 参数化）。
//      仅用于安全研究 spike，不含任何写系统配置的逻辑。
//

#ifndef Hotd0gExtra_h
#define Hotd0gExtra_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 已实现的 inode 扫描（fsgetpath），返回 @{tried,resolved,hidden,elapsed,categories,paths}。
NSDictionary *hd_inode_sweep(unsigned long long maxInodes, double seconds);

/// 读当前进程生效签名里的 App Group 列表（SecTask，失败时退化为 embedded.mobileprovision 文本解析）。
NSArray<NSString *> *ss_signed_groups(void);

/// 容器根目录（对 group 调 containerURLForSecurityApplicationGroupIdentifier）。
NSString * _Nullable ss_group_container(NSString *group);

/// 判断 group 容器是否「空」（除 metadata plist 外无条目，允许空 Library/Caches）。
BOOL ss_group_is_empty(NSString *group);

/// swap 备份是否残留、容器是否已恢复。返回 @{container, backupExists, containerIsSymlink,
/// containerIsDir, linkTemporaryFiles}。
NSDictionary *ss_backup_state(NSString *group);

/// 用备份恢复 group 容器根（如果有残留）。返回是否成功。
BOOL ss_restore_backup(NSString *group);

/// 对 group 做一次「容器根换 symlink 到 target」的竞态查询，返回一个已 consume 的 scope 描述：
///   ok, tokenPath, tokenClass, handle, part, flags, attempts, target, group,
///   pathMatched（token 路径是否以 target 开头）, restored（清理恢复是否成功）, error。
/// maxAttempts<=0 时用默认 120 次。
/// ⚠️ 调用前必须已拿到 App Group 父目录的写权限（hd_photos_grant(父目录)）并确认
///    ss_group_is_empty(group) 为 YES。
NSDictionary *ss_swap_grant(NSString *group, NSString *targetPath, uint64_t part, uint64_t flags,
                            int maxAttempts);

/// 释放 ss_swap_grant 返回的 handle。
void ss_release_handle(int64_t handle);

/// 独立拼装一个 type3 权限的 token 路径（诊断用）：token 里首个以 / 开头的 ; 分段。
NSString *ss_token_path(NSString *token);

/// 扫描 AppGroup 父目录里本进程遗留的临时 symlink（.wesum_sw_*、.wesum_perm_*），返回残留名。
NSArray<NSString *> *ss_stale_temp_files(void);

/// 清理本进程遗留的临时 symlink（只删 symlink，不删目录）。
BOOL ss_cleanup_temp_files(void);

/// 判断 group 是否是 LiveContainer 活跃/受保护组。
BOOL ss_group_protected(NSString *group);

/// legacy（<=27.2）App Group Caches symlink + class7/part3 查询（来自 forcequitOS/worse_query，Taj C，GPL-3.0）。
/// 返回 consume 的 handle（>=0）或负错误码：-1 group 不可用 -2 API 缺失 -3 query 创建失败 -4 软链失败 -5 查询被拒 -6 无 token -255 目标不存在 -8 token 打不开目标。
int64_t wesum_legacy_query(NSString *target, NSString *group, bool alt_flags);
void wesum_legacy_release(int64_t handle);

/// 取走 Hotd0gExtra.m 内部累积的日志行（线程安全）。
NSArray<NSString *> *ss_log_take(void);

NS_ASSUME_NONNULL_END

#endif /* Hotd0gExtra_h */
