// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// Test doubles for end-to-end runs: a local DERP relay and a stand-in for
/// the DeepSeek Harness remote-access door. They live in `lib/` because both
/// this package's own e2e tests and the app's integration tests drive the real
/// tunnel through them.
library;

export 'src/testing/fake_door.dart';
export 'src/testing/local_relay.dart';
