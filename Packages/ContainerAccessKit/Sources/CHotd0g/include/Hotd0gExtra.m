// SPDX-License-Identifier: GPL-3.0-only
//
//  Hotd0gExtra.m
//  DemoHarness (Wesum2 spike)
//
//  把 splork CacheTokenAccess.m 的 MGRaceTokenForGroup 改写成「任意目标」的参数化版本。
//  与上游的差别：
//    - 目标不是硬编码 MobileGestalt 容器，而是调用方给的 targetPath；
//    - part / flags 可调，用来回答「part=3 之外能不能覆盖容器根」；
//    - 备份文件名改为 .wesum_swap_backup_<containerName>，自愈只认这个前缀；
//    - 不包含任何 MobileGestalt 读写代码。
//

#import "Hotd0gExtra.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <pthread.h>
#import <xpc/xpc.h>
#import <errno.h>
#import <fcntl.h>
#import <dirent.h>
#import <string.h>
#import <time.h>
#import <unistd.h>
#import <sys/stat.h>

static NSString *const kAppGroupParent = @"/private/var/mobile/Containers/Shared/AppGroup";
static NSString *const kBackupPrefix = @".wesum_swap_backup_";
static NSString *const kTempLinkPrefix = @".wesum_sw_";
static NSString *const kPermTestPrefix = @".wesum_perm_";

#pragma mark - 日志

static NSMutableArray<NSString *> *ssLogLines(void) {
    static NSMutableArray *lines;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lines = [NSMutableArray array]; });
    return lines;
}

#define SSLOG(fmt, ...) do { \
    NSString *_l = [NSString stringWithFormat:@"[ss] " fmt, ##__VA_ARGS__]; \
    NSLog(@"%@", _l); \
    [ssLogLines() addObject:_l]; \
} while (0)

NSArray<NSString *> *ss_log_take(void) {
    @synchronized (ssLogLines()) {
        NSArray *copy = [ssLogLines() copy];
        [ssLogLines() removeAllObjects];
        return copy;
    }
}

#pragma mark - 基础

static NSString *SSCanonical(NSString *path) {
    if (![path isKindOfClass:NSString.class] || !path.length) return @"";
    NSString *p = [path stringByStandardizingPath];
    if ([p hasPrefix:@"/var/"]) p = [@"/private" stringByAppendingString:p];
    while (p.length > 1 && [p hasSuffix:@"/"]) p = [p substringToIndex:p.length - 1];
    return p;
}

static NSString *SSHome(void) {
    return SSCanonical(NSHomeDirectory());
}

