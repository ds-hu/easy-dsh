// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// ISHRuntime.m
// Easy DSH
//
// In-process iSH aarch64 environment: boot, command execution, sandbox
// filesystem and the iOS safety machinery (fault containment, memory guard).
//
// iSH is GPLv3 with the iOS App Store exception; this file is part of the Easy
// DSH iOS combined work (see ios/sandbox/NOTICE). It is written against the
// iSH C API and follows the shape of OpenMinis src/ios/iSH/ISHKernel.m and
// ISHShellExecutor.m (GPLv3). Differences that matter for an embedded,
// host-controlled environment:
//
//   * Commands run in process groups stamped with an opaque fs_context so the
//     kernel's 60s idle safety valve (see ios/sandbox/patches/0003) cannot
//     mistake an idle `dsh web` event loop for a hang.
//   * Exit statuses come through the patched exit hook (0001), matched by
//     guest pid, because the app owns several concurrent commands.
//   * Every kernel call made from an app thread runs with `current` pointing
//     at the init task: the app is not a guest thread, so the kernel's
//     thread-local task pointer would otherwise be NULL or stale.
//   * A SIGSEGV inside the emulator is recovered the same way the iSH host CLI
//     recovers from its JIT: the guest gets a fault to handle instead of the
//     app dying. Any other guest crash parks only that guest thread.
//
// Threading contract (all of this bridges into a Flutter method channel):
//   _execQueue    creates guest tasks; iSH's task creation is not reentrant.
//   _controlQueue timers, run bookkeeping, signal delivery.
//   caller's queue every -list/-read/... method runs on the bridge's serial
//                 work queue, so the kernel sees one filesystem call at a time.
//   main queue    only the documented completion/output blocks.

#import "ISHRuntime.h"

#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#import <mach/mach.h>
#import <mach/task_info.h>
#import <dispatch/dispatch.h>
#import <execinfo.h>
#import <pthread.h>
#import <signal.h>
#import <sys/ucontext.h>
#import <sys/stat.h>
#import <sys/utsname.h>
#import <sys/un.h>
#import <sys/select.h>
#import <netdb.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <resolv.h>
#import <unistd.h>
#import <fcntl.h>
#import <poll.h>
#import <errno.h>
#import <stdatomic.h>
#import <string.h>
#import <stdlib.h>
#import <time.h>

#ifndef ISH_INTERNAL
#define ISH_INTERNAL 1
#endif

// iSH's C headers use C11 `static_assert`. Xcode compiles the Runner sources
// as gnu99 (GCC_C_LANGUAGE_STANDARD in project.pbxproj), where <assert.h>
// leaves static_assert undefined, so supply the C11 spelling clang accepts as
// an extension. Sandbox.xcconfig also asks for gnu11; this keeps the bridge
// compiling even if another target setting wins over the xcconfig.
#include <assert.h>
#ifndef static_assert
#define static_assert _Static_assert
#endif

#include "ish/misc.h"
#include "ish/debug.h"
#include "ish/kernel/init.h"
#include "ish/kernel/task.h"
#include "ish/kernel/calls.h"
#include "ish/kernel/fs.h"
#include "ish/kernel/signal.h"
#include "ish/kernel/errno.h"
#include "ish/fs/fd.h"
#include "ish/fs/dev.h"
#include "ish/fs/devices.h"
#include "ish/fs/tty.h"
#include "ish/fs/real.h"
#include "ish/fs/path.h"
#include "ish/fs/stat.h"

// Generated at build time from the emulator's cpu_state layout; the fault
// handler below must not hard-code these offsets (they move when the engine
// changes). ios/sandbox/build_ish.sh copies the header into build/include.
#include "ish/cpu-offsets.h"

NSString *const ISHErrorDomain = @"easy_dsh.ish";

NSString *const ISHEntryNameKey = @"name";
NSString *const ISHEntryPathKey = @"path";
NSString *const ISHEntryIsDirectoryKey = @"isDirectory";
NSString *const ISHEntrySizeKey = @"size";
NSString *const ISHEntryModifiedKey = @"modified";

static NSString *const ISHSandboxPath = @"/root";
static const char *const ISHSandboxPathC = "/root";
static const size_t ISHSandboxPathLength = 5;

// 0.3.2 kept the file-manager root in /workspace. Boot moves anything left
// there into /root once, so an updated app still shows those files.
static const char *const ISHLegacyWorkspacePathC = "/workspace";

// A macro, not a const: the run slots are file-scope arrays and C only
// accepts integer constant expressions as their size.
#define ISHMaxRuns 8
static const NSTimeInterval ISHExitGrace = 0.25;
static const NSTimeInterval ISHForceFinish = 5.0;
// MAX_PATH (4096) is iSH's own limit and the minimum size path_normalize()
// accepts for its output buffer, so every guest path buffer is MAX_PATH + 1.
// A macro rather than a const: the C buffers below are sized with it, and an
// integer constant expression keeps them off the VLA path.
#define ISHMaxPath MAX_PATH
static const size_t ISHMaxCommandBytes = 60 * 1024;

#pragma mark - Errors

static NSError *ISHError(ISHErrorCode code, NSString *message) {
    return [NSError errorWithDomain:ISHErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message}];
}

static NSError *ISHErrorErrno(ISHErrorCode code, NSString *what, int error) {
    const char *description = strerror(error);
    if (description == NULL) {
        description = "unknown error";
    }
    return ISHError(code, [NSString stringWithFormat:@"%@: %@", what,
                                                     @(description)]);
}

static void ISHSetError(NSError **error, NSError *value) {
    if (error != NULL) {
        *error = value;
    }
}

#pragma mark - Kernel-level state

// The init task, borrowed as `current` for app-side kernel calls. Written once
// during boot and read-only afterwards.
static struct task *g_initTask = NULL;

// iSH has no reboot: PID 1 exists for the life of the process.
static BOOL gKernelBooted = NO;
static NSString *gRootfsPath = nil;

// Exit hook state. The hook runs under pids_lock in the exiting guest thread,
// so it may only do lock-free stores; the 100ms monitor turns them into run
// completions on the control queue.
static _Atomic(int) g_runId[ISHMaxRuns];
static _Atomic(int) g_runPid[ISHMaxRuns];
static _Atomic(int) g_runExitSeen[ISHMaxRuns];
static _Atomic(int) g_runExitStatus[ISHMaxRuns];

// Kernel console (diagnostics only; commands get their own pipes).
static NSLock *gConsoleLock = nil;
static NSMutableString *gConsoleLog = nil;

#pragma mark - Console TTY driver

static int ish_console_write(struct tty *tty, const void *buffer, size_t length, bool blocking) {
    if (length == 0 || buffer == NULL) {
        return 0;
    }
    NSData *data = [NSData dataWithBytes:buffer length:length];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (text != nil && gConsoleLock != nil) {
        [gConsoleLock lock];
        [gConsoleLog appendString:text];
        if (gConsoleLog.length > 8192) {
            [gConsoleLog deleteCharactersInRange:NSMakeRange(0, gConsoleLog.length - 8192)];
        }
        [gConsoleLock unlock];
    }
#if DEBUG
    NSLog(@"[ish] %@", text ?: @"<non-utf8 console output>");
#endif
    return (int)length;
}

static int ish_console_init(struct tty *tty) {
    return 0;
}

static void ish_console_cleanup(struct tty *tty) {
}

static struct tty_driver_ops ish_console_ops = {
    .init = ish_console_init,
    .write = ish_console_write,
    .cleanup = ish_console_cleanup,
};

DEFINE_TTY_DRIVER(ish_console_driver, &ish_console_ops, TTY_CONSOLE_MAJOR, 8);

#pragma mark - Exit hook

static void ish_run_exit_hook(struct task *task, int code) {
    if (task == NULL) {
        return;
    }
    int pid = (int)task->pid;
    for (int i = 0; i < ISHMaxRuns; i++) {
        if (atomic_load_explicit(&g_runPid[i], memory_order_relaxed) == pid &&
            atomic_load_explicit(&g_runExitSeen[i], memory_order_relaxed) == 0) {
            atomic_store_explicit(&g_runExitStatus[i], code, memory_order_relaxed);
            atomic_store_explicit(&g_runExitSeen[i], 1, memory_order_release);
            return;
        }
    }
}

#pragma mark - die() containment

