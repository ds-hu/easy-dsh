// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// ISHBridge.m
// Easy DSH
//
// Flutter method channel plumbing for the in-process iSH environment.
//
// The channel is deliberately small and typed by dictionaries; the Dart side
// (lib/src/local/ish_native.dart) owns the policy (which command to run, how
// to parse output, what a failure means to the user). This file only moves
// bytes and maps NSError codes onto stable strings.
//
// Threading: Flutter calls the handler on the platform thread. Boot, command
// execution and filesystem work are moved to background queues; every reply
// and every event is delivered back on the main queue, which is what the
// engine expects.

#import "ISHBridge.h"

#import <dispatch/dispatch.h>

#import "ISHRuntime.h"

static NSString *const ISHChannelName = @"easy_dsh/ish";
static NSString *const ISHEventMethod = @"runEvent";

// Stable codes; lib/src/local/ish_native.dart maps these to user-facing error
// codes. Never rename one without updating the Dart side.
static NSString *const ISHCodeBootFailed = @"ish_boot_failed";
static NSString *const ISHCodeRootfsMissing = @"rootfs_missing";
static NSString *const ISHCodeNotBooted = @"ish_not_booted";
static NSString *const ISHCodeCommandStartFailed = @"command_start_failed";
static NSString *const ISHCodeWorkspaceFsFailed = @"workspace_fs_failed";
static NSString *const ISHCodeImportFailed = @"import_failed";
static NSString *const ISHCodeUnknownRun = @"unknown_run";
static NSString *const ISHCodeBadArguments = @"bad_arguments";
static NSString *const ISHCodeMissingResource = @"missing_resource";
static NSString *const ISHCodeInternal = @"ish_internal";

static FlutterError *ISHFlutterError(NSError *error) {
    if (error == nil) {
        return [FlutterError errorWithCode:ISHCodeInternal
                                   message:@"unknown iSH failure"
                                   details:nil];
    }
    NSString *code = ISHCodeInternal;
    switch ((ISHErrorCode)error.code) {
        case ISHErrorBootFailed:
            code = ISHCodeBootFailed;
            break;
        case ISHErrorRootfsMissing:
            code = ISHCodeRootfsMissing;
            break;
        case ISHErrorNotBooted:
            code = ISHCodeNotBooted;
            break;
        case ISHErrorCommandStartFailed:
            code = ISHCodeCommandStartFailed;
            break;
        case ISHErrorFilesystem:
            code = ISHCodeWorkspaceFsFailed;
            break;
        case ISHErrorUnknownRun:
            code = ISHCodeUnknownRun;
            break;
        case ISHErrorImportSource:
            code = ISHCodeImportFailed;
            break;
        default:
            break;
    }
    return [FlutterError errorWithCode:code
                               message:error.localizedDescription
                               details:@{@"domain" : error.domain, @"code" : @(error.code)}];
}

static FlutterError *ISHBadArguments(NSString *method, NSString *detail) {
    return [FlutterError errorWithCode:ISHCodeBadArguments
                               message:[NSString stringWithFormat:@"%@: %@", method, detail]
                               details:nil];
}

