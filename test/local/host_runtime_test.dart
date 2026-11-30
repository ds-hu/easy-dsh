// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/directory_files.dart';
import 'package:easy_dsh/src/local/host_layout.dart';
import 'package:easy_dsh/src/local/host_runtime.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// One recorded child-process call, for environment assertions.
typedef _Call = ({
  String executable,
  List<String> arguments,
  Map<String, String>? environment,
});

/// A runner that answers from a callback and records every call, so the
/// runtime can be tested end to end without starting a real Node, npm or DSH.
final class _FakeHostRunner {
  _FakeHostRunner(this.respond);

  final ProcessResult Function(String executable, List<String> arguments)
  respond;

  final List<_Call> calls = <_Call>[];

  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) async {
    calls.add((
      executable: executable,
      arguments: List<String>.unmodifiable(arguments),
      environment: environment,
    ));
    return respond(executable, arguments);
  }
}

ProcessResult _output(String text, {int exitCode = 0}) =>
    ProcessResult(0, exitCode, text, '');

/// A minimal nodejs.org `dist/index.json` with one LTS release.
const String _nodeIndex =
    '[{"version":"v26.13.1","lts":"Krypton",'
    '"files":["linux-x64","linux-arm64","win-x64-zip"]}]';

/// The default fake: a system Node 26 and npm 10, and any DSH launcher
/// answering `0.2.2-rc.5`.
ProcessResult _installedTools(String executable, List<String> arguments) {
  if (arguments.length == 1 && arguments.first == '--version') {
    if (executable.endsWith('node.exe') || executable.endsWith('node')) {
      return _output('v26.13.1\n');
    }
    if (executable.endsWith('npm.cmd') || executable.endsWith('npm')) {
      return _output('10.9.2\n');
    }
    if (executable.endsWith('dsh.cmd') || executable.endsWith('dsh')) {
      return _output('0.2.2-rc.5\n');
    }
  }
  return _output('');
}

Directory _supportDirectory() {
  final directory = Directory.systemTemp.createTempSync('easy_dsh_host_');
  addTearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });
  return directory;
}

HostRuntime _runtime(
  Directory support, {
  _FakeHostRunner? runner,
  String platform = 'linux',
  String? arch = 'x64',
  Map<String, String>? environment,
  Future<String> Function(Uri url)? fetchText,
}) => HostRuntime(
  supportDirectory: support,
  platform: platform,
  arch: arch,
  environment: environment ?? const <String, String>{'PATH': '/usr/bin:/bin'},
  fetchText:
      fetchText ??
      (Uri url) async => throw StateError('unexpected network request: $url'),
  runner: (runner ?? _FakeHostRunner(_installedTools)).run,
);