static void ish_die_handler(const char *message) {
    char buffer[4096];
    int length = snprintf(buffer, sizeof(buffer), "\n=== iSH FATAL: %s ===\n",
                          message != NULL ? message : "(no message)");
    if (length > 0) {
        (void)write(STDERR_FILENO, buffer, (size_t)length);
    }
    NSLog(@"ISHRuntime: iSH die(): %s", message != NULL ? message : "(null)");
    sigset_t all;
    sigfillset(&all);
    pthread_sigmask(SIG_BLOCK, &all, NULL);
    for (;;) {
        select(0, NULL, NULL, NULL, NULL);
    }
}

#pragma mark - Fault handling and JIT crash recovery

// Emulator thread-local state (asbestos.c / kernel/calls.c). Not in headers.
extern __thread volatile sig_atomic_t in_jit;
extern __thread volatile uint64_t jit_saved_pc;
extern __thread volatile uint64_t jit_last_host_fault;
extern __thread volatile uint64_t jit_last_x7;
extern __thread volatile uint64_t jit_last_x10;
extern __thread volatile int jit_crash_count;
extern __thread int ish_thread_marker;
extern void jit_crash_trampoline(void);

// The emulator threads that run guest code mark themselves; everything else
// (Flutter, URLSession, GCD) must keep normal crash reporting for real bugs.
static BOOL ish_on_emulator_thread(void) {
    return ish_thread_marker != 0;
}

static void ish_park_current_thread(void) {
    sigset_t all;
    sigfillset(&all);
    pthread_sigmask(SIG_BLOCK, &all, NULL);
    for (;;) {
        select(0, NULL, NULL, NULL, NULL);
    }
}

// SIGSEGV/SIGBUS inside guest execution: either recover it as a guest fault
// (the JIT path) or park the guest thread. Never abort the app, and never
// intercept a signal on a non-emulator thread.
static void ish_fault_handler(int signalNumber, siginfo_t *info, void *context) {
    if (!ish_on_emulator_thread()) {
        struct sigaction defaultAction = {0};
        defaultAction.sa_handler = SIG_DFL;
        sigaction(signalNumber, &defaultAction, NULL);
        raise(signalNumber);
        return;
    }

    if ((signalNumber == SIGSEGV || signalNumber == SIGBUS) && in_jit) {
#if defined(__aarch64__)
        ucontext_t *unified = (ucontext_t *)context;
        // _cpu is passed in x1 (the emulator's fiber frame holds cpu_state).
        uint64_t cpuPointer = unified->uc_mcontext->__ss.__x[1];
        uint64_t x7 = unified->uc_mcontext->__ss.__x[7];
        uint64_t x10 = unified->uc_mcontext->__ss.__x[10];
        uint64_t guestAddress = (x7 - x10) & 0xffffffffffffULL;
        uint64_t esr = unified->uc_mcontext->__es.__esr;

        jit_last_host_fault = (uint64_t)info->si_addr;
        jit_last_x7 = x7;
        jit_last_x10 = x10;
        jit_crash_count++;

        *(uint64_t *)(cpuPointer + CPU_segfault_addr) = guestAddress;
        // bool, not int: the field is one byte and an int store would spill
        // into the padding before trapno.
        *(bool *)(cpuPointer + CPU_segfault_was_write) = (esr & 0x40) != 0;
        *(uint64_t *)(cpuPointer + CPU_pc) = (uint64_t)jit_saved_pc;

        // Hand control back to fiber_exit through the assembly trampoline so
        // the block returns INT_JIT_CRASH and the guest sees a page fault.
        uint64_t exitStackPointer = *(uint64_t *)(cpuPointer + LOCAL_jit_exit_sp);
        unified->uc_mcontext->__ss.__sp = exitStackPointer;
        unified->uc_mcontext->__ss.__pc = (uint64_t)jit_crash_trampoline;

        sigset_t unblock;
        sigemptyset(&unblock);
        sigaddset(&unblock, signalNumber);
        sigprocmask(SIG_UNBLOCK, &unblock, NULL);
        return;
#endif
    }

    char buffer[512];
    int length = snprintf(buffer, sizeof(buffer),
                          "\n=== iSH guest fault: signal %d at %p (jit=%d, crashes=%d) ===\n",
                          signalNumber, info != NULL ? info->si_addr : NULL,
                          (int)in_jit, (int)jit_crash_count);
    if (length > 0) {
        (void)write(STDERR_FILENO, buffer, (size_t)length);
    }
    void *frames[24];
    int count = backtrace(frames, 24);
    backtrace_symbols_fd(frames, count, STDERR_FILENO);
    ish_park_current_thread();
}

static void ish_install_fault_handler(void) {
    // A fixed size rather than SIGSTKSZ: recent Darwin SDKs define SIGSTKSZ in
    // terms of sysconf(), which is not a constant expression and cannot size a
    // static array. 64 KiB is the usual MINSIGSTKSZ-safe stack for a handler
    // that only reads registers and writes to stderr.
    static char alternateStack[64 * 1024];
    stack_t stack = {.ss_sp = alternateStack, .ss_size = sizeof(alternateStack)};
    sigaltstack(&stack, NULL);

    struct sigaction action = {0};
    action.sa_sigaction = ish_fault_handler;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigaction(SIGSEGV, &action, NULL);
    sigaction(SIGBUS, &action, NULL);
    sigaction(SIGILL, &action, NULL);
    sigaction(SIGTRAP, &action, NULL);
}

#pragma mark - Memory governor

// Every guest process lives in this app's address space. A burst of forks can
// push the physical footprint past what Jetsam tolerates, and the system then
// kills the app. iSH exposes a fork guard that runs on the forking guest thread
// before a task is created, with no kernel locks held; blocking there applies
// backpressure without failing forks (busybox xargs does not retry a failed
// fork). We only wait under real system memory pressure and until the footprint
// falls below a device-scaled ceiling, capped at 2s: a high-but-healthy
// footprint (large model, loaded WebView) must not stall every trivial command.
static _Atomic(uint64_t) g_footprintCeiling = 0;
static _Atomic(int) g_memoryPressure = 0; // 0 normal, 1 warn, 2 critical
static dispatch_source_t g_pressureSource = nil;

static void ish_memory_pressure_changed(dispatch_source_t source) {
    unsigned long pressure = dispatch_source_get_data(source);
    int level = 0;
    if ((pressure & DISPATCH_MEMORYPRESSURE_CRITICAL) != 0) {
        level = 2;
    } else if ((pressure & DISPATCH_MEMORYPRESSURE_WARN) != 0) {
        level = 1;
    }
    atomic_store_explicit(&g_memoryPressure, level, memory_order_relaxed);
}

static uint64_t ish_phys_footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t result = task_info(mach_task_self(), TASK_VM_INFO,
                                     (task_info_t)&info, &count);
    if (result != KERN_SUCCESS) {
        return 0;
    }
    return (uint64_t)info.phys_footprint;
}

static int ish_fork_guard(void) {
    uint64_t footprint = ish_phys_footprint();
    uint64_t ceiling = atomic_load_explicit(&g_footprintCeiling, memory_order_relaxed);
    if (footprint <= ceiling) {
        return 0;
    }
    int pressure = atomic_load_explicit(&g_memoryPressure, memory_order_relaxed);
    if (pressure == 0 && footprint <= ceiling * 2) {
        return 0;
    }
    const uint64_t waitStepMicroseconds = 50 * 1000;
    uint64_t waited = 0;
    while (waited < 2000 * 1000) {
        usleep((useconds_t)waitStepMicroseconds);
        waited += waitStepMicroseconds;
        uint64_t footprintNow = ish_phys_footprint();
        if (footprintNow <= ceiling) {
            return 0;
        }
        if (atomic_load_explicit(&g_memoryPressure, memory_order_relaxed) == 0 &&
            footprintNow <= ceiling * 2) {
            return 0;
        }
    }
    NSLog(@"ISHRuntime: memory guard timeout with footprint %.1fMB (ceiling %.1fMB)",
          (double)footprint / (1024.0 * 1024.0), (double)ceiling / (1024.0 * 1024.0));
    return 0;
}

static void ish_start_memory_governor(void) {
    uint64_t physical = (uint64_t)[[NSProcessInfo processInfo] physicalMemory];
    uint64_t ceiling = physical / 4;
    if (ceiling < 500ULL * 1024 * 1024) {
        ceiling = 500ULL * 1024 * 1024;
    }
    if (ceiling > 2048ULL * 1024 * 1024) {
        ceiling = 2048ULL * 1024 * 1024;
    }
    atomic_store(&g_footprintCeiling, ceiling);

    dispatch_source_t source = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
        DISPATCH_MEMORYPRESSURE_NORMAL | DISPATCH_MEMORYPRESSURE_WARN |
            DISPATCH_MEMORYPRESSURE_CRITICAL,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    if (source != NULL) {
        dispatch_source_set_event_handler(source, ^{
            ish_memory_pressure_changed(source);
        });
        dispatch_resume(source);
        g_pressureSource = source;
    }
    NSLog(@"ISHRuntime: memory guard armed, ceiling %.0fMB (device %.0fMB)",
          (double)ceiling / (1024.0 * 1024.0), (double)physical / (1024.0 * 1024.0));
}

