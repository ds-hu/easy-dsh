// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// The user scripts the main Harness WebView receives.
///
/// One list, one injection point: each feature owns its own script (and its
/// own group name), so removing a feature removes exactly its script. Both
/// scripts are installed at document end and install themselves once per
/// document, so a reload does not double any listener.
library;

import 'dart:collection';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'browser_gestures.dart';
import 'harness_download_script.dart';

/// The scripts injected into the Harness page, in the order they run.
final UnmodifiableListView<UserScript> browserUserScripts =
    UnmodifiableListView([
      ...browserGestureUserScripts,
      ...harnessDownloadUserScripts,
    ]);