static BOOL SSProtectedGroup(NSString *group) {
    NSString *lower = group.lowercaseString ?: @"";
    if ([lower containsString:@"livecontainer"]) return YES;
    // 非 LiveContainer 环境里，SideStore/AltStore 的组承载着主机 App 的数据，不碰
    BOOL inLC = getenv("LC_HOME_PATH") != NULL || NSClassFromString(@"LCSharedUtils") != nil
                || [NSUserDefaults respondsToSelector:NSSelectorFromString(@"lcAppGroupPath")];
    if (!inLC && ([lower containsString:@"sidestore"] || [lower containsString:@"altstore"])) return YES;

    Class lc = NSClassFromString(@"LCSharedUtils");
    SEL ag = NSSelectorFromString(@"appGroupID");
    if (lc && [lc respondsToSelector:ag]) {
        NSString *v = ((id (*)(id, SEL))objc_msgSend)((id)lc, ag);
        if ([v isKindOfClass:NSString.class] && v.length && ![v isEqualToString:@"Unknown"] && [v isEqualToString:group]) return YES;
    }

    NSString *container = SSCanonical([[NSFileManager defaultManager]
        containerURLForSecurityApplicationGroupIdentifier:group].path);
    if (!container.length) return NO;

    NSString *home = SSHome();
    NSString *bundle = SSCanonical(NSBundle.mainBundle.bundlePath);
    NSString *prefix = [container stringByAppendingString:@"/"];
    if ((home.length && ([home isEqualToString:container] || [home hasPrefix:prefix])) ||
        (bundle.length && ([bundle isEqualToString:container] || [bundle hasPrefix:prefix]))) return YES;

    SEL agp = NSSelectorFromString(@"lcAppGroupPath");
    if ([NSUserDefaults respondsToSelector:agp]) {
        id v = ((id (*)(id, SEL))objc_msgSend)((id)NSUserDefaults.class, agp);
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) {
            NSString *lcPath = SSCanonical((NSString *)v);
            if (lcPath.length && ([container isEqualToString:lcPath] ||
                                  [container hasPrefix:[lcPath stringByAppendingString:@"/"]])) return YES;
        }
    }

    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *marker in @[@"LiveContainer", @"Apps", @"Database"]) {
        if ([fm fileExistsAtPath:[container stringByAppendingPathComponent:marker]]) return YES;
    }
    NSString *prefs = [container stringByAppendingPathComponent:@"Library/Preferences"];
    for (NSString *name in [fm contentsOfDirectoryAtPath:prefs error:nil] ?: @[]) {
        if (![name hasSuffix:@".plist"]) continue;
        NSData *d = [NSData dataWithContentsOfFile:[prefs stringByAppendingPathComponent:name]];
        id pl = d.length ? [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:NULL error:nil] : nil;
        if ([pl isKindOfClass:NSDictionary.class] &&
            (pl[@"LCCertificateData"] || pl[@"LCCertificatePassword"])) return YES;
    }
    return NO;
}

BOOL ss_group_protected(NSString *group) { return SSProtectedGroup(group); }

NSArray<NSString *> *ss_signed_groups(void) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY | RTLD_LOCAL);
    if (security) {
        typedef CFTypeRef (*CreateTask)(CFAllocatorRef);
        typedef CFTypeRef (*CopyEntitlement)(CFTypeRef, CFStringRef, CFErrorRef *);
        CreateTask create = (CreateTask)dlsym(security, "SecTaskCreateFromSelf");
        CopyEntitlement copy = (CopyEntitlement)dlsym(security, "SecTaskCopyValueForEntitlement");
        if (create && copy) {
            CFTypeRef task = create(NULL);
            if (task) {
                CFTypeRef value = copy(task, CFSTR("com.apple.security.application-groups"), NULL);
                if (value) {
                    if (CFGetTypeID(value) == CFArrayGetTypeID()) {
                        for (id g in (__bridge NSArray *)value)
                            if ([g isKindOfClass:NSString.class]) [out addObject:g];
                    }
                    CFRelease(value);
                }
                CFRelease(task);
            }
        }
        dlclose(security);
    }
    if (!out.count) {
        // 退化：解析 embedded.mobileprovision 里的 plist 文本
        NSData *profile = [NSData dataWithContentsOfFile:
            [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"]];
        if (profile.length) {
            NSString *raw = [[NSString alloc] initWithData:profile encoding:NSISOLatin1StringEncoding];
            NSRange key = [raw rangeOfString:@"<key>com.apple.security.application-groups</key>"];
            if (key.location != NSNotFound) {
                NSRange arr = [raw rangeOfString:@"<array>" options:0 range:NSMakeRange(key.location, raw.length - key.location)];
                NSRange end = [raw rangeOfString:@"</array>" options:0 range:NSMakeRange(arr.location, raw.length - arr.location)];
                if (arr.location != NSNotFound && end.location != NSNotFound) {
                    NSString *sub = [raw substringWithRange:NSMakeRange(arr.location, end.location - arr.location)];
                    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"<string>([^<]+)</string>" options:0 error:nil];
                    for (NSTextCheckingResult *m in [re matchesInString:sub options:0 range:NSMakeRange(0, sub.length)])
                        [out addObject:[sub substringWithRange:[m rangeAtIndex:1]]];
                }
            }
        }
    }
    return out;
}