// Moves entries from the 0.3.2 /workspace directory into /root, one at a time.
// Existing names win, unreadable entries are left alone, and a fresh image
// (no /workspace) returns immediately. Called at boot before any guest command
// or filesystem call can observe the old layout.
static void ish_migrate_legacy_workspace(void) {
    struct statbuf legacyStat;
    if (generic_statat(AT_PWD, ISHLegacyWorkspacePathC, &legacyStat, true) < 0 ||
        !S_ISDIR(legacyStat.mode)) {
        return;
    }
    for (;;) {
        struct fd *directory = generic_open(ISHLegacyWorkspacePathC,
                                            O_RDONLY_ | O_DIRECTORY_, 0);
        if (IS_ERR(directory)) {
            return;
        }
        char name[ISHMaxPath + 1] = {0};
        struct dir_entry entry;
        while (true) {
            int read = directory->ops->readdir(directory, &entry);
            if (read <= 0) {
                break;
            }
            if (strcmp(entry.name, ".") == 0 || strcmp(entry.name, "..") == 0) {
                continue;
            }
            char target[ISHMaxPath + 1];
            int written = snprintf(target, sizeof(target), "%s/%s",
                                   ISHSandboxPathC, entry.name);
            if (written < 0 || (size_t)written >= sizeof(target)) {
                continue;
            }
            struct statbuf targetStat;
            if (generic_statat(AT_PWD, target, &targetStat, true) >= 0) {
                continue;
            }
            snprintf(name, sizeof(name), "%s", entry.name);
            break;
        }
        fd_close(directory);
        if (name[0] == '\0') {
            return;
        }
        char source[ISHMaxPath + 1];
        char target[ISHMaxPath + 1];
        snprintf(source, sizeof(source), "%s/%s", ISHLegacyWorkspacePathC, name);
        snprintf(target, sizeof(target), "%s/%s", ISHSandboxPathC, name);
        if (generic_renameat(AT_PWD, source, AT_PWD, target) < 0) {
            return;
        }
    }
}

#pragma mark - Kernel helpers (called with `current` = init)

static struct task *ish_enter_kernel(void) {
    struct task *previous = current;
    current = g_initTask;
    return previous;
}

static void ish_leave_kernel(struct task *previous) {
    current = previous;
}

// Canonicalises a guest path and requires it to stay inside /root, the one
// sandbox. path_normalize resolves every symlink, so a symlink inside the
// sandbox that points outside it is rejected by the prefix check below.
static int ish_resolve_sandbox_path(NSString *rawPath, BOOL allowRoot,
                                      char out[ISHMaxPath + 1]) {
    if (rawPath == nil || rawPath.length == 0 || ![rawPath hasPrefix:@"/"]) {
        return _EINVAL;
    }
    const char *utf8 = rawPath.UTF8String;
    if (utf8 == NULL || strlen(utf8) >= ISHMaxPath) {
        return _ENAMETOOLONG;
    }
    int error = path_normalize(AT_PWD, utf8, out, N_SYMLINK_FOLLOW);
    if (error < 0) {
        return error;
    }
    if (strcmp(out, ISHSandboxPathC) == 0) {
        return allowRoot ? 0 : _EACCES;
    }
    if (strncmp(out, ISHSandboxPathC, ISHSandboxPathLength) != 0 ||
        out[ISHSandboxPathLength] != '/') {
        return _EACCES;
    }
    return 0;
}

static int ish_mkdirs_for(const char *absolutePath) {
    char partial[ISHMaxPath + 1];
    size_t length = strlen(absolutePath);
    if (length >= sizeof(partial)) {
        return _ENAMETOOLONG;
    }
    memcpy(partial, absolutePath, length + 1);
    for (size_t i = 1; i < length; i++) {
        if (partial[i] != '/') {
            continue;
        }
        partial[i] = '\0';
        int error = generic_mkdirat(AT_PWD, partial, 0755);
        partial[i] = '/';
        if (error < 0 && error != _EEXIST) {
            return error;
        }
    }
    return 0;
}

static int ish_ensure_parent(const char *absolutePath) {
    const char *slash = strrchr(absolutePath, '/');
    if (slash == NULL || slash == absolutePath) {
        return 0;
    }
    size_t length = (size_t)(slash - absolutePath);
    char parent[ISHMaxPath + 1];
    if (length >= sizeof(parent)) {
        return _ENAMETOOLONG;
    }
    memcpy(parent, absolutePath, length);
    parent[length] = '\0';
    return ish_mkdirs_for(parent);
}

static int ish_write_all(struct fd *fd, const void *buffer, size_t length) {
    const uint8_t *bytes = (const uint8_t *)buffer;
    size_t written = 0;
    while (written < length) {
        ssize_t chunk = fd->ops->write(fd, bytes + written, length - written);
        if (chunk < 0) {
            return (int)chunk;
        }
        if (chunk == 0) {
            return _EIO;
        }
        written += (size_t)chunk;
    }
    return 0;
}

static int ish_write_guest_file(const char *path, const void *buffer, size_t length) {
    int error = ish_ensure_parent(path);
    if (error < 0) {
        return error;
    }
    struct fd *fd = generic_open(path, O_WRONLY_ | O_CREAT_ | O_TRUNC_, 0644);
    if (IS_ERR(fd)) {
        return (int)PTR_ERR(fd);
    }
    error = ish_write_all(fd, buffer, length);
    fd_close(fd);
    return error;
}

static int ish_delete_tree_at(const char *path, int depth) {
    if (depth > 64) {
        return _ELOOP;
    }
    struct statbuf stat;
    int error = generic_statat(AT_PWD, path, &stat, true);
    if (error < 0) {
        return error;
    }
    if (!S_ISDIR(stat.mode)) {
        return generic_unlinkat(AT_PWD, path);
    }
    struct fd *directory = generic_open(path, O_RDONLY_ | O_DIRECTORY_, 0);
    if (IS_ERR(directory)) {
        return (int)PTR_ERR(directory);
    }
    struct dir_entry entry;
    int result = 0;
    while (true) {
        int read = directory->ops->readdir(directory, &entry);
        if (read < 0) {
            result = read;
            break;
        }
        if (read == 0) {
            break;
        }
        if (strcmp(entry.name, ".") == 0 || strcmp(entry.name, "..") == 0) {
            continue;
        }
        char child[ISHMaxPath + 1];
        int written = snprintf(child, sizeof(child), "%s/%s", path, entry.name);
        if (written < 0 || (size_t)written >= sizeof(child)) {
            result = _ENAMETOOLONG;
            break;
        }
        int childError = ish_delete_tree_at(child, depth + 1);
        if (childError < 0) {
            result = childError;
            break;
        }
    }
    fd_close(directory);
    if (result < 0) {
        return result;
    }
    return generic_rmdirat(AT_PWD, path);
}

// The guest's musl sends DNS queries itself over a socket that the kernel maps
// to a host socket, so resolv.conf must name resolvers the host network can
// actually reach. Copy the device resolvers (the same list iOS apps get) and
// fall back to well-known public ones when none are configured. 127.0.0.1 is
// deliberately never written: nothing is guaranteed to listen there, and musl
// would wait out its resolver timeout before trying the next entry.
static void ish_write_resolv_conf(void) {
    NSMutableString *contents = [NSMutableString string];
    struct __res_state resolver;
    memset(&resolver, 0, sizeof(resolver));
    if (res_ninit(&resolver) == 0) {
        union res_sockaddr_union servers[NI_MAXSERV];
        int count = res_getservers(&resolver, servers, NI_MAXSERV);
        for (int index = 0; index < count; index++) {
            char text[INET6_ADDRSTRLEN] = {0};
            if (servers[index].sin.sin_family == AF_INET) {
                if (inet_ntop(AF_INET, &servers[index].sin.sin_addr, text,
                              sizeof(text)) != NULL) {
                    [contents appendFormat:@"nameserver %s\n", text];
                }
            } else if (servers[index].sin.sin_family == AF_INET6) {
                if (inet_ntop(AF_INET6, &servers[index].sin6.sin6_addr, text,
                              sizeof(text)) != NULL) {
                    [contents appendFormat:@"nameserver %s\n", text];
                }
            }
        }
        res_nclose(&resolver);
    }
    if ([contents rangeOfString:@"nameserver"].location == NSNotFound) {
        [contents appendString:@"nameserver 8.8.8.8\nnameserver 8.8.4.4\n"];
    }
    NSData *encoded = [contents dataUsingEncoding:NSUTF8StringEncoding];
    struct task *previous = ish_enter_kernel();
    ish_write_guest_file("/etc/resolv.conf", encoded.bytes, encoded.length);
    ish_leave_kernel(previous);
}

