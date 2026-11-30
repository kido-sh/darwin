/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Clean-room ServiceManagement.framework (SMAppService) backed by launchd
 * bootstrap MachServices probes and bundled LaunchAgents plist inspection.
 */
#import "Headers/ServiceManagement.h"

#include <errno.h>
#include <mach/mach.h>
#include <pthread.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern kern_return_t bootstrap_look_up(mach_port_t bp, const char *service_name, mach_port_t *sp);
extern char **environ;

#if __has_feature(objc_arc)
#define KSM_RETAIN(x)       (x)
#define KSM_RELEASE(x)      do { (void)(x); } while (0)
#define KSM_AUTORELEASE(x)  (x)
#define KSM_COPY(x)         [(x) copy]
#define KSM_SUPER_DEALLOC() do {} while (0)
#else
#define KSM_RETAIN(x)       ([(x) retain])
#define KSM_RELEASE(x)      do { [(x) release]; } while (0)
#define KSM_AUTORELEASE(x)  ([(x) autorelease])
#define KSM_COPY(x)         ([(x) copy])
#define KSM_SUPER_DEALLOC() ([super dealloc])
#endif

NSErrorDomain const SMAppServiceErrorDomain = @"SMAppServiceErrorDomain";

enum {
    kSmKindMainApp = 0,
    kSmKindLoginItem = 1,
    kSmKindAgent = 2,
    kSmKindDaemon = 3,
};

static pthread_mutex_t gSmLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableSet *gSmRegisteredKeys = nil;

static void ksm_ensure_registry_locked(void)
{
    if (!gSmRegisteredKeys)
        gSmRegisteredKeys = [[NSMutableSet alloc] init];
}

static BOOL ksm_is_safe_plist_name(NSString *name)
{
    if (![name isKindOfClass:[NSString class]] || name.length == 0u)
        return NO;
    if ([name isEqualToString:@"."])
        return NO;
    if ([name rangeOfString:@"/"].location != NSNotFound)
        return NO;
    if ([name rangeOfString:@".."].location != NSNotFound)
        return NO;
    for (NSUInteger i = 0u; i < name.length; i++) {
        if ([name characterAtIndex:i] == 0u)
            return NO;
    }
    return YES;
}

static BOOL ksm_mach_service_reachable(NSString *svcName)
{
    if (![svcName isKindOfClass:[NSString class]] || svcName.length == 0u)
        return NO;
    const char *cstr = [svcName UTF8String];
    if (!cstr || cstr[0] == '\0')
        return NO;
    mach_port_t port = MACH_PORT_NULL;
    kern_return_t kr = bootstrap_look_up(bootstrap_port, cstr, &port);
    if (kr == KERN_SUCCESS && port != MACH_PORT_NULL) {
        mach_port_deallocate(mach_task_self(), port);
        return YES;
    }
    return NO;
}