NSString *ss_group_container(NSString *group) {
    NSURL *u = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
    return u ? SSCanonical(u.path) : nil;
}

BOOL ss_group_is_empty(NSString *group) {
    NSString *container = ss_group_container(group);
    if (!container.length) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in [fm contentsOfDirectoryAtPath:container error:nil] ?: @[]) {
        if ([name isEqualToString:@".com.apple.mobile_container_manager.metadata.plist"]) continue;
        if ([name isEqualToString:@"Library"]) {
            NSArray *lib = [fm contentsOfDirectoryAtPath:[container stringByAppendingPathComponent:@"Library"] error:nil] ?: @[];
            if (lib.count == 0) continue;
            if (lib.count == 1 && [lib.firstObject isEqualToString:@"Caches"]) {
                NSArray *caches = [fm contentsOfDirectoryAtPath:
                    [container stringByAppendingPathComponent:@"Library/Caches"] error:nil] ?: @[];
                if (caches.count == 0) continue;
            }
            return NO;
        }
        return NO;
    }
    return YES;
}

#pragma mark - 备份 / 恢复（容器根 = 真目录；备份 = 同级 .wesum_swap_backup_<name>）

static NSString *SSBackupPath(NSString *container) {
    return [kAppGroupParent stringByAppendingPathComponent:
            [kBackupPrefix stringByAppendingString:container.lastPathComponent]];
}

static BOOL SSMergeDir(NSString *src, NSString *dst) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *entries = [fm contentsOfDirectoryAtPath:src error:nil];
    if (!entries) return NO;
    if (![fm fileExistsAtPath:dst]) {
        if ([fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:nil] == NO) return NO;
    }
    BOOL all = YES;
    for (NSString *name in entries) {
        NSString *s = [src stringByAppendingPathComponent:name];
        NSString *d = [dst stringByAppendingPathComponent:name];
        struct stat ss, ds;
        if (lstat(s.fileSystemRepresentation, &ss) != 0) { all = NO; continue; }
        if (lstat(d.fileSystemRepresentation, &ds) == 0) {
            if (S_ISDIR(ss.st_mode) && S_ISDIR(ds.st_mode)) {
                if (!SSMergeDir(s, d)) all = NO;
                continue;
            }
            if (S_ISDIR(ds.st_mode)) { if (![fm removeItemAtPath:d error:nil]) { all = NO; continue; } }
            else unlink(d.fileSystemRepresentation);
        }
        if (rename(s.fileSystemRepresentation, d.fileSystemRepresentation) != 0) {
            if (![fm moveItemAtPath:s toPath:d error:nil]) { all = NO; }
        }
    }
    return all;
}

static BOOL SSRestoreBackupQuiet(NSString *container) {
    NSString *backup = SSBackupPath(container);
    struct stat bs, cs;
    if (lstat(backup.fileSystemRepresentation, &bs) != 0) return YES;       // 无备份可恢复
    if (!S_ISDIR(bs.st_mode)) return NO;
    BOOL exists = lstat(container.fileSystemRepresentation, &cs) == 0;
    if (exists && S_ISLNK(cs.st_mode)) {
        if (unlink(container.fileSystemRepresentation) != 0) return NO;
        exists = NO;
    }
    if (!exists) {
        if (rename(backup.fileSystemRepresentation, container.fileSystemRepresentation) == 0) return YES;
        return [[NSFileManager defaultManager] moveItemAtPath:backup toPath:container error:nil];
    }
    if (!S_ISDIR(cs.st_mode)) return NO;
    // 容器在又是真目录：合并（以容器现有文件为准）
    if (!SSMergeDir(backup, container)) return NO;
    [[NSFileManager defaultManager] removeItemAtPath:backup error:nil];
    return YES;
}