static void ish_write_hosts_file(void) {
    const char *hosts = "127.0.0.1 localhost\n"
                        "::1 localhost ip6-localhost\n";
    struct task *previous = ish_enter_kernel();
    ish_write_guest_file("/etc/hosts", hosts, strlen(hosts));
    ish_leave_kernel(previous);
}

#pragma mark - Unix socket prefix

// Guest AF_UNIX sockets become host files under a prefix. The host's default
// /tmp is not writable inside the app sandbox, so point the kernel at the
// app's temporary directory before any guest process binds a socket.
extern const char *sock_tmp_prefix;

static void ish_configure_unix_socket_prefix(void) {
#if TARGET_OS_SIMULATOR
    // /tmp is writable in the simulator and its container path is long enough
    // to risk sun_path; keep the kernel default.
#else
    NSString *temporary = NSTemporaryDirectory();
    // The resolved form starts with /private; dropping it keeps the prefix
    // within sun_path (104 bytes) after the kernel appends "<pid>.<id>".
    if ([temporary hasPrefix:@"/private"]) {
        temporary = [temporary substringFromIndex:strlen("/private")];
    }
    NSString *prefix = [temporary stringByAppendingString:@"ishsock"];
    size_t capacity = sizeof(((struct sockaddr_un *)0)->sun_path);
    if ([prefix lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 16 < capacity) {
        sock_tmp_prefix = strdup(prefix.UTF8String);
    } else {
        NSLog(@"ISHRuntime: temp dir too long for AF_UNIX prefix, keeping default");
    }
#endif
}

#pragma mark - Run state

@interface ISHRunState : NSObject
@property(nonatomic) int runId;
@property(nonatomic) int slot;
@property(nonatomic) int stdoutFd;
@property(nonatomic) int stderrFd;
@property(nonatomic) uint64_t deadlineMs;
@property(nonatomic) uint64_t forceFinishAtMs;
@property(nonatomic) BOOL timedOut;
@property(nonatomic) BOOL cancelled;
@property(nonatomic) BOOL finished;
@property(nonatomic, copy) ISHOutputChunkBlock onChunk;
@property(nonatomic, copy) ISHRunExitBlock onExit;
@end

@implementation ISHRunState
@end

static uint64_t ish_now_ms(void) {
    struct timespec timestamp;
    clock_gettime(CLOCK_MONOTONIC, &timestamp);
    return (uint64_t)timestamp.tv_sec * 1000ULL +
           (uint64_t)timestamp.tv_nsec / 1000000ULL;
}

static NSString *ish_posix_timezone(void) {
    NSTimeZone *zone = [NSTimeZone systemTimeZone];
    NSInteger seconds = zone.secondsFromGMT;
    NSInteger hours = seconds / 3600;
    NSInteger minutes = labs(seconds % 3600) / 60;
    if (minutes != 0) {
        return [NSString stringWithFormat:@"LCL%+ld:%02ld", (long)-hours, (long)minutes];
    }
    return [NSString stringWithFormat:@"LCL%+ld", (long)-hours];
}

#pragma mark - ISHRuntime

@interface ISHRuntime ()

- (NSError *)startRunState:(ISHRunState *)state
                   command:(NSString *)command
                       cwd:(NSString *)cwd
               environment:(NSDictionary<NSString *, NSString *> *)environment;
- (void)startReaderForFd:(int)fd
                   runId:(int)runId
                    slot:(int)slot
                  stderr:(BOOL)stderrStream
                 onChunk:(ISHOutputChunkBlock)onChunk;
- (void)pollRuns;
- (void)terminatePid:(int)pid state:(ISHRunState *)state;
- (void)sendSignalToProcessTree:(int)pid signal:(int)signal;
- (void)finishRunState:(ISHRunState *)state exitStatus:(int)status;
@end

@implementation ISHRuntime {
    dispatch_queue_t _execQueue;
    dispatch_queue_t _controlQueue;
    NSMutableDictionary<NSNumber *, ISHRunState *> *_runs;
    NSObject *_runsLock;
    dispatch_source_t _monitorTimer;
    int _nextSlotHint;
}

+ (ISHRuntime *)shared {
    static ISHRuntime *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[ISHRuntime alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _execQueue = dispatch_queue_create("easy_dsh.ish.exec", DISPATCH_QUEUE_SERIAL);
        _controlQueue = dispatch_queue_create("easy_dsh.ish.control", DISPATCH_QUEUE_SERIAL);
        _runs = [NSMutableDictionary dictionary];
        _runsLock = [[NSObject alloc] init];
        _nextSlotHint = 0;
        gConsoleLock = [[NSLock alloc] init];
        gConsoleLog = [NSMutableString string];
        for (int i = 0; i < ISHMaxRuns; i++) {
            atomic_store(&g_runId[i], 0);
            atomic_store(&g_runPid[i], 0);
            atomic_store(&g_runExitSeen[i], 0);
            atomic_store(&g_runExitStatus[i], 0);
        }
    }
    return self;
}

- (BOOL)booted {
    return gKernelBooted;
}

#pragma mark Boot

- (BOOL)bootWithRootfsPath:(NSString *)rootfsDir error:(NSError **)error {
    if (gKernelBooted) {
        if (gRootfsPath != nil && [gRootfsPath isEqualToString:rootfsDir]) {
            return YES;
        }
        ISHSetError(error, ISHError(ISHErrorBootFailed,
                                    @"the iSH kernel is already booted with a different "
                                    @"root filesystem; restart the app to use this one"));
        return NO;
    }

    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSString *dataPath = [rootfsDir stringByAppendingPathComponent:@"data"];
    NSString *metaPath = [rootfsDir stringByAppendingPathComponent:@"meta.db"];
    BOOL isDirectory = NO;
    if (![fileManager fileExistsAtPath:dataPath isDirectory:&isDirectory] || !isDirectory) {
        ISHSetError(error, ISHError(ISHErrorRootfsMissing,
                                    [NSString stringWithFormat:@"%@ has no fakefs data/",
                                                               rootfsDir]));
        return NO;
    }
    NSDictionary *metaAttributes = [fileManager attributesOfItemAtPath:metaPath error:NULL];
    if (metaAttributes == nil || [metaAttributes[NSFileSize] unsignedLongLongValue] < 512) {
        ISHSetError(error, ISHError(ISHErrorRootfsMissing,
                                    [NSString stringWithFormat:@"%@ has no usable meta.db",
                                                               rootfsDir]));
        return NO;
    }
    if (![fileManager fileExistsAtPath:[dataPath stringByAppendingPathComponent:@"bin/sh"]]) {
        ISHSetError(error, ISHError(ISHErrorRootfsMissing, @"the rootfs has no /bin/sh"));
        return NO;
    }

    // 1. Containment first: from here on, guest faults must not kill the app.
    ish_install_fault_handler();
    die_handler = ish_die_handler;

    // 2. Mount fakefs as / and become PID 1. Must run off the main thread:
    //    this opens the data directory and the SQLite metadata synchronously.
    int mountError = mount_root(&fakefs, dataPath.UTF8String);
    if (mountError < 0) {
        ISHSetError(error, ISHErrorErrno(ISHErrorBootFailed, @"mount_root failed", mountError));
        return NO;
    }
    if (become_first_process() < 0) {
        ISHSetError(error, ISHError(ISHErrorBootFailed, @"become_first_process failed"));
        return NO;
    }
    g_initTask = current;
    current->thread = pthread_self();

    // 3. Device nodes and the directories iSH expects. generic_mknodat ignores
    //    EEXIST, so a complete image only fills gaps here.
    generic_mkdirat(AT_PWD, "/dev", 0755);
    generic_mkdirat(AT_PWD, "/dev/pts", 0755);
    generic_mkdirat(AT_PWD, "/proc", 0755);
    generic_mkdirat(AT_PWD, "/sys", 0755);
    generic_mkdirat(AT_PWD, "/tmp", 0755);
    generic_mkdirat(AT_PWD, "/run", 0755);
    generic_mkdirat(AT_PWD, "/root", 0700);
    ish_migrate_legacy_workspace();

    generic_mknodat(AT_PWD, "/dev/null", S_IFCHR | 0666, dev_make(MEM_MAJOR, DEV_NULL_MINOR));
    generic_mknodat(AT_PWD, "/dev/zero", S_IFCHR | 0666, dev_make(MEM_MAJOR, DEV_ZERO_MINOR));
    generic_mknodat(AT_PWD, "/dev/full", S_IFCHR | 0666, dev_make(MEM_MAJOR, DEV_FULL_MINOR));
    generic_mknodat(AT_PWD, "/dev/random", S_IFCHR | 0666, dev_make(MEM_MAJOR, DEV_RANDOM_MINOR));
    generic_mknodat(AT_PWD, "/dev/urandom", S_IFCHR | 0666, dev_make(MEM_MAJOR, DEV_URANDOM_MINOR));
    generic_mknodat(AT_PWD, "/dev/tty", S_IFCHR | 0666,
                    dev_make(TTY_ALTERNATE_MAJOR, DEV_TTY_MINOR));
    generic_mknodat(AT_PWD, "/dev/console", S_IFCHR | 0666,
                    dev_make(TTY_ALTERNATE_MAJOR, DEV_CONSOLE_MINOR));
    generic_mknodat(AT_PWD, "/dev/ptmx", S_IFCHR | 0666,
                    dev_make(TTY_ALTERNATE_MAJOR, DEV_PTMX_MINOR));

    // 4. Console TTY driver plus init stdio; commands get their own pipes.
    tty_drivers[TTY_CONSOLE_MAJOR] = &ish_console_driver;
    set_console_device(TTY_CONSOLE_MAJOR, 1);
    if (create_stdio("/dev/console", TTY_CONSOLE_MAJOR, 1) < 0) {
        NSLog(@"ISHRuntime: create_stdio failed (non-fatal)");
    }

    // 5. Procfs and devpts, as the host CLI mounts after init exists.
    do_mount(&procfs, "proc", "/proc", "", 0);
    do_mount(&devptsfs, "devpts", "/dev/pts", "", 0);

    // 6. Host-backed facilities.
    ish_configure_unix_socket_prefix();
    ish_write_resolv_conf();
    ish_write_hosts_file();
    exit_hook = ish_run_exit_hook;
    ish_start_memory_governor();
    ish_set_fork_guard(ish_fork_guard);

    // 7. Run bookkeeping timer: turns exit-hook stores into completions, and
    //    enforces timeouts/cancellations.
    _monitorTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _controlQueue);
    dispatch_source_set_timer(_monitorTimer,
                              dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC),
                              100 * NSEC_PER_MSEC, 20 * NSEC_PER_MSEC);
    __weak ISHRuntime *weakSelf = self;
    dispatch_source_set_event_handler(_monitorTimer, ^{
        [weakSelf pollRuns];
    });
    dispatch_resume(_monitorTimer);

    gRootfsPath = [rootfsDir copy];
    gKernelBooted = YES;
    NSLog(@"ISHRuntime: kernel booted, rootfs %@", rootfsDir);
    return YES;
}

