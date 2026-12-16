#import "RebootBridge.h"

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <notify.h>
#import <objc/message.h>
#import <spawn.h>
#import <stdlib.h>
#import <string.h>
#import <sys/sysctl.h>
#import <unistd.h>

extern char **environ;

static BOOL kratius_try_fbs_reboot(void) {
    dlopen(
        "/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices",
        RTLD_LAZY);
    Class cls = NSClassFromString(@"FBSSystemService");
    if (!cls) {
        return NO;
    }
    id service = ((id (*)(id, SEL))objc_msgSend)(cls, sel_registerName("sharedService"));
    if (!service) {
        return NO;
    }
    SEL rebootSel = sel_registerName("reboot");
    if ([service respondsToSelector:rebootSel]) {
        ((void (*)(id, SEL))objc_msgSend)(service, rebootSel);
        return YES;
    }
    return NO;
}

static BOOL kratius_try_graphics_services_reboot(void) {
    void *handle = dlopen(
        "/System/Library/PrivateFrameworks/GraphicsServices.framework/GraphicsServices",
        RTLD_LAZY);
    if (!handle) {
        return NO;
    }
    void (*rebootFn)(void) = dlsym(handle, "GSSystemShutdownReboot");
    if (!rebootFn) {
        rebootFn = dlsym(handle, "GSRebootDevice");
    }
    if (rebootFn) {
        rebootFn();
        return YES;
    }
    return NO;
}

static BOOL kratius_try_sbin_reboot(void) {
    const char *paths[] = { "/usr/sbin/reboot", "/sbin/reboot", NULL };
    for (size_t i = 0; paths[i] != NULL; i++) {
        if (access(paths[i], X_OK) != 0) {
            continue;
        }
        char *argv[] = { (char *)paths[i], NULL };
        pid_t pid = 0;
        if (posix_spawn(&pid, paths[i], NULL, NULL, argv, environ) == 0) {
            return YES;
        }
    }
    return NO;
}

static BOOL kratius_try_launchctl_reboot(void) {
    const char *bin = "/bin/launchctl";
    if (access(bin, X_OK) != 0) {
        return NO;
    }
    char *argv[] = { "launchctl", "reboot", "system", NULL };
    pid_t pid = 0;
    if (posix_spawn(&pid, bin, NULL, NULL, argv, environ) != 0) {
        return NO;
    }
    return YES;
}

static BOOL kratius_try_kernel_reboot(void) {
    sync();
    const int flags[] = { 0, 0x8000, 2, 3, 0x400 };
    for (size_t i = 0; i < sizeof(flags) / sizeof(flags[0]); i++) {
        if (reboot(flags[i]) == 0) {
            return YES;
        }
    }
    return NO;
}

static BOOL kratius_try_notify_reboot(void) {
    const char *names[] = {
        "com.apple.coreservices.restartshutdown",
        "com.apple.springboard.restart",
        NULL,
    };
    BOOL posted = NO;
    for (size_t i = 0; names[i] != NULL; i++) {
        if (notify_post(names[i]) == NOTIFY_STATUS_OK) {
            posted = YES;
        }
    }
    return posted;
}

bool VToolRebootDevice(void) {
    if (kratius_try_fbs_reboot()) {
        return true;
    }
    if (kratius_try_graphics_services_reboot()) {
        return true;
    }
    if (kratius_try_sbin_reboot()) {
        return true;
    }
    if (kratius_try_launchctl_reboot()) {
        return true;
    }
    if (kratius_try_kernel_reboot()) {
        return true;
    }
    return kratius_try_notify_reboot();
}

static bool vtool_is_debugger_attached(void) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
    struct kinfo_proc info;
    memset(&info, 0, sizeof(info));
    size_t size = sizeof(info);
    if (sysctl(mib, 4, &info, &size, NULL, 0) == 0) {
        return (info.kp_proc.p_flag & P_TRACED) != 0;
    }
    return false;
}

static void vtool_deny_debugger_attach(void) {
    typedef int (*ptrace_fn)(int, pid_t, caddr_t, int);
    ptrace_fn ptrace_ptr = (ptrace_fn)dlsym(RTLD_DEFAULT, "ptrace");
    if (ptrace_ptr) {
        ptrace_ptr(31 /* PT_DENY_ATTACH */, 0, 0, 0);
    }
}

static bool vtool_has_hook_dylib(void) {
    static const char *const blocked[] = {
        "frida",
        "fridagadget",
        "mobilesubstrate",
        "cydiasubstrate",
        "substrate",
        "substitute",
        "ellekit",
        "cycript",
        "tweakinject",
        "sslkillswitch",
    };
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) {
            continue;
        }
        for (size_t j = 0; j < sizeof(blocked) / sizeof(blocked[0]); j++) {
            if (strcasestr(name, blocked[j]) != NULL) {
                return true;
            }
        }
    }
    return false;
}

void VToolSecurityGuardCheck(void) {
    vtool_deny_debugger_attach();
    if (vtool_is_debugger_attached() || vtool_has_hook_dylib()) {
        _exit(0);
    }
}