BOOL ss_restore_backup(NSString *group) {
    NSString *container = ss_group_container(group);
    if (!container.length) return NO;
    return SSRestoreBackupQuiet(container);
}

NSArray<NSString *> *ss_stale_temp_files(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:kAppGroupParent error:nil] ?: @[]) {
        if ([name hasPrefix:kTempLinkPrefix] || [name hasPrefix:kPermTestPrefix]) [out addObject:name];
    }
    return out;
}

BOOL ss_cleanup_temp_files(void) {
    BOOL ok = YES;
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in ss_stale_temp_files()) {
        NSString *p = [kAppGroupParent stringByAppendingPathComponent:name];
        struct stat st;
        if (lstat(p.fileSystemRepresentation, &st) == 0 && S_ISLNK(st.st_mode)) {
            if (unlink(p.fileSystemRepresentation) != 0) ok = NO;
        }
    }
    (void)fm;
    return ok;
}

NSDictionary *ss_backup_state(NSString *group) {
    NSString *container = ss_group_container(group);
    if (!container.length) return @{ @"container": @"" };
    NSString *backup = SSBackupPath(container);
    struct stat cs, bs;
    BOOL cExists = lstat(container.fileSystemRepresentation, &cs) == 0;
    BOOL bExists = lstat(backup.fileSystemRepresentation, &bs) == 0;
    return @{
        @"container": container,
        @"containerExists": @(cExists),
        @"containerIsSymlink": @(cExists && S_ISLNK(cs.st_mode)),
        @"containerIsDir": @(cExists && S_ISDIR(cs.st_mode)),
        @"backupExists": @(bExists),
        @"backupIsDir": @(bExists && S_ISDIR(bs.st_mode)),
        @"tempFiles": ss_stale_temp_files(),
        @"empty": @(ss_group_is_empty(group)),
    };
}

#pragma mark - container_manager 私有 API

typedef struct {
    void *(*q_create)(void);
    void (*q_free)(void *);
    void (*set_class)(void *, uint64_t);
    void (*set_groups)(void *, xpc_object_t);
    void (*set_flags)(void *, uint64_t);
    void (*set_part)(void *, uint64_t);
    int (*q_iter)(void *, id);
    char *(*c_tok)(void *);
    const char *(*o_path)(void *);
    int64_t (*consume)(const char *);
    int (*release)(int64_t);
} SSAPI;

static SSAPI gAPI;
static BOOL gAPILoaded;

static BOOL SSLoadAPI(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        memset(&gAPI, 0, sizeof(gAPI));
        void *lib = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
        if (lib) {
            gAPI.q_create = dlsym(lib, "container_query_create");
            gAPI.q_free = dlsym(lib, "container_query_free");
            gAPI.set_class = dlsym(lib, "container_query_set_class");
            gAPI.set_groups = dlsym(lib, "container_query_set_group_identifiers");
            gAPI.set_flags = dlsym(lib, "container_query_operation_set_flags");
            gAPI.set_part = dlsym(lib, "container_query_operation_set_part");
            gAPI.q_iter = dlsym(lib, "container_query_iterate_results_sync");
            gAPI.c_tok = dlsym(lib, "container_copy_sandbox_token");
            gAPI.o_path = dlsym(lib, "container_object_get_path");
        }
        gAPI.consume = dlsym(RTLD_DEFAULT, "sandbox_extension_consume");
        gAPI.release = dlsym(RTLD_DEFAULT, "sandbox_extension_release");
        gAPILoaded = gAPI.q_create && gAPI.q_free && gAPI.set_class && gAPI.set_groups &&
                     gAPI.set_flags && gAPI.set_part && gAPI.q_iter && gAPI.c_tok &&
                     gAPI.o_path && gAPI.consume;
    });
    return gAPILoaded;
}

static double SSNowUs(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec / 1e3;
}

static xpc_object_t SSXPCArray(NSArray<NSString *> *groups) {
    xpc_object_t array = xpc_array_create(NULL, 0);
    for (NSString *g in groups) xpc_array_append_value(array, xpc_string_create(g.UTF8String));
    return array;
}