- (void)refreshDNS {
    if (gKernelBooted) {
        ish_write_resolv_conf();
    }
}

#pragma mark Run lifecycle

- (void)startRunWithId:(int)runId
               command:(NSString *)command
                   cwd:(NSString *)cwd
           environment:(NSDictionary<NSString *, NSString *> *)environment
             timeoutMs:(double)timeoutMs
               onChunk:(ISHOutputChunkBlock)onChunk
                onExit:(ISHRunExitBlock)onExit
            completion:(void (^)(NSError *_Nullable))completion {
    if (!gKernelBooted) {
        if (completion != nil) {
            completion(ISHError(ISHErrorNotBooted, @"the iSH kernel is not booted"));
        }
        return;
    }
    if (command.length == 0) {
        if (completion != nil) {
            completion(ISHError(ISHErrorCommandStartFailed, @"empty command"));
        }
        return;
    }
    if (command.length > ISHMaxCommandBytes) {
        if (completion != nil) {
            completion(ISHError(ISHErrorCommandStartFailed, @"command is too long"));
        }
        return;
    }

    ISHRunState *state = [[ISHRunState alloc] init];
    state.runId = runId;
    state.onChunk = onChunk;
    state.onExit = onExit;
    state.stdoutFd = -1;
    state.stderrFd = -1;
    state.deadlineMs = (timeoutMs > 0) ? ish_now_ms() + (uint64_t)timeoutMs : 0;

    dispatch_async(_execQueue, ^{
        NSError *startError = [self startRunState:state
                                          command:command
                                              cwd:cwd
                                      environment:environment];
        if (startError == nil) {
            dispatch_async(self->_controlQueue, ^{
                @synchronized(self->_runsLock) {
                    self->_runs[@(state.runId)] = state;
                }
            });
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion != nil) {
                completion(startError);
            }
        });
    });
}

