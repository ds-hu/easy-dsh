// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

/// Replaces [file] with [contents] in one step.
///
/// The app support directory holds secrets (tailcat private keys, direct
/// launch tokens) and settings that must survive a crash mid-write, so the
/// contents go to a sibling temporary file first and are then renamed over the
/// target. On POSIX the temporary file is restricted to the owner; mobile
/// sandboxes are private already and a desktop keychain-backed store is out of
/// scope.
Future<void> writePrivateFile(File file, String contents) async {
  final directory = file.parent;
  if (!await directory.exists()) await directory.create(recursive: true);
  final temporary = File('${file.path}.tmp');
  await temporary.writeAsString(contents, flush: true);
  if (!Platform.isWindows) {
    try {
      await Process.run('chmod', ['600', temporary.path]);
    } on Object {
      // The file is still protected by the user's home directory.
    }
  }
  try {
    await temporary.rename(file.path);
  } on FileSystemException {
    // Windows refuses to replace an existing file with rename.
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }
}