static int ksm_run_launchctl(const char *action, const char *plistPath)
{
    if (!action || !plistPath) return -1;
    const char *bin = (access("/bin/launchctl", X_OK) == 0) ? "/bin/launchctl" : "/usr/bin/launchctl";
    if (access(bin, X_OK) != 0) return -1;

    char *argv[5];
    argv[0] = (char *)bin;
    argv[1] = (char *)action;
    if (strcmp(action, "load") == 0) {
        argv[2] = (char *)"-w";
        argv[3] = (char *)plistPath;
        argv[4] = NULL;
    } else {
        argv[2] = (char *)plistPath;
        argv[3] = NULL;
    }

    pid_t pid = 0;
    int rc = posix_spawn(&pid, bin, NULL, NULL, argv, environ);
    if (rc != 0 || pid <= 0) return -1;
    int st = 0;
    while (waitpid(pid, &st, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    return (WIFEXITED(st) && WEXITSTATUS(st) == 0) ? 0 : -1;
}

@implementation SMAppService {
    NSInteger _kind;
    NSString *_name;
    NSString *_key;
}

- (instancetype)initWithKidoKind:(NSInteger)kind name:(NSString *)name
{
    self = [super init];
    if (self) {
        _kind = kind;
        _name = KSM_COPY(name ?: @"");
        NSString *k = [NSString stringWithFormat:@"%ld:%@", (long)kind, _name];
        _key = KSM_COPY(k);
    }
    return self;
}

- (void)dealloc
{
    KSM_RELEASE(_name);
    KSM_RELEASE(_key);
    KSM_SUPER_DEALLOC();
}

+ (SMAppService *)mainAppService
{
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"main";
    return KSM_AUTORELEASE([[self alloc] initWithKidoKind:kSmKindMainApp name:bid]);
}

+ (SMAppService *)loginItemServiceWithIdentifier:(NSString *)identifier
{
    return KSM_AUTORELEASE([[self alloc] initWithKidoKind:kSmKindLoginItem name:identifier ?: @""]);
}

+ (SMAppService *)agentServiceWithPlistName:(NSString *)plistName
{
    return KSM_AUTORELEASE([[self alloc] initWithKidoKind:kSmKindAgent name:plistName ?: @""]);
}

+ (SMAppService *)daemonServiceWithPlistName:(NSString *)plistName
{
    return KSM_AUTORELEASE([[self alloc] initWithKidoKind:kSmKindDaemon name:plistName ?: @""]);
}

+ (void)openSystemSettingsLoginItems
{
    /* No-op in headless/desktop environments without System Settings pane. */
}

- (NSString *)ksmBundledPlistPath
{
    if (_kind != kSmKindAgent && _kind != kSmKindDaemon)
        return nil;
    if (!ksm_is_safe_plist_name(_name))
        return nil;
    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    if (bundlePath.length == 0u)
        return nil;
    NSString *sub = (_kind == kSmKindAgent)
                        ? @"Contents/Library/LaunchAgents"
                        : @"Contents/Library/LaunchDaemons";
    return [[bundlePath stringByAppendingPathComponent:sub] stringByAppendingPathComponent:_name];
}

- (NSDictionary *)ksmLoadBundledPlist
{
    NSString *path = [self ksmBundledPlistPath];
    if (path.length == 0u)
        return nil;
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
    return [dict isKindOfClass:[NSDictionary class]] ? dict : nil;
}

- (BOOL)ksmAnyMachServiceLiveInPlist:(NSDictionary *)plist
{
    if (!plist) return NO;
    id ms = plist[@"MachServices"];
    if (![ms isKindOfClass:[NSDictionary class]])
        return NO;
    for (id key in (NSDictionary *)ms) {
        if ([key isKindOfClass:[NSString class]] && ksm_mach_service_reachable((NSString *)key))
            return YES;
    }
    return NO;
}

- (NSString *)ksmUserAgentPlistPathForLabel:(NSString *)label
{
    if (!ksm_is_safe_plist_name(label))
        return nil;
    const char *home = getenv("HOME");
    if (!home || home[0] == '\0')
        return nil;
    NSString *dir = [[NSString stringWithUTF8String:home] stringByAppendingPathComponent:@"Library/LaunchAgents"];
    NSString *fname = [label hasSuffix:@".plist"] ? label : [NSString stringWithFormat:@"%@.plist", label];
    return [dir stringByAppendingPathComponent:fname];
}

- (SMAppServiceStatus)status
{
    pthread_mutex_lock(&gSmLock);
    ksm_ensure_registry_locked();
    BOOL inMem = [gSmRegisteredKeys containsObject:_key];
    pthread_mutex_unlock(&gSmLock);

    if (_kind == kSmKindAgent || _kind == kSmKindDaemon) {
        NSDictionary *plist = [self ksmLoadBundledPlist];
        if (!plist)
            return SMAppServiceStatusNotFound;
        if (inMem)
            return SMAppServiceStatusEnabled;
        NSString *label = [plist[@"Label"] isKindOfClass:[NSString class]] ? plist[@"Label"] : nil;
        NSString *userPlist = [self ksmUserAgentPlistPathForLabel:(label.length > 0u ? label : _name)];
        if (userPlist.length > 0u && access([userPlist fileSystemRepresentation], R_OK) == 0)
            return SMAppServiceStatusEnabled;
        return SMAppServiceStatusNotRegistered;
    }

    return inMem ? SMAppServiceStatusEnabled : SMAppServiceStatusNotRegistered;
}

- (BOOL)registerAndReturnError:(NSError **)outError
{
    if (_kind == kSmKindAgent || _kind == kSmKindDaemon) {
        NSDictionary *plist = [self ksmLoadBundledPlist];
        if (!plist) {
            if (outError) {
                *outError = [NSError errorWithDomain:SMAppServiceErrorDomain
                                                code:ENOENT
                                            userInfo:@{ NSLocalizedDescriptionKey: @"Bundled service plist not found" }];
            }
            return NO;
        }
        /* If a MachService declared by the plist is already registered with launchd, succeed immediately. */
        if ([self ksmAnyMachServiceLiveInPlist:plist]) {
            pthread_mutex_lock(&gSmLock);
            ksm_ensure_registry_locked();
            [gSmRegisteredKeys addObject:_key];
            pthread_mutex_unlock(&gSmLock);
            return YES;
        }

        /* Synthesize an executable user LaunchAgent plist resolving BundleProgram relative to mainBundle. */
        NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
        NSString *label = [plist[@"Label"] isKindOfClass:[NSString class]] ? plist[@"Label"] : nil;
        NSString *bundleProg = [plist[@"BundleProgram"] isKindOfClass:[NSString class]] ? plist[@"BundleProgram"] : nil;
        NSArray *progArgs = [plist[@"ProgramArguments"] isKindOfClass:[NSArray class]] ? plist[@"ProgramArguments"] : nil;
        NSString *execPath = nil;
        if (bundleProg.length > 0u && bundlePath.length > 0u) {
            execPath = [bundlePath stringByAppendingPathComponent:bundleProg];
        } else if (progArgs.count > 0u && [progArgs[0] isKindOfClass:[NSString class]]) {
            execPath = progArgs[0];
        }
        if (execPath.length == 0u || access([execPath fileSystemRepresentation], X_OK) != 0) {
            if (outError) {
                *outError = [NSError errorWithDomain:SMAppServiceErrorDomain
                                                code:ENOENT
                                            userInfo:@{ NSLocalizedDescriptionKey: @"Service executable not found" }];
            }
            return NO;
        }

        NSString *dstPath = [self ksmUserAgentPlistPathForLabel:(label.length > 0u ? label : _name)];
        if (dstPath.length == 0u) {
            if (outError) {
                *outError = [NSError errorWithDomain:SMAppServiceErrorDomain
                                                code:EINVAL
                                            userInfo:@{ NSLocalizedDescriptionKey: @"Cannot resolve LaunchAgents destination path" }];
            }
            return NO;
        }
        NSString *dir = [dstPath stringByDeletingLastPathComponent];
        NSError *dirErr = nil;
        if (![[NSFileManager defaultManager] createDirectoryAtPath:dir
                                       withIntermediateDirectories:YES
                                                        attributes:nil
                                                             error:&dirErr]) {
            if (outError) {
                *outError = dirErr ?: [NSError errorWithDomain:SMAppServiceErrorDomain
                                                          code:EIO
                                                      userInfo:@{ NSLocalizedDescriptionKey: @"Failed to create LaunchAgents directory" }];
            }
            return NO;
        }
        NSMutableDictionary *mat = [NSMutableDictionary dictionaryWithDictionary:plist];
        [mat removeObjectForKey:@"BundleProgram"];
        NSMutableArray *args = [NSMutableArray arrayWithObject:execPath];
        if (progArgs.count > 1u) {
            for (NSUInteger i = 1u; i < progArgs.count; i++)
                [args addObject:progArgs[i]];
        }
        mat[@"ProgramArguments"] = args;
        NSError *serErr = nil;
        NSData *xml = [NSPropertyListSerialization dataWithPropertyList:mat
                                                                 format:NSPropertyListXMLFormat_v1_0
                                                                options:0
                                                                  error:&serErr];
        if (!xml || ![xml writeToFile:dstPath atomically:YES]) {
            if (outError) {
                *outError = serErr ?: [NSError errorWithDomain:SMAppServiceErrorDomain
                                                          code:EIO
                                                      userInfo:@{ NSLocalizedDescriptionKey: @"Failed to write user LaunchAgent plist" }];
            }
            return NO;
        }
        if (ksm_run_launchctl("load", [dstPath fileSystemRepresentation]) != 0 &&
            ![self ksmAnyMachServiceLiveInPlist:plist]) {
            unlink([dstPath fileSystemRepresentation]);
            if (outError) {
                *outError = [NSError errorWithDomain:SMAppServiceErrorDomain
                                                code:EIO
                                            userInfo:@{ NSLocalizedDescriptionKey: @"launchctl load failed for service plist" }];
            }
            return NO;
        }
    }

    pthread_mutex_lock(&gSmLock);
    ksm_ensure_registry_locked();
    [gSmRegisteredKeys addObject:_key];
    pthread_mutex_unlock(&gSmLock);
    return YES;
}

- (BOOL)unregisterAndReturnError:(NSError **)outError
{
    (void)outError;
    if (_kind == kSmKindAgent || _kind == kSmKindDaemon) {
        NSDictionary *plist = [self ksmLoadBundledPlist];
        NSString *label = [plist[@"Label"] isKindOfClass:[NSString class]] ? plist[@"Label"] : nil;
        NSString *dstPath = [self ksmUserAgentPlistPathForLabel:(label.length > 0u ? label : _name)];
        if (dstPath.length > 0u && access([dstPath fileSystemRepresentation], R_OK) == 0) {
            (void)ksm_run_launchctl("unload", [dstPath fileSystemRepresentation]);
            unlink([dstPath fileSystemRepresentation]);
        }
    }
    pthread_mutex_lock(&gSmLock);
    ksm_ensure_registry_locked();
    [gSmRegisteredKeys removeObject:_key];
    pthread_mutex_unlock(&gSmLock);
    return YES;
}

- (void)unregisterWithCompletionHandler:(void (^)(NSError * _Nullable error))handler
{
    NSError *err = nil;
    BOOL ok = [self unregisterAndReturnError:&err];
    if (handler)
        handler(ok ? nil : err);
}

@end