- (NSError *)startRunState:(ISHRunState *)state
                   command:(NSString *)command
                       cwd:(NSString *)cwd
               environment:(NSDictionary<NSString *, NSString *> *)environment {
    // 1. Reserve a run slot. Only the exec queue allocates slots, so a plain
    //    load is enough; the release store below publishes the run to the
    //    exit hook and reader threads.
    int slot = -1;
    for (int i = 0; i < ISHMaxRuns; i++) {
        int index = (self->_nextSlotHint + i) % ISHMaxRuns;
        if (atomic_load_explicit(&g_runId[index], memory_order_relaxed) == 0) {
            slot = index;
            self->_nextSlotHint = (index + 1) % ISHMaxRuns;
            break;
        }
    }
    if (slot < 0) {
        return ISHError(ISHErrorCommandStartFailed, @"too many concurrent guest commands");
    }
    state.slot = slot;

    // 2. argv/envp as NUL-separated buffers. do_execve copies them into guest
    //    memory synchronously.
    const char *shell = "/bin/sh";
    const char *loginOption = "-lc";
    const char *commandUTF8 = command.UTF8String;
    if (commandUTF8 == NULL) {
        // UTF8String is NULL for strings with unpaired surrogates; nothing
        // sensible can be handed to the guest then.
        return ISHError(ISHErrorCommandStartFailed, @"the command is not valid UTF-8");
    }
    size_t commandLength = strlen(commandUTF8);
    size_t argvLength = strlen(shell) + 1 + strlen(loginOption) + 1 + commandLength + 1;
    char *argv = (char *)calloc(1, argvLength + 1);
    if (argv == NULL) {
        return ISHError(ISHErrorCommandStartFailed, @"out of memory");
    }
    char *cursor = argv;
    memcpy(cursor, shell, strlen(shell) + 1);
    cursor += strlen(shell) + 1;
    memcpy(cursor, loginOption, strlen(loginOption) + 1);
    cursor += strlen(loginOption) + 1;
    memcpy(cursor, commandUTF8, commandLength + 1);

    NSMutableDictionary<NSString *, NSString *> *environmentValues =
        [NSMutableDictionary dictionaryWithDictionary:@{
            @"HOME" : @"/root",
            @"PATH" : @"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
            @"TERM" : @"xterm-256color",
            @"LANG" : @"C.UTF-8",
            @"CHARSET" : @"UTF-8",
            @"NO_COLOR" : @"1",
            @"DSH_HOME" : @"/root/.dsh",
            @"TZ" : ish_posix_timezone(),
            @"GODEBUG" : @"asyncpreemptoff=1",
        }];
    if (environment != nil) {
        [environmentValues addEntriesFromDictionary:environment];
    }
    NSMutableData *envp = [NSMutableData data];
    for (NSString *key in environmentValues) {
        NSString *entry = [NSString stringWithFormat:@"%@=%@", key, environmentValues[key]];
        const char *bytes = entry.UTF8String;
        if (bytes == NULL) {
            continue;
        }
        [envp appendBytes:bytes length:strlen(bytes) + 1];
    }
    // do_execve walks envp until an empty string.
    uint8_t terminator = 0;
    [envp appendBytes:&terminator length:1];

    // 3. Pipes; read ends non-blocking so the reader threads can poll the run
    //    slot for cancellation.
    int stdoutPipe[2] = {-1, -1};
    int stderrPipe[2] = {-1, -1};
    int nullFd = open("/dev/null", O_RDONLY);
    if (pipe(stdoutPipe) != 0 || pipe(stderrPipe) != 0 || nullFd < 0) {
        int savedError = errno;
        if (stdoutPipe[0] >= 0) { close(stdoutPipe[0]); close(stdoutPipe[1]); }
        if (stderrPipe[0] >= 0) { close(stderrPipe[0]); close(stderrPipe[1]); }
        if (nullFd >= 0) { close(nullFd); }
        free(argv);
        return ISHErrorErrno(ISHErrorCommandStartFailed, @"cannot create stdio pipes",
                             savedError);
    }
    fcntl(stdoutPipe[0], F_SETFL, fcntl(stdoutPipe[0], F_GETFL) | O_NONBLOCK);
    fcntl(stderrPipe[0], F_SETFL, fcntl(stderrPipe[0], F_GETFL) | O_NONBLOCK);

    // 4. Create the guest task with `current` temporarily pointing at a fresh
    //    init child, as the iSH host CLI does for its one command.
    struct task *previous = current;
    NSError *failure = nil;
    BOOL started = NO;
    do {
        if (become_new_init_child() < 0) {
            failure = ISHError(ISHErrorCommandStartFailed, @"cannot create guest task");
            break;
        }
        struct task *task = current;
        if (task->group != NULL) {
            // Host-managed lifetime marker; see patches/0003.
            task->group->fs_context = (uint64_t)(uint32_t)state.runId;
        }

        // stdio: /dev/null in, pipes out. The files table takes ownership of
        // each fd's single reference (see ISHShellExecutor.m for the idiom).
        struct fd *stdinFd = adhoc_fd_create(&realfs_fdops);
        if (stdinFd == NULL) {
            failure = ISHError(ISHErrorCommandStartFailed, @"cannot allocate stdin");
            break;
        }
        stdinFd->real_fd = nullFd;
        nullFd = -1;
        task->files->files[0] = stdinFd;

        struct fd *stdoutFd = adhoc_fd_create(&realfs_fdops);
        if (stdoutFd == NULL) {
            failure = ISHError(ISHErrorCommandStartFailed, @"cannot allocate stdout");
            break;
        }
        int stdoutRealFd = dup(stdoutPipe[1]);
        if (stdoutRealFd < 0) {
            failure = ISHErrorErrno(ISHErrorCommandStartFailed, @"cannot duplicate stdout pipe",
                                    errno);
            break;
        }
        stdoutFd->real_fd = stdoutRealFd;
        task->files->files[1] = stdoutFd;

        struct fd *stderrFd = adhoc_fd_create(&realfs_fdops);
        if (stderrFd == NULL) {
            failure = ISHError(ISHErrorCommandStartFailed, @"cannot allocate stderr");
            break;
        }
        int stderrRealFd = dup(stderrPipe[1]);
        if (stderrRealFd < 0) {
            failure = ISHErrorErrno(ISHErrorCommandStartFailed, @"cannot duplicate stderr pipe",
                                    errno);
            break;
        }
        stderrFd->real_fd = stderrRealFd;
        task->files->files[2] = stderrFd;

        NSString *workingDirectory = (cwd.length > 0) ? cwd : ISHSandboxPath;
        char resolvedCwd[ISHMaxPath + 1];
        int cwdError = path_normalize(AT_PWD, workingDirectory.UTF8String, resolvedCwd,
                                      N_SYMLINK_FOLLOW);
        if (cwdError < 0) {
            failure = ISHErrorErrno(ISHErrorCommandStartFailed, @"bad working directory",
                                    cwdError);
            break;
        }
        if (strcmp(resolvedCwd, ISHSandboxPathC) != 0 &&
            (strncmp(resolvedCwd, ISHSandboxPathC, ISHSandboxPathLength) != 0 ||
             resolvedCwd[ISHSandboxPathLength] != '/')) {
            failure = ISHError(ISHErrorCommandStartFailed,
                               @"working directory is outside /root");
            break;
        }
        struct fd *pwd = generic_open(resolvedCwd, O_RDONLY_, 0);
        if (IS_ERR(pwd)) {
            failure = ISHErrorErrno(ISHErrorCommandStartFailed,
                                    @"cannot open working directory", (int)PTR_ERR(pwd));
            break;
        }
        fs_chdir(task->fs, pwd);
        fd_close(pwd);

        int execError = do_execve("/bin/sh", 3, argv, (const char *)envp.bytes);
        if (execError < 0) {
            failure = ISHErrorErrno(ISHErrorCommandStartFailed, @"do_execve failed",
                                    execError);
            break;
        }

        int pid = (int)task->pid;
        atomic_store_explicit(&g_runPid[slot], pid, memory_order_relaxed);
        atomic_store_explicit(&g_runExitSeen[slot], 0, memory_order_relaxed);
        atomic_store_explicit(&g_runExitStatus[slot], 0, memory_order_relaxed);
        atomic_store_explicit(&g_runId[slot], state.runId, memory_order_release);

        task_start(task);
        started = YES;
    } while (false);

    current = previous;
    if (stdoutPipe[1] >= 0) { close(stdoutPipe[1]); }
    if (stderrPipe[1] >= 0) { close(stderrPipe[1]); }
    if (nullFd >= 0) { close(nullFd); }
    free(argv);

    if (!started) {
        if (failure == nil) {
            failure = ISHError(ISHErrorCommandStartFailed, @"cannot start guest command");
        }
        close(stdoutPipe[0]);
        close(stderrPipe[0]);
        atomic_store_explicit(&g_runId[slot], 0, memory_order_release);
        return failure;
    }

    state.stdoutFd = stdoutPipe[0];
    state.stderrFd = stderrPipe[0];
    [self startReaderForFd:state.stdoutFd
                     runId:state.runId
                      slot:slot
                    stderr:NO
                   onChunk:state.onChunk];
    [self startReaderForFd:state.stderrFd
                     runId:state.runId
                      slot:slot
                    stderr:YES
                   onChunk:state.onChunk];
    return nil;
}

- (void)startReaderForFd:(int)fd
                   runId:(int)runId
                    slot:(int)slot
                  stderr:(BOOL)stderrStream
                 onChunk:(ISHOutputChunkBlock)onChunk {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        uint8_t buffer[16 * 1024];
        while (true) {
            if (atomic_load_explicit(&g_runId[slot], memory_order_acquire) != runId) {
                break;
            }
            ssize_t count = read(fd, buffer, sizeof(buffer));
            if (count > 0) {
                NSData *data = [NSData dataWithBytes:buffer length:(NSUInteger)count];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (onChunk != nil) {
                        onChunk(runId, data, stderrStream);
                    }
                });
                continue;
            }
            if (count == 0) {
                break;
            }
            if (errno == EINTR) {
                continue;
            }
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                struct pollfd descriptor = {.fd = fd, .events = POLLIN};
                poll(&descriptor, 1, 100);
                continue;
            }
            break;
        }
        close(fd);
    });
}

// Control queue, every 100ms.
- (void)pollRuns {
    uint64_t now = ish_now_ms();
    NSArray<ISHRunState *> *states;
    @synchronized(self->_runsLock) {
        states = self->_runs.allValues;
    }
    for (ISHRunState *state in states) {
        if (state.finished) {
            continue;
        }
        int slot = state.slot;
        int runId = state.runId;
        BOOL exitSeen = atomic_load_explicit(&g_runExitSeen[slot], memory_order_acquire) != 0;
        int exitStatus = atomic_load_explicit(&g_runExitStatus[slot], memory_order_relaxed);

        if (exitSeen && state.forceFinishAtMs == 0) {
            state.forceFinishAtMs = now + (uint64_t)(ISHExitGrace * 1000);
        }
        if (exitSeen && now >= state.forceFinishAtMs) {
            [self finishRunState:state exitStatus:exitStatus];
            continue;
        }

        if (!state.timedOut && state.deadlineMs != 0 && now >= state.deadlineMs) {
            state.timedOut = YES;
            [self terminatePid:atomic_load_explicit(&g_runPid[slot], memory_order_relaxed)
                         state:state];
        }
        if ((state.timedOut || state.cancelled) && state.forceFinishAtMs == 0) {
            state.forceFinishAtMs = now + (uint64_t)(ISHForceFinish * 1000);
        }
        if (!exitSeen && state.forceFinishAtMs != 0 && now >= state.forceFinishAtMs) {
            [self finishRunState:state exitStatus:-1];
        }
    }
}

