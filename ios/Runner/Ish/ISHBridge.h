// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// ISHBridge.h
// Easy DSH
//
// The Flutter method channel that exposes the in-process iSH environment to
// Dart. Channel name: `easy_dsh/ish`.
//
// Move-appropriate: this is the only file the Flutter side imports; the iSH C
// API stays behind ISHRuntime. See ios/sandbox/NOTICE for the GPLv3 context of
// the combined work.

#import <Foundation/Foundation.h>
#import <Flutter/Flutter.h>

NS_ASSUME_NONNULL_BEGIN

@interface ISHBridge : NSObject

/// Registers the method channel on the engine's messenger. Call once, after
/// the Flutter engine exists, before any Dart call is made.
+ (void)registerWithMessenger:(NSObject<FlutterBinaryMessenger> *)messenger;

/// Removes the channel and cancels live guest commands. Called when the
/// engine is torn down.
+ (void)unregister;

@end

NS_ASSUME_NONNULL_END
