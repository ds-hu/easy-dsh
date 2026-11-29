// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only
//
// Libraries the extracted Ubuntu base needs before the guest can run the
// official Node.js tarball. Kept apart from the PRoot runtime so both the
// packages and the file check can be tested without a phone.

import 'dart:io';

import 'package:path/path.dart' as p;

import 'ubuntu_release.dart';

/// Packages the Android guest installs before Node.js is unpacked.
///
/// `ubuntu-base` already contains `libstdc++6`, but naming it keeps the step
/// correct on an image that was trimmed further. `libatomic1` is the one that
/// matters: the official Node.js Linux binaries link `libatomic.so.1`, and
/// without it the loader aborts with exit 127 before Node prints a version.
const List<String> androidBasePackages = <String>[
  'ca-certificates',
  'libstdc++6',
  'libatomic1',
];

/// The loader-visible libraries [androidBasePackages] must provide.
const List<String> nodeRuntimeLibraries = <String>['libatomic.so.1'];

/// Whether [rootfs] already has [library] for [arch].
///
/// Debian multiarch puts the loader-visible copy under `/usr/lib/<triplet>/`;
/// `/lib` is a symlink to `/usr/lib` on every Ubuntu series this app offers,
/// but both are checked so an image without usrmerge answers the same.
Future<bool> guestHasLibrary(
  Directory rootfs,
  UbuntuBaseArch arch,
  String library,
) async {
  for (final root in <String>['usr/lib', 'lib']) {
    final path = p.join(rootfs.path, root, arch.multiarchTriplet, library);
    if (await File(path).exists()) return true;
  }
  return false;
}