- (void)terminatePid:(int)pid state:(ISHRunState *)state {
    if (pid <= 1) {
        return;
    }
    [self sendSignalToProcessTree:pid signal:SIGTERM_];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)),
                   self->_controlQueue, ^{
                       if (state.finished) {
                           return;
                       }
                       [self sendSignalToProcessTree:pid signal:SIGKILL_];
                   });
}

// Signals the pid and every task in its process group or descended from it.
// Runs on the control queue; pids_lock is kernel-owned and must never be held
// while calling out of C.
- (void)sendSignalToProcessTree:(int)pid signal:(int)signal {
    lock(&pids_lock);
    struct task *root = pid_get_task((dword_t)pid);
    if (root != NULL) {
        struct tgroup *rootGroup = root->group;
        for (int candidate = 2; candidate < MAX_PID; candidate++) {
            struct task *task = pid_get_task((dword_t)candidate);
            if (task == NULL || task->zombie) {
                continue;
            }
            BOOL related = (task->group == rootGroup);
            struct task *parent = task->parent;
            int guard = 0;
            while (!related && parent != NULL && guard++ < 64) {
                if (parent->pid == (dword_t)pid || parent->group == rootGroup) {
                    related = YES;
                    break;
                }
                parent = parent->parent;
            }
            if (related) {
                struct siginfo_ info = SIGINFO_NIL;
                send_signal(task, signal, info);
            }
        }
    }
    unlock(&pids_lock);
}

- (void)finishRunState:(ISHRunState *)state exitStatus:(int)status {
    if (state.finished) {
        return;
    }
    state.finished = YES;
    int slot = state.slot;
    int runId = state.runId;
    BOOL timedOut = state.timedOut;
    ISHRunExitBlock onExit = state.onExit;

    atomic_store_explicit(&g_runId[slot], 0, memory_order_release);
    atomic_store_explicit(&g_runPid[slot], 0, memory_order_relaxed);
    atomic_store_explicit(&g_runExitSeen[slot], 0, memory_order_relaxed);
    atomic_store_explicit(&g_runExitStatus[slot], 0, memory_order_relaxed);
    @synchronized(self->_runsLock) {
        [self->_runs removeObjectForKey:@(runId)];
    }

    int code;
    if (status < 0) {
        code = -1;
    } else if ((status & 0x7f) == 0) {
        code = (status >> 8) & 0xff;
    } else {
        code = 128 + (status & 0x7f);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (onExit != nil) {
            onExit(runId, code, timedOut);
        }
    });
}

- (void)cancelRunWithId:(int)runId completion:(void (^)(BOOL))completion {
    dispatch_async(self->_controlQueue, ^{
        ISHRunState *state;
        @synchronized(self->_runsLock) {
            state = self->_runs[@(runId)];
        }
        if (state == nil || state.finished) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion != nil) {
                    completion(NO);
                }
            });
            return;
        }
        state.cancelled = YES;
        [self terminatePid:atomic_load_explicit(&g_runPid[state.slot], memory_order_relaxed)
                     state:state];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion != nil) {
                completion(YES);
            }
        });
    });
}

- (void)cancelAllRuns {
    NSArray<NSNumber *> *runIds;
    @synchronized(self->_runsLock) {
        runIds = self->_runs.allKeys;
    }
    for (NSNumber *key in runIds) {
        [self cancelRunWithId:key.intValue completion:nil];
    }
}

#pragma mark Sandbox filesystem

- (NSArray<NSDictionary *> *)listDirectory:(NSString *)path error:(NSError **)error {
    if (!gKernelBooted) {
        ISHSetError(error, ISHError(ISHErrorNotBooted, @"the iSH kernel is not booted"));
        return nil;
    }
    char resolved[ISHMaxPath + 1];
    struct task *previous = ish_enter_kernel();
    int resolveError = ish_resolve_sandbox_path(path, YES, resolved);
    if (resolveError < 0) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"list rejected", resolveError));
        return nil;
    }
    struct statbuf directoryStat;
    int statError = generic_statat(AT_PWD, resolved, &directoryStat, true);
    if (statError < 0) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"stat failed", statError));
        return nil;
    }
    if (!S_ISDIR(directoryStat.mode)) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHError(ISHErrorFilesystem, @"not a directory"));
        return nil;
    }
    struct fd *directory = generic_open(resolved, O_RDONLY_ | O_DIRECTORY_, 0);
    if (IS_ERR(directory)) {
        int openError = (int)PTR_ERR(directory);
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"open directory failed",
                                         openError));
        return nil;
    }

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    struct dir_entry entry;
    while (true) {
        int read = directory->ops->readdir(directory, &entry);
        if (read < 0) {
            int readError = read;
            fd_close(directory);
            ish_leave_kernel(previous);
            ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"readdir failed", readError));
            return nil;
        }
        if (read == 0) {
            break;
        }
        if (strcmp(entry.name, ".") == 0 || strcmp(entry.name, "..") == 0) {
            continue;
        }
        char child[ISHMaxPath + 1];
        int written = snprintf(child, sizeof(child), "%s/%s", resolved, entry.name);
        if (written < 0 || (size_t)written >= sizeof(child)) {
            continue;
        }
        struct statbuf childStat;
        if (generic_statat(AT_PWD, child, &childStat, true) < 0) {
            continue;
        }
        // Names are arbitrary bytes in the guest; a name that is not valid
        // UTF-8 has no Dart string form (and a nil dictionary value would
        // throw), so leave it out rather than crash the listing.
        NSString *entryName = [NSString stringWithUTF8String:entry.name];
        if (entryName == nil) {
            continue;
        }
        // Hide anything that escapes the sandbox through a symlink.
        NSString *childPath = [NSString stringWithUTF8String:child];
        char canonical[ISHMaxPath + 1];
        if (ish_resolve_sandbox_path(childPath, YES, canonical) < 0) {
            continue;
        }
        NSString *canonicalPath = [NSString stringWithUTF8String:canonical];
        if (canonicalPath == nil) {
            continue;
        }
        [entries addObject:@{
            ISHEntryNameKey : entryName,
            ISHEntryPathKey : canonicalPath,
            ISHEntryIsDirectoryKey : @(S_ISDIR(childStat.mode) != 0),
            ISHEntrySizeKey : @((long long)childStat.size),
            ISHEntryModifiedKey : @((long long)childStat.mtime * 1000LL +
                                    (long long)(childStat.mtime_nsec / 1000000)),
        }];
    }
    fd_close(directory);
    ish_leave_kernel(previous);

    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        BOOL leftDirectory = [left[ISHEntryIsDirectoryKey] boolValue];
        BOOL rightDirectory = [right[ISHEntryIsDirectoryKey] boolValue];
        if (leftDirectory != rightDirectory) {
            return leftDirectory ? NSOrderedAscending : NSOrderedDescending;
        }
        return [left[ISHEntryNameKey] localizedStandardCompare:right[ISHEntryNameKey]];
    }];
    return entries;
}

- (NSString *)readTextFile:(NSString *)path maxBytes:(NSUInteger)maxBytes error:(NSError **)error {
    if (!gKernelBooted) {
        ISHSetError(error, ISHError(ISHErrorNotBooted, @"the iSH kernel is not booted"));
        return nil;
    }
    char resolved[ISHMaxPath + 1];
    struct task *previous = ish_enter_kernel();
    int resolveError = ish_resolve_sandbox_path(path, NO, resolved);
    if (resolveError < 0) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"read rejected", resolveError));
        return nil;
    }
    struct statbuf stat;
    int statError = generic_statat(AT_PWD, resolved, &stat, true);
    if (statError < 0) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"stat failed", statError));
        return nil;
    }
    if (S_ISDIR(stat.mode)) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHError(ISHErrorFilesystem, @"is a directory"));
        return nil;
    }
    if (stat.size > (uint64_t)maxBytes) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHError(ISHErrorFilesystem,
                                    [NSString stringWithFormat:@"file is %llu bytes, limit %lu",
                                                               (unsigned long long)stat.size,
                                                               (unsigned long)maxBytes]));
        return nil;
    }
    struct fd *fd = generic_open(resolved, O_RDONLY_, 0);
    if (IS_ERR(fd)) {
        int openError = (int)PTR_ERR(fd);
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"open failed", openError));
        return nil;
    }
    NSMutableData *contents = [NSMutableData dataWithLength:(NSUInteger)stat.size];
    NSUInteger total = 0;
    while (total < contents.length) {
        ssize_t count = fd->ops->read(fd, (uint8_t *)contents.mutableBytes + total,
                                      contents.length - total);
        if (count < 0) {
            int readError = (int)count;
            fd_close(fd);
            ish_leave_kernel(previous);
            ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"read failed", readError));
            return nil;
        }
        if (count == 0) {
            break;
        }
        total += (NSUInteger)count;
    }
    fd_close(fd);
    ish_leave_kernel(previous);
    contents.length = total;

    NSString *text = [[NSString alloc] initWithData:contents encoding:NSUTF8StringEncoding];
    if (text == nil) {
        ISHSetError(error, ISHError(ISHErrorFilesystem, @"not valid UTF-8"));
        return nil;
    }
    return text;
}