NSString *ss_token_path(NSString *token) {
    for (NSString *piece in [token componentsSeparatedByString:@";"]) {
        if ([piece hasPrefix:@"/"]) return piece;
    }
    return @"";
}

static NSString *SSTokenClass(NSString *token) {
    if ([token containsString:@"com.apple.app-sandbox.read-write"]) return @"read-write";
    if ([token containsString:@"com.apple.app-sandbox.read"]) return @"read";
    if ([token containsString:@"com.apple.security.exception"]) return @"exception";
    return @"unknown";
}

void ss_release_handle(int64_t handle) {
    if (handle >= 0 && gAPI.release) gAPI.release(handle);
}

#pragma mark - 竞态查询线程

typedef struct {
    NSString *group;
    uint64_t part;
    uint64_t flags;
    volatile int go;
    volatile double startUs;
    volatile double endUs;
    NSArray<NSString *> *paths;
    NSArray<NSString *> *tokens;
    int count;
} SSRaceCtx;

static void *SSQueryThread(void *argument) {
    SSRaceCtx *ctx = (SSRaceCtx *)argument;
    @autoreleasepool {
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        NSMutableArray<NSString *> *tokens = [NSMutableArray array];
        void *query = gAPI.q_create();
        if (!query) {
            ctx->paths = @[]; ctx->tokens = @[]; ctx->count = 0;
            ctx->startUs = SSNowUs(); ctx->endUs = ctx->startUs; ctx->go = 1;
            return NULL;
        }
        gAPI.set_class(query, 7);
        gAPI.set_groups(query, SSXPCArray(@[ctx->group]));
        gAPI.set_part(query, ctx->part);
        gAPI.set_flags(query, ctx->flags);
        ctx->startUs = SSNowUs();
        ctx->go = 1;
        gAPI.q_iter(query, ^int(void *object) {
            const char *path = gAPI.o_path ? gAPI.o_path(object) : NULL;
            [paths addObject:path ? [NSString stringWithUTF8String:path] : @""];
            char *token = gAPI.c_tok ? gAPI.c_tok(object) : NULL;
            if (token) { [tokens addObject:[NSString stringWithUTF8String:token]]; free(token); }
            else [tokens addObject:@""];
            return 1;
        });
        ctx->endUs = SSNowUs();
        ctx->paths = [paths copy];
        ctx->tokens = [tokens copy];
        ctx->count = (int)paths.count;
        gAPI.q_free(query);
    }
    return NULL;
}

#pragma mark - 参数化 swap

