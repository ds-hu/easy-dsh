// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'host_runtime.dart';
import 'ish_runtime.dart';
import 'proot_runtime.dart';
import 'runtime.dart';

/// Builds the local environment runtime this build can use, or null when the
/// platform has none.
///
/// The runtimes keep their environments under `<app support>/local-dsh`, one
/// directory per purpose: the rootfs (or Node install), the sandbox home, the DSH
/// data directory, downloads and logs. Nothing lives outside the app's private
/// storage, so removing the app removes the deployment.
Future<LocalEnvironmentRuntime?> createLocalRuntime() async {
  if (!Platform.isAndroid &&
      !Platform.isIOS &&
      !Platform.isLinux &&
      !Platform.isMacOS &&
      !Platform.isWindows) {
    return null;
  }
  final support = await getApplicationSupportDirectory();
  final root = Directory(p.join(support.path, 'local-dsh'));
  await root.create(recursive: true);
  if (Platform.isAndroid) return ProotRuntime(supportDirectory: root);
  if (Platform.isIOS) return IshRuntime(supportDirectory: root);
  return HostRuntime(supportDirectory: root);
}
