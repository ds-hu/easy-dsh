// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// Builds the local DERP relay the end-to-end tests need.
///
/// The relay must speak to the native library that is actually installed, so
/// this script clones the tailcat commit pinned by the *installed* libtailcat
/// package (`native/UPSTREAM` in its pub cache), puts `main.go` into the
/// clone as `cmd/libtailcat-testrelay` (upstream has no such command, but its
/// `go.mod` already depends on the `tailscale.com` version the native library
/// was built from), and builds it there. The clone lives under `.dart_tool/`,
/// so the package itself is never modified.
///
/// ```sh
/// dart run tool/testrelay/build.dart            # prints the binary's full path
/// EASY_DSH_TEST_RELAY=$(dart run tool/testrelay/build.dart) dart test test/e2e
/// ```
///
/// Requires `go` (the pin's toolchain is selected through GOTOOLCHAIN) and a
/// network the first time, to fetch the checkout and the module.
library;

import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> arguments) async {
  final force = arguments.contains('--force');
  final quiet = arguments.contains('--quiet');
  void log(String message) {
    if (!quiet) stderr.writeln(message);
  }

  final packageConfig = File('.dart_tool/package_config.json');
  if (!packageConfig.existsSync()) {
    throw StateError(
      'run `dart pub get` first (no .dart_tool/package_config.json)',
    );
  }
  final config = jsonDecode(await packageConfig.readAsString());
  final libtailcatRoot = _packageRoot(
    config,
    'libtailcat',
    packageConfig.absolute.uri,
  );
  if (libtailcatRoot == null) {
    throw StateError('libtailcat is not resolved in this package');
  }
  final pin = _readPin(
    File.fromUri(_asDirectory(libtailcatRoot).resolve('native/UPSTREAM')),
  );
  log(
    'pinned upstream: ${pin.repository} @ ${pin.commit} (go ${pin.goVersion})',
  );

  final work = Directory('.dart_tool/e2e');
  await work.create(recursive: true);
  final output = File.fromUri(
    work.uri.resolve(Platform.isWindows ? 'testrelay.exe' : 'testrelay'),
  );
  if (output.existsSync() && !force) {
    stdout.writeln(output.absolute.path);
    return;
  }

  final checkout = Directory.fromUri(work.uri.resolve('upstream/'));
  if (!File.fromUri(checkout.uri.resolve('.git/HEAD')).existsSync()) {
    await _cloneAt(pin, checkout, log);
  } else {
    final head = await _git(checkout, ['rev-parse', 'HEAD']);
    if (head.trim() != pin.commit) {
      log('checkout is at ${head.trim()}, fetching ${pin.commit}');
      await Directory.fromUri(checkout.uri).delete(recursive: true);
      await _cloneAt(pin, checkout, log);
    }
  }

  final packageDirectory = Directory.fromUri(
    checkout.uri.resolve('cmd/libtailcat-testrelay/'),
  );
  await packageDirectory.create(recursive: true);
  await File.fromUri(packageDirectory.uri.resolve('main.go'))
      .writeAsString(await File('tool/testrelay/main.go').readAsString());

  log('go build ./cmd/libtailcat-testrelay');
  final result = await Process.run(
    'go',
    ['build', '-o', output.absolute.path, './cmd/libtailcat-testrelay'],
    workingDirectory: checkout.path,
    environment: {
      'GOTOOLCHAIN': 'go${pin.goVersion}+auto',
      'GOFLAGS': '-mod=readonly',
      'CGO_ENABLED': '0',
    },
    runInShell: Platform.isWindows,
  );
  if (result.exitCode != 0) {
    stderr
      ..writeln('go build failed (exit ${result.exitCode})')
      ..writeln(result.stdout)
      ..writeln(result.stderr);
    exit(result.exitCode);
  }
  if (!output.existsSync()) {
    stderr.writeln('go build reported success but produced no binary');
    exit(1);
  }
  stdout.writeln(output.absolute.path);
}

Future<void> _cloneAt(
  _Pin pin,
  Directory checkout,
  void Function(String) log,
) async {
  log('fetching ${pin.commit} into ${checkout.path}');
  await checkout.create(recursive: true);
  await _git(checkout, ['init', '--quiet']);
  await _git(checkout, ['remote', 'add', 'origin', pin.repository]);
  await _git(checkout, [
    'fetch',
    '--quiet',
    '--depth',
    '1',
    'origin',
    pin.commit,
  ]);
  await _git(checkout, ['checkout', '--quiet', 'FETCH_HEAD']);
}

Future<String> _git(Directory directory, List<String> arguments) async {
  final result = await Process.run(
    'git',
    arguments,
    workingDirectory: directory.path,
    runInShell: Platform.isWindows,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      'git',
      arguments,
      '${result.stdout}${result.stderr}',
      result.exitCode,
    );
  }
  return '${result.stdout}';
}

/// A directory URI must end in a slash for [Uri.resolve] to join relative
/// paths into it instead of replacing its last segment.
Uri _asDirectory(Uri uri) =>
    uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');

Uri? _packageRoot(Object? packageConfig, String name, Uri configUri) {
  if (packageConfig is! Map<String, Object?>) return null;
  final packages = packageConfig['packages'];
  if (packages is! List<Object?>) return null;
  for (final entry in packages) {
    if (entry is! Map<String, Object?>) continue;
    if (entry['name'] != name) continue;
    final root = entry['rootUri'];
    if (root is! String) return null;
    final uri = Uri.parse(root);
    return uri.isScheme('file') ? uri : configUri.resolveUri(uri);
  }
  return null;
}

/// The keys of libtailcat's `native/UPSTREAM`, parsed the same way the
/// library parses them.
_Pin _readPin(File file) {
  final values = <String, String>{};
  for (final raw in file.readAsStringSync().split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    values[line.substring(0, colon).trim()] = line.substring(colon + 1).trim();
  }
  final repository = values['repository'];
  final commit = values['commit'];
  final goVersion = values['go'];
  if (repository == null || commit == null || goVersion == null) {
    throw FormatException(
      'native/UPSTREAM is missing a pin field: ${file.path}',
    );
  }
  return _Pin(
    repository: repository.replaceAll(RegExp(r'\.git$'), ''),
    commit: commit,
    goVersion: goVersion,
  );
}

final class _Pin {
  const _Pin({
    required this.repository,
    required this.commit,
    required this.goVersion,
  });

  final String repository;
  final String commit;
  final String goVersion;
}
