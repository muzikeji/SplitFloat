//
//  DXTweakGuard.m
//  MuziAuthShield
//

#import "DXTweakGuard.h"
#import <sys/sysctl.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <unistd.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <string.h>
#import <string.h>

// iOS SDK 无 <sys/ptrace.h>（macOS only），手动声明 ptrace 与 PT_DENY_ATTACH
#ifndef PT_DENY_ATTACH
#define PT_DENY_ATTACH 31
#endif
extern int ptrace(int _request, pid_t _pid, void *_addr, int _data);

static NSUInteger gCheckpoints = 0;
static NSTimeInterval gLastAuthSuccess = 0;

@implementation DXTweakGuard

+ (void)denyDebuggerAttach {
#if !defined(__arm64__) || defined(DEBUG)
    // 便于开发调试；Release 构建保留
#endif
    ptrace(PT_DENY_ATTACH, 0, 0, 0);
}

+ (BOOL)isDebuggerAttached {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    struct kinfo_proc info;
    memset(&info, 0, sizeof(info));
    size_t size = sizeof(info);
    if (sysctl(mib, 4, &info, &size, NULL, 0) != 0) return NO;
    return (info.kp_proc.p_flag & P_TRACED) != 0;
}

+ (BOOL)isInjectionDetected {
    // 1) 已加载镜像中是否存在常见注入模块
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (strstr(name, "Frida") || strstr(name, "frida") ||
            strstr(name, "cycript") || strstr(name, "libhooker") ||
            strstr(name, "Substrate") || strstr(name, "substitute")) {
            return YES;
        }
    }
    // 2) Frida 默认会监听 27042 端口（轻量探测，仅在可疑时使用，避免每次启动阻塞）
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s >= 0) {
        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_port = htons(27042);
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        BOOL listening = (connect(s, (struct sockaddr *)&addr, sizeof(addr)) == 0);
        close(s);
        if (listening) return YES;
    }
    return NO;
}

+ (BOOL)isEnvironmentSuspicious {
    if ([self isDebuggerAttached]) return YES;
    if ([self isInjectionDetected]) return YES;
    return NO;
}

+ (void)noteAuthSuccess {
    gLastAuthSuccess = [[NSDate date] timeIntervalSince1970];
    gCheckpoints++;
}

+ (NSUInteger)integrityCheckpoints {
    return gCheckpoints;
}

@end