static NSString *ISHStringArgument(NSDictionary *arguments, NSString *key) {
    id value = arguments[key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

@interface ISHBridge ()
@property(nonatomic, strong) FlutterMethodChannel *channel;
@property(nonatomic, strong) dispatch_queue_t workQueue;

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result;
- (void)replyResult:(FlutterResult)result value:(id)value;
- (void)replyError:(FlutterResult)result error:(NSError *)error;

- (void)handleProbeWithResult:(FlutterResult)result;
- (void)handleBundlePath:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleBoot:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleRun:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleCancel:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleFsList:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleFsReadText:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleFsWriteText:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleFsMkdir:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleFsRename:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleFsDelete:(NSDictionary *)arguments result:(FlutterResult)result;
- (void)handleFsImport:(NSDictionary *)arguments result:(FlutterResult)result;
@end

static ISHBridge *gBridge = nil;

@implementation ISHBridge

+ (void)registerWithMessenger:(NSObject<FlutterBinaryMessenger> *)messenger {
    if (gBridge != nil) {
        return;
    }
    gBridge = [[ISHBridge alloc] init];
    gBridge.workQueue =
        dispatch_queue_create("easy_dsh.ish.bridge", DISPATCH_QUEUE_SERIAL);
    gBridge.channel = [FlutterMethodChannel methodChannelWithName:ISHChannelName
                                                  binaryMessenger:messenger];
    [gBridge.channel setMethodCallHandler:^(FlutterMethodCall *call,
                                            FlutterResult result) {
        [gBridge handleMethodCall:call result:result];
    }];
}

+ (void)unregister {
    if (gBridge == nil) {
        return;
    }
    [gBridge.channel setMethodCallHandler:nil];
    gBridge.channel = nil;
    [[ISHRuntime shared] cancelAllRuns];
    gBridge = nil;
}

#pragma mark - Dispatch

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
    NSString *method = call.method;
    id rawArguments = call.arguments;
    NSDictionary *arguments = [rawArguments isKindOfClass:[NSDictionary class]]
                                  ? rawArguments
                                  : @{};

    if ([method isEqualToString:@"probe"]) {
        [self handleProbeWithResult:result];
    } else if ([method isEqualToString:@"bundlePath"]) {
        [self handleBundlePath:arguments result:result];
    } else if ([method isEqualToString:@"boot"]) {
        [self handleBoot:arguments result:result];
    } else if ([method isEqualToString:@"run"]) {
        [self handleRun:arguments result:result];
    } else if ([method isEqualToString:@"cancel"]) {
        [self handleCancel:arguments result:result];
    } else if ([method isEqualToString:@"fsList"]) {
        [self handleFsList:arguments result:result];
    } else if ([method isEqualToString:@"fsReadText"]) {
        [self handleFsReadText:arguments result:result];
    } else if ([method isEqualToString:@"fsWriteText"]) {
        [self handleFsWriteText:arguments result:result];
    } else if ([method isEqualToString:@"fsMkdir"]) {
        [self handleFsMkdir:arguments result:result];
    } else if ([method isEqualToString:@"fsRename"]) {
        [self handleFsRename:arguments result:result];
    } else if ([method isEqualToString:@"fsDelete"]) {
        [self handleFsDelete:arguments result:result];
    } else if ([method isEqualToString:@"fsImport"]) {
        [self handleFsImport:arguments result:result];
    } else {
        result(FlutterMethodNotImplemented);
    }
}

- (void)replyResult:(FlutterResult)result value:(id)value {
    dispatch_async(dispatch_get_main_queue(), ^{
        result(value);
    });
}

- (void)replyError:(FlutterResult)result error:(NSError *)error {
    FlutterError *mapped = ISHFlutterError(error);
    dispatch_async(dispatch_get_main_queue(), ^{
        result(mapped);
    });
}

#pragma mark - Simple methods

- (void)handleProbeWithResult:(FlutterResult)result {
    // Volume capacity is a filesystem query, so keep it off the main thread;
    // Dart polls this while the deployment screen is loading.
    dispatch_async(self.workQueue, ^{
        NSDictionary *info = [[ISHRuntime shared] probeInfo];
        [self replyResult:result value:info];
    });
}

- (void)handleBundlePath:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *name = ISHStringArgument(arguments, @"name");
    if (name.length == 0) {
        result(ISHBadArguments(@"bundlePath", @"missing name"));
        return;
    }
    // build_ish.sh and prepare_alpine_rootfs.sh write into ios/sandbox/
    // resources, which the Xcode project adds as a *folder* reference: Xcode
    // copies the directory itself, so the files land under resources/ inside
    // the bundle. Look there first, then at the bundle root, so the lookup
    // does not depend on that Xcode detail.
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *path = [bundle pathForResource:name ofType:nil inDirectory:@"resources"];
    if (path == nil) {
        path = [bundle pathForResource:name ofType:nil];
    }
    if (path == nil || ![NSFileManager.defaultManager fileExistsAtPath:path]) {
        result([FlutterError errorWithCode:ISHCodeMissingResource
                                   message:[NSString stringWithFormat:@"missing bundle resource %@",
                                                                      name]
                                   details:nil]);
        return;
    }
    result(path);
}

