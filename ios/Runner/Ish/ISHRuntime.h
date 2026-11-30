// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// ISHRuntime.h
// Easy DSH
//
// Objective-C facade over the in-process iSH aarch64 Linux environment.
//
// iSH itself is GPLv3 (with the iOS App Store exception); this file is part of
// the Easy DSH iOS combined work. See ios/sandbox/NOTICE. The implementation
// follows the shape of OpenMinis src/ios/iSH/ISHKernel.m and
// ISHShellExecutor.m (GPLv3) and is written against the iSH C API.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Errors from the bridge. ISHBridge maps these to stable Flutter error codes.
extern NSString *const ISHErrorDomain;

typedef NS_ENUM(NSInteger, ISHErrorCode) {
    /// The kernel could not be booted (bad rootfs, already booted differently).
    ISHErrorBootFailed = 1,
    /// The rootfs directory is missing or not a valid fakefs image.
    ISHErrorRootfsMissing = 2,
    /// A guest command could not be started.
    ISHErrorCommandStartFailed = 3,
    /// A path escaped /root, the sandbox, or the filesystem operation failed.
    ISHErrorFilesystem = 4,
    /// The requested run id is unknown (already finished or never started).
    ISHErrorUnknownRun = 5,
    /// The bridge is used before boot.
    ISHErrorNotBooted = 6,
    /// The host file to import does not exist or is unreadable.
    ISHErrorImportSource = 7,
};

/// One entry returned by -listDirectory:error:.
extern NSString *const ISHEntryNameKey;
extern NSString *const ISHEntryPathKey;
extern NSString *const ISHEntryIsDirectoryKey;
extern NSString *const ISHEntrySizeKey;
extern NSString *const ISHEntryModifiedKey; // milliseconds since the epoch

/// Receives raw output chunks from a guest command.
/// @param runId The run the chunk belongs to.
/// @param bytes UTF-8 bytes; chunk boundaries are arbitrary, the caller buffers.
/// @param stderr YES for the command's stderr, NO for its stdout.
typedef void (^ISHOutputChunkBlock)(int runId, NSData *bytes, BOOL stderrStream);

/// Reports that a run finished.
/// @param runId The run id.
/// @param exitCode The guest exit status, or -1 if it could not be reaped.
/// @param timedOut YES when the run was stopped because timeoutMs elapsed.
typedef void (^ISHRunExitBlock)(int runId, int exitCode, BOOL timedOut);

/// In-process iSH aarch64 environment.
///
/// Boot is process-global and irreversible in this fork of iSH: once the
/// kernel becomes PID 1 it cannot be re-booted with another rootfs in the same
/// process. -bootWithRootfsPath:error: is idempotent for the same path and
/// fails for a different one, which is why the Dart side reports "relaunch the
/// app" after it deletes a booted environment.
@interface ISHRuntime : NSObject

/// The process-wide instance. iSH's kernel keeps global state.
@property (class, readonly) ISHRuntime *shared;

/// Whether the kernel has been booted.
@property (nonatomic, readonly) BOOL booted;

/// Boot the kernel against `rootfsDir` (the host directory containing the
/// fakefs `data/` and `meta.db`). Thread-safe; must not be called from the
/// main thread because fakefs opens can block on disk. Idempotent.
- (BOOL)bootWithRootfsPath:(NSString *)rootfsDir error:(NSError **)error;

/// Starts `/bin/sh -lc <command>` in the guest and returns immediately.
///
/// Output chunks and the final exit arrive on the main queue through the
/// blocks. The run id is chosen by the caller (Dart); it must be unique among
/// live runs. `timeoutMs <= 0` means no timeout.
- (void)startRunWithId:(int)runId
               command:(NSString *)command
                   cwd:(NSString *)cwd
           environment:(NSDictionary<NSString *, NSString *> *)environment
             timeoutMs:(double)timeoutMs
               onChunk:(ISHOutputChunkBlock)onChunk
                onExit:(ISHRunExitBlock)onExit
            completion:(void (^)(NSError *_Nullable error))completion;

/// Stops a run and its descendants (SIGTERM, then SIGKILL). Returns NO (and an
/// error) when the run id is not live. Completion runs on the main queue.
- (void)cancelRunWithId:(int)runId completion:(void (^)(BOOL cancelled))completion;

/// Cancels every live run. Called on -dispose and when the app is going away.
- (void)cancelAllRuns;

/// Rewrites the guest's /etc/resolv.conf from the device's current resolvers.
/// Safe any time after boot; call it when the network path changes.
- (void)refreshDNS;

#pragma mark - Sandbox filesystem (all paths must live under /root)

/// Lists one directory, directories and files, without "." and "..".
- (nullable NSArray<NSDictionary *> *)listDirectory:(NSString *)path
                                              error:(NSError **)error;

/// Reads a UTF-8 text file, at most `maxBytes`; throws ISHErrorFilesystem when
/// the file is larger or not valid UTF-8.
- (nullable NSString *)readTextFile:(NSString *)path
                           maxBytes:(NSUInteger)maxBytes
                              error:(NSError **)error;

/// Replaces a UTF-8 text file, creating parents that are missing.
- (BOOL)writeTextFile:(NSString *)path
             contents:(NSString *)contents
                error:(NSError **)error;

/// Creates one directory with parents.
- (BOOL)makeDirectory:(NSString *)path error:(NSError **)error;

/// Renames/moves one path.
- (BOOL)renamePath:(NSString *)fromPath
            toPath:(NSString *)toPath
             error:(NSError **)error;

/// Deletes a file or a directory tree.
- (BOOL)deletePath:(NSString *)path error:(NSError **)error;

/// Copies a host file into a guest directory (keeps the basename).
- (BOOL)importHostFile:(NSString *)hostPath
         intoDirectory:(NSString *)directory
                 error:(NSError **)error;

/// Small dictionary for the Dart probe: `booted`, `arch`, `kernel`,
/// `rootfsPath` after boot, free `diskBytes`, and the tail of the kernel
/// console. Does not start guest processes.
- (NSDictionary<NSString *, id> *)probeInfo;

@end

NS_ASSUME_NONNULL_END