- (BOOL)writeTextFile:(NSString *)path contents:(NSString *)contents error:(NSError **)error {
    if (!gKernelBooted) {
        ISHSetError(error, ISHError(ISHErrorNotBooted, @"the iSH kernel is not booted"));
        return NO;
    }
    char resolved[ISHMaxPath + 1];
    struct task *previous = ish_enter_kernel();
    int resolveError = ish_resolve_sandbox_path(path, NO, resolved);
    if (resolveError < 0) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"write rejected", resolveError));
        return NO;
    }
    NSData *data = [contents dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHError(ISHErrorFilesystem, @"contents are not UTF-8"));
        return NO;
    }
    int writeError = ish_write_guest_file(resolved, data.bytes, data.length);
    ish_leave_kernel(previous);
    if (writeError < 0) {
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"write failed", writeError));
        return NO;
    }
    return YES;
}

- (BOOL)makeDirectory:(NSString *)path error:(NSError **)error {
    if (!gKernelBooted) {
        ISHSetError(error, ISHError(ISHErrorNotBooted, @"the iSH kernel is not booted"));
        return NO;
    }
    char resolved[ISHMaxPath + 1];
    struct task *previous = ish_enter_kernel();
    int resolveError = ish_resolve_sandbox_path(path, NO, resolved);
    int mkdirError = 0;
    if (resolveError < 0) {
        mkdirError = resolveError;
    } else {
        mkdirError = ish_mkdirs_for(resolved);
        if (mkdirError >= 0) {
            mkdirError = generic_mkdirat(AT_PWD, resolved, 0755);
        }
    }
    ish_leave_kernel(previous);
    if (mkdirError < 0 && mkdirError != _EEXIST) {
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"mkdir failed", mkdirError));
        return NO;
    }
    return YES;
}

- (BOOL)renamePath:(NSString *)fromPath toPath:(NSString *)toPath error:(NSError **)error {
    if (!gKernelBooted) {
        ISHSetError(error, ISHError(ISHErrorNotBooted, @"the iSH kernel is not booted"));
        return NO;
    }
    char from[ISHMaxPath + 1];
    char to[ISHMaxPath + 1];
    struct task *previous = ish_enter_kernel();
    int fromError = ish_resolve_sandbox_path(fromPath, NO, from);
    int toError = (fromError < 0) ? fromError : ish_resolve_sandbox_path(toPath, NO, to);
    int renameError = 0;
    if (fromError < 0 || toError < 0) {
        renameError = (fromError < 0) ? fromError : toError;
    } else {
        renameError = ish_ensure_parent(to);
        if (renameError >= 0) {
            renameError = generic_renameat(AT_PWD, from, AT_PWD, to);
        }
    }
    ish_leave_kernel(previous);
    if (renameError < 0) {
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"rename failed", renameError));
        return NO;
    }
    return YES;
}

- (BOOL)deletePath:(NSString *)path error:(NSError **)error {
    if (!gKernelBooted) {
        ISHSetError(error, ISHError(ISHErrorNotBooted, @"the iSH kernel is not booted"));
        return NO;
    }
    char resolved[ISHMaxPath + 1];
    struct task *previous = ish_enter_kernel();
    int resolveError = ish_resolve_sandbox_path(path, NO, resolved);
    int deleteError = (resolveError < 0) ? resolveError : ish_delete_tree_at(resolved, 0);
    ish_leave_kernel(previous);
    if (deleteError < 0) {
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"delete failed", deleteError));
        return NO;
    }
    return YES;
}

- (BOOL)importHostFile:(NSString *)hostPath intoDirectory:(NSString *)directory error:(NSError **)error {
    if (!gKernelBooted) {
        ISHSetError(error, ISHError(ISHErrorNotBooted, @"the iSH kernel is not booted"));
        return NO;
    }
    NSFileManager *fileManager = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if (![fileManager fileExistsAtPath:hostPath isDirectory:&isDirectory] || isDirectory) {
        ISHSetError(error, ISHError(ISHErrorImportSource, @"the picked file is not readable"));
        return NO;
    }
    NSString *name = hostPath.lastPathComponent;
    if (name.length == 0 || [name isEqualToString:@"."] || [name isEqualToString:@".."] ||
        [name containsString:@"/"]) {
        ISHSetError(error, ISHError(ISHErrorImportSource, @"the picked file has no usable name"));
        return NO;
    }

    char resolvedDirectory[ISHMaxPath + 1];
    char resolvedTarget[ISHMaxPath + 1];
    struct task *previous = ish_enter_kernel();
    int directoryError = ish_resolve_sandbox_path(directory, YES, resolvedDirectory);
    int targetError = 0;
    if (directoryError < 0) {
        targetError = directoryError;
    } else {
        int written = snprintf(resolvedTarget, sizeof(resolvedTarget), "%s/%s",
                               resolvedDirectory, name.UTF8String);
        if (written < 0 || (size_t)written >= sizeof(resolvedTarget)) {
            targetError = _ENAMETOOLONG;
        } else {
            targetError = ish_resolve_sandbox_path([NSString stringWithUTF8String:resolvedTarget],
                                                     NO, resolvedTarget);
        }
    }
    if (targetError < 0) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"import rejected", targetError));
        return NO;
    }

    // Copy the host file in chunks; a log export can be large and there is no
    // reason to hold it in memory.
    int source = open(hostPath.fileSystemRepresentation, O_RDONLY);
    if (source < 0) {
        ish_leave_kernel(previous);
        ISHSetError(error, ISHErrorErrno(ISHErrorImportSource, @"open failed", errno));
        return NO;
    }
    int writeError = ish_ensure_parent(resolvedTarget);
    struct fd *target = NULL;
    if (writeError >= 0) {
        target = generic_open(resolvedTarget, O_WRONLY_ | O_CREAT_ | O_TRUNC_, 0644);
        if (IS_ERR(target)) {
            writeError = (int)PTR_ERR(target);
            target = NULL;
        }
    }
    if (writeError >= 0 && target != NULL) {
        // 64 KiB, not the file size: this runs on a GCD worker thread whose
        // stack is much smaller than the main thread's.
        uint8_t buffer[64 * 1024];
        while (true) {
            ssize_t count = read(source, buffer, sizeof(buffer));
            if (count < 0) {
                if (errno == EINTR) {
                    continue;
                }
                writeError = _EIO;
                break;
            }
            if (count == 0) {
                break;
            }
            writeError = ish_write_all(target, buffer, (size_t)count);
            if (writeError < 0) {
                break;
            }
        }
    }
    if (target != NULL) {
        fd_close(target);
    }
    ish_leave_kernel(previous);
    close(source);
    if (writeError < 0) {
        ISHSetError(error, ISHErrorErrno(ISHErrorFilesystem, @"import failed", writeError));
        return NO;
    }
    return YES;
}

- (NSDictionary<NSString *, id> *)probeInfo {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[@"booted"] = @(gKernelBooted);
    info[@"arch"] = @"arm64";
    info[@"kernel"] = @"iSH";
    if (gRootfsPath != nil) {
        info[@"rootfsPath"] = gRootfsPath;
    }
    NSURL *volumeURL = [NSURL fileURLWithPath:gRootfsPath != nil ? gRootfsPath
                                                                 : NSTemporaryDirectory()];
    NSDictionary *values =
        [volumeURL resourceValuesForKeys:@[ NSURLVolumeAvailableCapacityForImportantUsageKey ]
                                   error:NULL];
    NSNumber *available = values[NSURLVolumeAvailableCapacityForImportantUsageKey];
    if (available != nil) {
        info[@"diskBytes"] = available;
    }
    if (gConsoleLock != nil) {
        [gConsoleLock lock];
        if (gConsoleLog.length > 0) {
            info[@"console"] = [gConsoleLog copy];
        }
        [gConsoleLock unlock];
    }
    return info;
}

@end