#pragma mark - Boot

- (void)handleBoot:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *rootfsPath = ISHStringArgument(arguments, @"rootfsPath");
    if (rootfsPath.length == 0) {
        result(ISHBadArguments(@"boot", @"missing rootfsPath"));
        return;
    }
    dispatch_async(self.workQueue, ^{
        NSError *error = nil;
        BOOL started = [[ISHRuntime shared] bootWithRootfsPath:rootfsPath error:&error];
        if (!started) {
            [self replyError:result error:error];
            return;
        }
        [self replyResult:result value:nil];
    });
}

#pragma mark - Command execution

- (void)handleRun:(NSDictionary *)arguments result:(FlutterResult)result {
    NSNumber *runIdValue = arguments[@"runId"];
    NSString *command = ISHStringArgument(arguments, @"command");
    if (runIdValue == nil || command.length == 0) {
        result(ISHBadArguments(@"run", @"runId and command are required"));
        return;
    }
    int runId = runIdValue.intValue;
    NSString *cwd = ISHStringArgument(arguments, @"cwd");
    NSNumber *timeoutValue = arguments[@"timeoutMs"];
    double timeoutMs = timeoutValue != nil ? timeoutValue.doubleValue : 0;
    NSDictionary<NSString *, NSString *> *environment = nil;
    id rawEnvironment = arguments[@"environment"];
    if ([rawEnvironment isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *filtered = [NSMutableDictionary dictionary];
        for (id key in (NSDictionary *)rawEnvironment) {
            id value = ((NSDictionary *)rawEnvironment)[key];
            if ([key isKindOfClass:[NSString class]] && [value isKindOfClass:[NSString class]]) {
                filtered[key] = value;
            }
        }
        environment = filtered;
    }

    FlutterMethodChannel *channel = self.channel;
    dispatch_async(self.workQueue, ^{
        [[ISHRuntime shared]
            startRunWithId:runId
                   command:command
                       cwd:cwd ?: @"/workspace"
               environment:environment
                 timeoutMs:timeoutMs
                   onChunk:^(int chunkRunId, NSData *bytes, BOOL stderrStream) {
                       [channel invokeMethod:ISHEventMethod
                                   arguments:@{
                                       @"runId" : @(chunkRunId),
                                       @"type" : stderrStream ? @"stderr" : @"stdout",
                                       @"bytes" : [FlutterStandardTypedData
                                           typedDataWithBytes:bytes],
                                   }];
                   }
                    onExit:^(int exitRunId, int exitCode, BOOL timedOut) {
                        [channel invokeMethod:ISHEventMethod
                                    arguments:@{
                                        @"runId" : @(exitRunId),
                                        @"type" : @"exit",
                                        @"code" : @(exitCode),
                                        @"timedOut" : @(timedOut),
                                    }];
                    }
                completion:^(NSError *_Nullable error) {
                    if (error != nil) {
                        [self replyError:result error:error];
                    } else {
                        // The Dart side declares this Future<void>; the run id
                        // is known to it already. Output and exit arrive on the
                        // event channel.
                        [self replyResult:result value:nil];
                    }
                }];
    });
}

- (void)handleCancel:(NSDictionary *)arguments result:(FlutterResult)result {
    NSNumber *runIdValue = arguments[@"runId"];
    if (runIdValue == nil) {
        result(ISHBadArguments(@"cancel", @"missing runId"));
        return;
    }
    int runId = runIdValue.intValue;
    [[ISHRuntime shared] cancelRunWithId:runId
                              completion:^(BOOL cancelled) {
                                  dispatch_async(dispatch_get_main_queue(), ^{
                                      result(@(cancelled));
                                  });
                              }];
}

#pragma mark - Workspace filesystem

- (void)handleFsList:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *path = ISHStringArgument(arguments, @"path");
    if (path.length == 0) {
        result(ISHBadArguments(@"fsList", @"missing path"));
        return;
    }
    dispatch_async(self.workQueue, ^{
        NSError *error = nil;
        NSArray *entries = [[ISHRuntime shared] listDirectory:path error:&error];
        if (entries == nil) {
            [self replyError:result error:error];
            return;
        }
        [self replyResult:result value:entries];
    });
}