void main() {
  group('HostLayout', () {
    test('maps the POSIX deployment under the support directory', () {
      final support = _supportDirectory();
      final layout = HostLayout(supportDirectory: support, windows: false);
      expect(layout.support.path, p.normalize(p.absolute(support.path)));
      expect(layout.nodeRoot.path, p.join(layout.support.path, 'node'));
      expect(
        layout.portableNodeDirectory('v26.13.1').path,
        p.join(layout.nodeRoot.path, 'v26.13.1'),
      );
      expect(
        layout.portableNodeBin('v26.13.1').path,
        p.join(layout.nodeRoot.path, 'v26.13.1', 'bin'),
      );
      expect(
        layout.portableNode('v26.13.1').path,
        p.join(layout.nodeRoot.path, 'v26.13.1', 'bin', 'node'),
      );
      expect(
        layout.portableNpm('v26.13.1').path,
        p.join(layout.nodeRoot.path, 'v26.13.1', 'bin', 'npm'),
      );
      expect(
        layout.portableNpmCli('v26.13.1').path,
        p.join(
          layout.nodeRoot.path,
          'v26.13.1',
          'node_modules',
          'npm',
          'bin',
          'npm-cli.js',
        ),
      );
      expect(layout.npmGlobal.path, p.join(layout.support.path, 'npm-global'));
      expect(
        layout.npmGlobalBin.path,
        p.join(layout.support.path, 'npm-global', 'bin'),
      );
      expect(layout.dshLauncher.path, p.join(layout.npmGlobalBin.path, 'dsh'));
      expect(layout.dshLauncherCandidates, hasLength(1));
      expect(
        layout.dshModuleEntryCandidates.single.path,
        p.join(
          layout.npmGlobal.path,
          'lib',
          'node_modules',
          '@deepseek-ai',
          'dsh',
          'lib',
          'bin.js',
        ),
      );
      expect(layout.dshHome.path, p.join(layout.support.path, 'dsh-home'));
      expect(layout.home.path, p.join(layout.support.path, 'home'));
      expect(layout.logs.path, p.join(layout.support.path, 'logs'));
      expect(layout.downloads.path, p.join(layout.support.path, 'downloads'));
      expect(
        layout.webLog.path,
        p.join(layout.support.path, 'logs', 'dsh-web.log'),
      );
    });

    test('models the Windows portable Node and launcher layout', () {
      final support = _supportDirectory();
      final layout = HostLayout(supportDirectory: support, windows: true);
      expect(
        layout.portableNode('v26.13.1').path,
        p.join(layout.nodeRoot.path, 'v26.13.1', 'node.exe'),
      );
      expect(
        layout.portableNpm('v26.13.1').path,
        p.join(layout.nodeRoot.path, 'v26.13.1', 'npm.cmd'),
      );
      expect(
        layout.portableNpmCli('v26.13.1').path,
        p.join(
          layout.nodeRoot.path,
          'v26.13.1',
          'node_modules',
          'npm',
          'bin',
          'npm-cli.js',
        ),
      );
      expect(
        layout.portableNodeBin('v26.13.1').path,
        p.join(layout.nodeRoot.path, 'v26.13.1'),
      );
      expect(
        <String>[
          for (final launcher in layout.dshLauncherCandidates) launcher.path,
        ],
        <String>[
          p.join(layout.npmGlobal.path, 'dsh.cmd'),
          p.join(layout.npmGlobalBin.path, 'dsh.cmd'),
        ],
      );
      expect(
        layout.dshModuleEntryCandidates.single.path,
        p.join(
          layout.npmGlobal.path,
          'node_modules',
          '@deepseek-ai',
          'dsh',
          'lib',
          'bin.js',
        ),
      );
    });
  });

  group('identity', () {
    test('reports the desktop host runtime', () {
      final runtime = _runtime(_supportDirectory());
      expect(runtime.kind, LocalRuntimeKind.host);
      expect(runtime.platformLabel, 'Linux');
      expect(runtime.defaultDistroId, 'host');
    });

    test('labels every desktop platform', () {
      expect(
        _runtime(_supportDirectory(), platform: 'macos').platformLabel,
        'macOS',
      );
      expect(
        _runtime(_supportDirectory(), platform: 'windows').platformLabel,
        'Windows',
      );
    });
  });

  group('distros', () {
    test('offers the host environment without the network', () async {
      final runner = _FakeHostRunner(_installedTools);
      final runtime = _runtime(_supportDirectory(), runner: runner);
      final options = await runtime.distros();
      expect(options, hasLength(1));
      expect(options.single.id, 'host');
      expect(options.single.label, 'Linux');
      expect(options.single.detail, 'Node v26.13.1 (system)');
      // The one option is cached for the picker.
      expect(identical(await runtime.distros(), options), isTrue);
      // Only version probes ran.
      expect(
        runner.calls.every(
          (call) =>
              call.arguments.length == 1 && call.arguments.first == '--version',
        ),
        isTrue,
      );
    });
  });

  group('probe', () {
    test('is supported and ready only once the dsh launcher exists', () async {
      final runtime = _runtime(_supportDirectory());
      final before = await runtime.probe();
      expect(before.supported, isTrue);
      expect(before.rootfsReady, isFalse);
      expect(before.distroLabel, 'Linux');
      expect(before.arch, 'x64');
      expect(
        before.sandboxPath,
        SandboxPaths.home,
        reason: 'the sandbox is shown with its guest path',
      );
      expect(before.nodeVersion, 'v26.13.1');
      expect(before.nodeTarget, isNull);

      final launcher = runtime.layout.dshLauncher;
      await launcher.parent.create(recursive: true);
      await launcher.writeAsString('#!/bin/sh\n');

      final after = await runtime.probe();
      expect(after.supported, isTrue);
      expect(after.rootfsReady, isTrue);
    });

    test('reports a usable system Node without an LTS lookup', () async {
      final fetches = <Uri>[];
      final runtime = _runtime(
        _supportDirectory(),
        fetchText: (url) async {
          fetches.add(url);
          return _nodeIndex;
        },
      );
      final probe = await runtime.probe();
      expect(probe.nodeVersion, 'v26.13.1');
      expect(probe.nodeTarget, isNull);
      expect(fetches, isEmpty);
    });

    test('does not look up a download target once installed', () async {
      final runner = _FakeHostRunner(
        (executable, arguments) => _output('', exitCode: 1),
      );
      final fetches = <Uri>[];
      final runtime = _runtime(
        _supportDirectory(),
        runner: runner,
        fetchText: (url) async {
          fetches.add(url);
          return _nodeIndex;
        },
      );
      final launcher = runtime.layout.dshLauncher;
      await launcher.parent.create(recursive: true);
      await launcher.writeAsString('#!/bin/sh\n');

      final probe = await runtime.probe();
      expect(probe.rootfsReady, isTrue);
      expect(probe.nodeVersion, isNull);
      expect(probe.nodeTarget, isNull);
      expect(fetches, isEmpty);
    });

    test(
      'names the Node LTS it would install when the system has none',
      () async {
        final runner = _FakeHostRunner(
          (executable, arguments) => _output('', exitCode: 1),
        );
        final fetches = <Uri>[];
        final runtime = _runtime(
          _supportDirectory(),
          runner: runner,
          fetchText: (url) async {
            fetches.add(url);
            return _nodeIndex;
          },
        );
        final probe = await runtime.probe();
        expect(probe.nodeVersion, isNull);
        expect(probe.nodeTarget, 'v26.13.1');
        expect(fetches.single.toString(), 'https://nodejs.org/dist/index.json');
      },
    );

    test('does not promise an LTS older than the DSH engine', () async {
      const oldIndex =
          '[{"version":"v18.20.8","lts":"Hydrogen",'
          '"files":["linux-armv7l"]}]';
      final runner = _FakeHostRunner(
        (executable, arguments) => _output('', exitCode: 1),
      );
      final runtime = _runtime(
        _supportDirectory(),
        runner: runner,
        arch: 'armv7l',
        fetchText: (url) async => oldIndex,
      );
      final probe = await runtime.probe();
      expect(probe.arch, 'armv7l');
      expect(probe.nodeTarget, isNull);
    });

    test('leaves the download target empty when the lookup fails', () async {
      final runner = _FakeHostRunner(
        (executable, arguments) => _output('', exitCode: 1),
      );
      final runtime = _runtime(_supportDirectory(), runner: runner);
      final probe = await runtime.probe();
      expect(probe.supported, isTrue);
      expect(probe.nodeVersion, isNull);
      expect(probe.nodeTarget, isNull);
    });

    test('never throws when every child command fails', () async {
      final runner = _FakeHostRunner(
        (executable, arguments) =>
            throw ProcessException(executable, arguments),
      );
      final runtime = _runtime(_supportDirectory(), runner: runner);
      final probe = await runtime.probe();
      expect(probe.supported, isTrue);
      expect(probe.rootfsReady, isFalse);
      expect(probe.arch, 'x64');
      expect(probe.diskBytes, isNull);
    });

    test('reads the Windows architecture from the environment', () async {
      final runtime = _runtime(
        _supportDirectory(),
        platform: 'windows',
        arch: null,
        environment: const <String, String>{
          'PATH': r'C:\Windows',
          'PROCESSOR_ARCHITECTURE': 'ARM64',
        },
      );
      final probe = await runtime.probe();
      expect(probe.supported, isTrue);
      expect(probe.arch, 'arm64');
      expect(probe.distroLabel, 'Windows');
      // diskBytes is skipped on Windows rather than shelling out.
      expect(probe.diskBytes, isNull);
    });

    test('is unsupported outside the desktop platforms', () async {
      final runtime = _runtime(_supportDirectory(), platform: 'android');
      final probe = await runtime.probe();
      expect(probe.supported, isFalse);
      expect(probe.unsupportedReason, 'unsupported_platform');
      expect(probe.arch, 'x64');
      await expectLater(
        runtime.install(distroId: 'host', onEvent: (event) {}),
        throwsA(
          isA<LocalRuntimeException>().having(
            (error) => error.code,
            'code',
            'unsupported_platform',
          ),
        ),
      );
    });
  });

  group('versions', () {
    test(
      'reads node, npm and dsh through the deployment environment',
      () async {
        final runner = _FakeHostRunner(_installedTools);
        final runtime = _runtime(_supportDirectory(), runner: runner);
        final launcher = runtime.layout.dshLauncher;
        await launcher.parent.create(recursive: true);
        await launcher.writeAsString('#!/bin/sh\n');

        final versions = await runtime.versions();
        expect(versions.node, 'v26.13.1');
        expect(versions.npm, '10.9.2');
        expect(versions.dsh, '0.2.2-rc.5');
        expect(versions.rootfs, 'Linux');
        expect(versions.arch, 'x64');

        final npmCall = runner.calls.firstWhere(
          (call) =>
              call.arguments.length == 1 &&
              call.arguments.first == '--version' &&
              call.executable.endsWith('npm'),
        );
        expect(npmCall.environment?['DSH_HOME'], runtime.layout.dshHome.path);
        expect(npmCall.environment?['HOME'], runtime.layout.home.path);
        expect(
          npmCall.environment?['PATH'],
          startsWith('${runtime.layout.npmGlobalBin.path}:'),
        );

        final dshCall = runner.calls.firstWhere(
          (call) =>
              call.arguments.length == 1 &&
              call.arguments.first == '--version' &&
              call.executable.endsWith('dsh'),
        );
        expect(dshCall.executable, runtime.layout.dshLauncher.path);
      },
    );

    test('runs npm through the bundled CLI on Windows', () async {
      final support = _supportDirectory();
      final layout = HostLayout(supportDirectory: support, windows: true);
      final node = layout.portableNode('v26.13.1');
      await node.parent.create(recursive: true);
      await node.writeAsString('');
      final npmCli = layout.portableNpmCli('v26.13.1');
      await npmCli.parent.create(recursive: true);
      await npmCli.writeAsString('');

      final runner = _FakeHostRunner((executable, arguments) {
        if (arguments.length == 2 && arguments.last == '--version') {
          return _output('10.9.2\n');
        }
        if (arguments.length == 1 && arguments.first == '--version') {
          return _output('v26.13.1\n');
        }
        return _output('');
      });
      final runtime = _runtime(support, runner: runner, platform: 'windows');
      final versions = await runtime.versions();
      expect(versions.node, 'v26.13.1');
      expect(versions.npm, '10.9.2');

      final npmCall = runner.calls.firstWhere(
        (call) =>
            call.arguments.length == 2 && call.arguments.last == '--version',
      );
      expect(npmCall.executable, node.path);
      expect(npmCall.arguments.first, npmCli.path);
    });

    test('falls back to the package entry when npm made no launcher', () async {
      final support = _supportDirectory();
      final layout = HostLayout(supportDirectory: support, windows: false);
      final entry = layout.dshModuleEntryCandidates.single;
      await entry.parent.create(recursive: true);
      await entry.writeAsString('');

      final runner = _FakeHostRunner((executable, arguments) {
        if (arguments.length == 2 && arguments.last == '--version') {
          return _output('0.2.2-rc.5\n');
        }
        return _installedTools(executable, arguments);
      });
      final runtime = _runtime(support, runner: runner);
      final versions = await runtime.versions();
      expect(versions.dsh, '0.2.2-rc.5');

      final dshCall = runner.calls.firstWhere(
        (call) => call.arguments.length == 2,
      );
      expect(dshCall.arguments.first, entry.path);
      expect(dshCall.arguments.last, '--version');
    });

    test(
      'prefers the package entry over the cmd launcher on Windows',
      () async {
        final support = _supportDirectory();
        final layout = HostLayout(supportDirectory: support, windows: true);
        final launcher = layout.dshLauncher;
        await launcher.parent.create(recursive: true);
        await launcher.writeAsString('');
        final entry = layout.dshModuleEntryCandidates.single;
        await entry.parent.create(recursive: true);
        await entry.writeAsString('');

        final runner = _FakeHostRunner((executable, arguments) {
          if (arguments.length == 2 && arguments.last == '--version') {
            return _output('0.2.2-rc.5\n');
          }
          return _installedTools(executable, arguments);
        });
        final runtime = _runtime(support, runner: runner, platform: 'windows');
        final versions = await runtime.versions();
        expect(versions.dsh, '0.2.2-rc.5');

        final dshCall = runner.calls.firstWhere(
          (call) => call.arguments.length == 2,
        );
        expect(dshCall.arguments.first, entry.path);
        expect(dshCall.arguments.last, '--version');
      },
    );

    test('returns what it can when nothing is installed', () async {
      final runner = _FakeHostRunner(
        (executable, arguments) => _output('', exitCode: 1),
      );
      final runtime = _runtime(_supportDirectory(), runner: runner);
      final versions = await runtime.versions();
      expect(versions.node, isNull);
      expect(versions.npm, isNull);
      expect(versions.dsh, isNull);
      expect(versions.rootfs, 'Linux');
      expect(versions.arch, 'x64');
    });
  });

  group('files', () {
    test('creates the sandbox home and caches the file system', () async {
      final runtime = _runtime(_supportDirectory());
      final first = await runtime.files();
      expect(
        await runtime.layout.home.exists(),
        isTrue,
        reason: 'the file manager root is created lazily on first use',
      );
      expect(first, isA<DirectoryFileSystem>());
      final fileSystem = first as DirectoryFileSystem;
      expect(fileSystem.guestRoot, SandboxPaths.home);
      expect(fileSystem.root.path, runtime.layout.home.path);
      expect(identical(await runtime.files(), first), isTrue);
    });

    test('moves 0.3.2 workspace files into the sandbox home', () async {
      final runtime = _runtime(_supportDirectory());
      final legacy = Directory(
        p.join(runtime.layout.support.path, 'workspace'),
      );
      await legacy.create(recursive: true);
      await File(p.join(legacy.path, 'notes.txt')).writeAsString('kept');

      final fileSystem = await runtime.files();
      expect(
        await File(p.join(runtime.layout.home.path, 'notes.txt'))
            .readAsString(),
        'kept',
      );
      expect(
        await File(p.join(legacy.path, 'notes.txt')).exists(),
        isFalse,
        reason: 'the file moved out of the legacy directory',
      );
      final entries = await fileSystem.list(SandboxPaths.home);
      expect(entries.map((entry) => entry.name), contains('notes.txt'));

      // Entry paths stay POSIX guest paths on every host.
      final nested = Directory(p.join(runtime.layout.home.path, 'sub'))
        ..createSync(recursive: true);
      File(p.join(nested.path, 'nested.txt')).writeAsStringSync('x');
      final nestedEntries = await fileSystem.list('${SandboxPaths.home}/sub');
      expect(nestedEntries.single.path, '${SandboxPaths.home}/sub/nested.txt');
    });

    test('keeps an existing home file over a legacy one', () async {
      final runtime = _runtime(_supportDirectory());
      await runtime.layout.home.create(recursive: true);
      await File(p.join(runtime.layout.home.path, 'notes.txt'))
          .writeAsString('new');
      final legacy = Directory(
        p.join(runtime.layout.support.path, 'workspace'),
      );
      await legacy.create(recursive: true);
      await File(p.join(legacy.path, 'notes.txt')).writeAsString('old');

      await runtime.files();
      expect(
        await File(p.join(runtime.layout.home.path, 'notes.txt'))
            .readAsString(),
        'new',
      );
      expect(
        await File(p.join(legacy.path, 'notes.txt')).readAsString(),
        'old',
      );
    });
  });

  group('remove', () {
    test('deletes the deployment directories and is idempotent', () async {
      final support = _supportDirectory();
      final runtime = _runtime(support);
      final layout = runtime.layout;
      final directories = <Directory>[
        layout.nodeRoot,
        layout.npmGlobal,
        layout.dshHome,
        layout.home,
        layout.logs,
        layout.downloads,
      ];
      for (final directory in directories) {
        await directory.create(recursive: true);
      }
      await File(p.join(layout.home.path, 'notes.txt')).writeAsString('x');

      await runtime.remove();
      expect(await layout.support.exists(), isTrue);
      for (final directory in directories) {
        expect(await directory.exists(), isFalse, reason: directory.path);
      }

      // A second remove finds nothing to do and still succeeds.
      await runtime.remove();
    });
  });

  group('lifecycle failures', () {
    test('updateDsh explains a missing Node.js before spawning npm', () async {
      final runner = _FakeHostRunner(
        (executable, arguments) => _output('', exitCode: 1),
      );
      final runtime = _runtime(_supportDirectory(), runner: runner);
      final events = <LocalDeployEvent>[];
      Object? failure;
      try {
        await runtime.updateDsh(onEvent: events.add);
      } on Object catch (error) {
        failure = error;
      }
      expect(failure, isA<LocalRuntimeException>());
      final error = failure as LocalRuntimeException;
      expect(error.code, 'dsh_install_failed');
      expect(events, isNotEmpty);
      expect(events.last.step, LocalStep.dsh);
      expect(events.last.state, LocalStepState.failed);
    });

    test('start refuses to spawn when the launcher is missing', () async {
      final runner = _FakeHostRunner(
        (executable, arguments) => _output('', exitCode: 1),
      );
      final runtime = _runtime(_supportDirectory(), runner: runner);
      await expectLater(
        runtime.start(
          port: 23456,
          environment: const <String, String>{},
          onLog: (line) {},
        ),
        throwsA(
          isA<LocalRuntimeException>().having(
            (error) => error.code,
            'code',
            'dsh_start_failed',
          ),
        ),
      );
    });

    test('stop and dispose are idempotent with no server running', () async {
      final runtime = _runtime(_supportDirectory());
      await runtime.stop();
      await runtime.stop();
      await runtime.dispose();
    });
  });
}