NSDictionary *ss_swap_grant(NSString *group, NSString *targetPath, uint64_t part, uint64_t flags,
                            int maxAttempts) {
    if (!SSLoadAPI()) return @{ @"ok": @NO, @"error": @"container_manager 符号不可用" };
    if (SSProtectedGroup(group)) return @{ @"ok": @NO, @"error": @"受保护 App Group，拒绝" };
    NSString *container = ss_group_container(group);
    NSString *target = SSCanonical(targetPath);
    if (!container.length || !target.length) return @{ @"ok": @NO, @"error": @"group/container 或 target 为空" };
    if (!ss_group_is_empty(group)) return @{ @"ok": @NO, @"error": @"备用组不是空组，拒绝" };

    // 父目录写权限检查（只读判断 access(W_OK)，不做测试写）
    if (access(kAppGroupParent.fileSystemRepresentation, W_OK) != 0) {
        return @{ @"ok": @NO, @"error": [NSString stringWithFormat:@"父目录不可写 errno=%d（先做 PhotosFileProvider grant）", errno] };
    }
    struct stat ts;
    if (lstat(target.fileSystemRepresentation, &ts) != 0) {
        return @{ @"ok": @NO, @"error": [NSString stringWithFormat:@"target lstat 失败 errno=%d", errno] };
    }
    if (!SSRestoreBackupQuiet(container)) return @{ @"ok": @NO, @"error": @"残留备份恢复失败" };
    ss_cleanup_temp_files();

    if (maxAttempts <= 0) maxAttempts = 120;
    NSMutableArray *attemptLog = [NSMutableArray array];
    NSString *backup = SSBackupPath(container);
    NSDictionary *result = nil;

    for (int attempt = 0; attempt < maxAttempts && attempt < 240; attempt++) {
        struct stat cur;
        if (lstat(container.fileSystemRepresentation, &cur) != 0 || !S_ISDIR(cur.st_mode)) {
            result = @{ @"ok": @NO, @"error": @"容器根不是真实目录", @"attempts": @(attempt + 1) };
            break;
        }
        if (lstat(backup.fileSystemRepresentation, &cur) == 0 && !SSRestoreBackupQuiet(container)) {
            result = @{ @"ok": @NO, @"error": @"残留备份恢复失败", @"attempts": @(attempt + 1) };
            break;
        }
        // 确保 Library/Caches 是真实目录（被 swap 住的容器里可能有）
        NSString *library = [container stringByAppendingPathComponent:@"Library"];
        mkdir(library.fileSystemRepresentation, 0755);
        NSString *caches = [library stringByAppendingPathComponent:@"Caches"];
        if (lstat(caches.fileSystemRepresentation, &cur) == 0 && S_ISLNK(cur.st_mode)) unlink(caches.fileSystemRepresentation);
        if (lstat(caches.fileSystemRepresentation, &cur) != 0) mkdir(caches.fileSystemRepresentation, 0755);

        int delay = attempt * 2 + (int)arc4random_uniform(2);
        NSString *symbolic = [kAppGroupParent stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@%d_%d", kTempLinkPrefix, getpid(), attempt]];
        struct stat lt;
        if (lstat(symbolic.fileSystemRepresentation, &lt) == 0 && S_ISLNK(lt.st_mode)) unlink(symbolic.fileSystemRepresentation);
        if (symlink(target.fileSystemRepresentation, symbolic.fileSystemRepresentation) != 0) {
            result = @{ @"ok": @NO, @"error": [NSString stringWithFormat:@"symlink 失败 errno=%d", errno], @"attempts": @(attempt + 1) };
            break;
        }

        SSRaceCtx ctx;
        memset(&ctx, 0, sizeof(ctx));
        ctx.group = group; ctx.part = part; ctx.flags = flags; ctx.count = -1;
        pthread_t thread;
        if (pthread_create(&thread, NULL, SSQueryThread, &ctx) != 0) {
            unlink(symbolic.fileSystemRepresentation);
            result = @{ @"ok": @NO, @"error": @"pthread_create 失败", @"attempts": @(attempt + 1) };
            break;
        }
        while (!ctx.go) usleep(50);
        double deadline = ctx.startUs + delay;
        while (SSNowUs() < deadline) {}

        errno = 0;
        int moved = rename(container.fileSystemRepresentation, backup.fileSystemRepresentation);
        int movedErrno = errno;
        int linked = -1, linkErrno = 0;
        if (moved == 0) {
            errno = 0;
            linked = rename(symbolic.fileSystemRepresentation, container.fileSystemRepresentation);
            linkErrno = errno;
        }
        pthread_join(thread, NULL);

        // 清理：先删占位的 symlink，再用备份换回真目录
        BOOL cleanupOK = YES;
        if (moved == 0) {
            if (linked == 0) {
                struct stat st;
                if (lstat(container.fileSystemRepresentation, &st) == 0) {
                    if (S_ISLNK(st.st_mode)) { if (unlink(container.fileSystemRepresentation) != 0) cleanupOK = NO; }
                    else cleanupOK = NO;  // 被别的对象替换了，绝不删
                } else if (errno != ENOENT) cleanupOK = NO;
            }
            struct stat st2;
            if (lstat(symbolic.fileSystemRepresentation, &st2) == 0 && S_ISLNK(st2.st_mode)) unlink(symbolic.fileSystemRepresentation);
            if (!SSRestoreBackupQuiet(container)) cleanupOK = NO;
        } else {
            struct stat st2;
            if (lstat(symbolic.fileSystemRepresentation, &st2) == 0 && S_ISLNK(st2.st_mode)) unlink(symbolic.fileSystemRepresentation);
        }
        if (!cleanupOK) {
            result = @{ @"ok": @NO, @"error": @"清理失败，备份保留", @"attempts": @(attempt + 1),
                        @"backup": backup };
            break;
        }
        struct stat restored;
        if (lstat(container.fileSystemRepresentation, &restored) != 0 || !S_ISDIR(restored.st_mode)) {
            result = @{ @"ok": @NO, @"error": @"容器未恢复为真实目录", @"attempts": @(attempt + 1) };
            break;
        }

        NSArray<NSString *> *paths = ctx.paths ?: @[];
        NSArray<NSString *> *tokens = ctx.tokens ?: @[];
        BOOL found = NO;
        NSString *winToken = nil;
        for (NSUInteger i = 0; i < paths.count; i++) {
            if ([paths[i] isEqualToString:container] || [paths[i] hasPrefix:[container stringByAppendingString:@"/"]]) found = YES;
            NSString *tok = i < tokens.count ? tokens[i] : @"";
            if (tok.length) {
                NSString *tp = ss_token_path(tok);
                if ([tp isEqualToString:target] || [tp hasPrefix:[target stringByAppendingString:@"/"]]) winToken = tok;
            }
        }
        [attemptLog addObject:[NSString stringWithFormat:@"#%d D=%d moved=%d(e%d) linked=%d(e%d) cnt=%d found=%d",
                               attempt, delay, moved, movedErrno, linked, linkErrno, ctx.count, found]];

        if (winToken.length) {
            int64_t handle = gAPI.consume(winToken.UTF8String);
            if (handle < 0) {
                result = @{ @"ok": @NO, @"error": [NSString stringWithFormat:@"consume 失败 errno=%d", errno],
                            @"attempts": @(attempt + 1) };
                break;
            }
            result = @{
                @"ok": @YES, @"handle": @(handle), @"part": @(part), @"flags": @(flags),
                @"attempts": @(attempt + 1), @"delayUs": @(delay),
                @"tokenPath": ss_token_path(winToken), @"tokenClass": SSTokenClass(winToken),
                @"target": target, @"group": group, @"container": container,
                @"restored": @YES, @"pathMatched": @YES,
            };
            break;
        }
        // 没拿到符合目标的 token：不移动容器，重试
        if (!found || ctx.count < 1) {
            NSString *refreshed = ss_group_container(group);
            if (!refreshed.length) { result = @{ @"ok": @NO, @"error": @"verify miss 后解析不到容器", @"attempts": @(attempt + 1) }; break; }
            if (![refreshed isEqualToString:container]) {
                if (SSProtectedGroup(group)) { result = @{ @"ok": @NO, @"error": @"容器漂移到受保护路径", @"attempts": @(attempt + 1) }; break; }
                container = refreshed;
                backup = SSBackupPath(container);
                if (!SSRestoreBackupQuiet(container)) { result = @{ @"ok": @NO, @"error": @"新容器残留备份恢复失败", @"attempts": @(attempt + 1) }; break; }
            }
        }
    }

    NSMutableDictionary *out = result ? [result mutableCopy] : [@{ @"ok": @NO, @"error": @"重试次数用尽" } mutableCopy];
    out[@"attemptLog"] = [attemptLog count] > 12 ? [attemptLog subarrayWithRange:NSMakeRange([attemptLog count] - 12, 12)] : attemptLog;
    out[@"log"] = ss_log_take();
    return out;
}