- (void)handleFsReadText:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *path = ISHStringArgument(arguments, @"path");
    NSNumber *maxBytesValue = arguments[@"maxBytes"];
    if (path.length == 0) {
        result(ISHBadArguments(@"fsReadText", @"missing path"));
        return;
    }
    NSUInteger maxBytes = maxBytesValue != nil ? (NSUInteger)maxBytesValue.unsignedLongLongValue
                                               : 1024 * 1024;
    dispatch_async(self.workQueue, ^{
        NSError *error = nil;
        NSString *text = [[ISHRuntime shared] readTextFile:path maxBytes:maxBytes error:&error];
        if (text == nil) {
            [self replyError:result error:error];
            return;
        }
        [self replyResult:result value:text];
    });
}

- (void)handleFsWriteText:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *path = ISHStringArgument(arguments, @"path");
    NSString *contents = ISHStringArgument(arguments, @"contents");
    if (path.length == 0 || contents == nil) {
        result(ISHBadArguments(@"fsWriteText", @"path and contents are required"));
        return;
    }
    dispatch_async(self.workQueue, ^{
        NSError *error = nil;
        BOOL written = [[ISHRuntime shared] writeTextFile:path contents:contents error:&error];
        if (!written) {
            [self replyError:result error:error];
            return;
        }
        [self replyResult:result value:nil];
    });
}

- (void)handleFsMkdir:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *path = ISHStringArgument(arguments, @"path");
    if (path.length == 0) {
        result(ISHBadArguments(@"fsMkdir", @"missing path"));
        return;
    }
    dispatch_async(self.workQueue, ^{
        NSError *error = nil;
        BOOL created = [[ISHRuntime shared] makeDirectory:path error:&error];
        if (!created) {
            [self replyError:result error:error];
            return;
        }
        [self replyResult:result value:nil];
    });
}

- (void)handleFsRename:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *from = ISHStringArgument(arguments, @"from");
    NSString *to = ISHStringArgument(arguments, @"to");
    if (from.length == 0 || to.length == 0) {
        result(ISHBadArguments(@"fsRename", @"from and to are required"));
        return;
    }
    dispatch_async(self.workQueue, ^{
        NSError *error = nil;
        BOOL renamed = [[ISHRuntime shared] renamePath:from toPath:to error:&error];
        if (!renamed) {
            [self replyError:result error:error];
            return;
        }
        [self replyResult:result value:nil];
    });
}

- (void)handleFsDelete:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *path = ISHStringArgument(arguments, @"path");
    if (path.length == 0) {
        result(ISHBadArguments(@"fsDelete", @"missing path"));
        return;
    }
    dispatch_async(self.workQueue, ^{
        NSError *error = nil;
        BOOL deleted = [[ISHRuntime shared] deletePath:path error:&error];
        if (!deleted) {
            [self replyError:result error:error];
            return;
        }
        [self replyResult:result value:nil];
    });
}

- (void)handleFsImport:(NSDictionary *)arguments result:(FlutterResult)result {
    NSString *hostPath = ISHStringArgument(arguments, @"hostPath");
    NSString *guestDirectory = ISHStringArgument(arguments, @"directory");
    if (hostPath.length == 0 || guestDirectory.length == 0) {
        result(ISHBadArguments(@"fsImport", @"hostPath and directory are required"));
        return;
    }
    dispatch_async(self.workQueue, ^{
        NSError *error = nil;
        BOOL imported = [[ISHRuntime shared] importHostFile:hostPath
                                             intoDirectory:guestDirectory
                                                     error:&error];
        if (!imported) {
            [self replyError:result error:error];
            return;
        }
        [self replyResult:result value:nil];
    });
}

@end
