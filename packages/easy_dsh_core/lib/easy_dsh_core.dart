// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// The parts of Easy DSH that have nothing to do with widgets: the assistant
/// book, the invite parser, the tunnel session, the loopback forwarder, the
/// direct-address probe, release selection, local-deployment rules, and the
/// small formatting helpers both layers share.
///
/// Kept Flutter-free on purpose: `dart test` can run the forwarding and
/// session tests, and the end-to-end test can start a real tunnel against a
/// local relay without a device.
library;

export 'src/deployment.dart';
export 'src/direct.dart';
export 'src/documents.dart';
export 'src/errors.dart';
export 'src/format.dart';
export 'src/forwarder.dart';
export 'src/invite.dart';
export 'src/library.dart';
export 'src/model.dart';
export 'src/path.dart';
export 'src/release.dart';
export 'src/session.dart';
export 'src/tunnel.dart';
