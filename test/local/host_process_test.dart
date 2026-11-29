// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/host_process.dart';
import 'package:flutter_test/flutter_test.dart';

/// Unit tests for the desktop runtime's pure helpers: platform mapping, the
/// npm/dsh command lines, the child environment, the `dsh web` announcement
/// parser, version-line parsing and failure summarization.
///
/// Nothing here starts a process or opens a socket; the runtime itself is
/// covered in `host_runtime_test.dart` through the injected runner.
void main() {
  group('platform mapping', () {
    test('maps the desktop operating systems to nodejs.org names', () {
      expect(hostNodePlatform('linux'), 'linux');
      expect(hostNodePlatform('macos'), 'darwin');
      expect(hostNodePlatform('windows'), 'win');
      expect(hostNodePlatform('android'), isNull);
      expect(hostNodePlatform('ios'), isNull);
      expect(hostNodePlatform('fuchsia'), isNull);
    });

    test('knows which platforms are desktop ones', () {
      expect(isDesktopOperatingSystem('linux'), isTrue);
      expect(isDesktopOperatingSystem('macos'), isTrue);
      expect(isDesktopOperatingSystem('windows'), isTrue);
      expect(isDesktopOperatingSystem('android'), isFalse);
      expect(isDesktopOperatingSystem('ios'), isFalse);
    });

    test('labels the platforms the way the management screen writes them', () {
      expect(hostPlatformLabel('linux'), 'Linux');
      expect(hostPlatformLabel('macos'), 'macOS');
      expect(hostPlatformLabel('windows'), 'Windows');
    });

    test('normalizes the architecture names Node.js publishes', () {
      expect(normalizeHostArch('x86_64'), 'x64');
      expect(normalizeHostArch('x86-64'), 'x64');
      expect(normalizeHostArch('amd64'), 'x64');
      expect(normalizeHostArch('x64'), 'x64');
      expect(normalizeHostArch('AMD64'), 'x64');
      expect(normalizeHostArch('aarch64'), 'arm64');
      expect(normalizeHostArch(' arm64\n'), 'arm64');
      expect(normalizeHostArch('armv7l'), 'armv7l');
      expect(normalizeHostArch('armv7'), 'armv7l');
      expect(normalizeHostArch('armhf'), 'armv7l');
      expect(normalizeHostArch('i686'), isNull);
      expect(normalizeHostArch('x86'), isNull);
      expect(normalizeHostArch(''), isNull);
    });

    test('reads the Windows processor architecture from the environment', () {
      expect(
        hostArchFromEnvironment('windows', <String, String>{
          'PROCESSOR_ARCHITECTURE': 'AMD64',
        }),
        'x64',
      );
      expect(
        hostArchFromEnvironment('windows', <String, String>{
          'PROCESSOR_ARCHITECTURE': 'ARM64',
        }),
        'arm64',
      );
      // A 32-bit process on a 64-bit machine reports both; the real one wins.
      expect(
        hostArchFromEnvironment('windows', <String, String>{
          'PROCESSOR_ARCHITEW6432': 'ARM64',
          'PROCESSOR_ARCHITECTURE': 'x86',
        }),
        'arm64',
      );
      expect(hostArchFromEnvironment('windows', <String, String>{}), isNull);
      expect(
        hostArchFromEnvironment('linux', <String, String>{
          'PROCESSOR_ARCHITECTURE': 'AMD64',
        }),
        isNull,
      );
    });
  });

  group('system tool names', () {
    test('uses the extension CreateProcess needs on Windows', () {
      expect(systemNodeExecutable(windows: false), 'node');
      expect(systemNodeExecutable(windows: true), 'node.exe');
      expect(systemNpmExecutable(windows: false), 'npm');
      expect(systemNpmExecutable(windows: true), 'npm.cmd');
      expect(systemNodeCommand(windows: true).executable, 'node.exe');
      expect(systemNodeCommand(windows: false).arguments, <String>[
        '--version',
      ]);
      expect(
        systemNpmCommand(
          windows: true,
          arguments: <String>['--version'],
        ).processExecutable(windows: true),
        'cmd.exe',
      );
    });
  });

  group('HostCommand', () {
    test('runs plain executables directly with the argument list', () {
      const command = HostCommand('/opt/node/bin/npm', <String>['install']);
      expect(command.isBatchLauncher, isFalse);
      expect(command.processExecutable(windows: false), '/opt/node/bin/npm');
      expect(command.processArguments(windows: false), <String>['install']);
      expect(command.processExecutable(windows: true), '/opt/node/bin/npm');
      expect(command.processArguments(windows: true), <String>['install']);
    });

    test('routes Windows batch launchers through cmd /c', () {
      const command = HostCommand(r'C:\support\npm-global\dsh.cmd', <String>[
        'web',
        '--no-open',
      ]);
      expect(command.isBatchLauncher, isTrue);
      expect(command.processExecutable(windows: true), 'cmd.exe');
      expect(command.processArguments(windows: true), <String>[
        '/c',
        r'C:\support\npm-global\dsh.cmd',
        'web',
        '--no-open',
      ]);
      // The same command is not a batch file on POSIX; it runs as written.
      expect(
        command.processExecutable(windows: false),
        r'C:\support\npm-global\dsh.cmd',
      );
    });

    test('shows the command as one log line', () {
      const command = HostCommand('npm', <String>[
        'install',
        '-g',
        '--prefix',
        '/tmp/with space',
      ]);
      expect(command.display, 'npm install -g --prefix "/tmp/with space"');
    });

    test('has a fixed argv for the version probe', () {
      expect(versionArguments(), <String>['--version']);
    });
  });

  group('npm install', () {
    test('builds the exact argv including the prefix', () {
      expect(npmInstallArguments(prefix: r'C:\support\npm-global'), <String>[
        'install',
        '-g',
        '@deepseek-ai/dsh@latest',
        '--prefix',
        r'C:\support\npm-global',
      ]);
      final command = npmInstallCommand(
        npm: '/support/node/bin/npm',
        prefix: '/support/npm-global',
      );
      expect(command.executable, '/support/node/bin/npm');
      expect(command.arguments, <String>[
        'install',
        '-g',
        '@deepseek-ai/dsh@latest',
        '--prefix',
        '/support/npm-global',
      ]);
    });

    test('always follows the npm latest tag', () {
      expect(
        npmInstallArguments(prefix: '/p').contains('@deepseek-ai/dsh@latest'),
        isTrue,
      );
    });
  });

  group('dsh web command', () {
    test('binds loopback on the requested port without opening a browser', () {
      expect(dshWebArguments(port: 3080), <String>[
        'web',
        '--no-open',
        '--port',
        '3080',
        '--host',
        '127.0.0.1',
      ]);
      final command = dshWebCommand(
        dsh: '/support/npm-global/bin/dsh',
        port: 8080,
      );
      expect(command.executable, '/support/npm-global/bin/dsh');
      expect(command.arguments.first, 'web');
      expect(command.arguments, contains('8080'));
    });

    test('accepts an IPv6 loopback host', () {
      expect(dshWebArguments(port: 1, host: '::1'), <String>[
        'web',
        '--no-open',
        '--port',
        '1',
        '--host',
        '::1',
      ]);
    });
  });

  group('child environment', () {
    test('puts the Node directories first on PATH and fixes HOME/DSH_HOME', () {
      final environment = buildChildEnvironment(
        base: <String, String>{
          'PATH': '/usr/bin:/bin',
          'HOME': '/home/user',
          'LANG': 'C.UTF-8',
        },
        pathPrefixes: <String>['/support/node/bin', '/support/npm-global/bin'],
        home: '/support/home',
        dshHome: '/support/dsh-home',
      );
      expect(
        environment['PATH'],
        '/support/node/bin:/support/npm-global/bin:/usr/bin:/bin',
      );
      expect(environment['HOME'], '/support/home');
      expect(environment['DSH_HOME'], '/support/dsh-home');
      // Everything else is carried through untouched.
      expect(environment['LANG'], 'C.UTF-8');
    });

    test('uses a semicolon and the existing Path key on Windows', () {
      final environment = buildChildEnvironment(
        base: <String, String>{
          'Path': r'C:\Windows',
          'HOME': r'C:\Users\someone',
        },
        pathPrefixes: <String>[r'C:\support\node'],
        home: r'C:\support\home',
        dshHome: r'C:\support\dsh-home',
        windows: true,
      );
      expect(environment.containsKey('PATH'), isFalse);
      expect(environment['Path'], r'C:\support\node;C:\Windows');
      expect(environment['HOME'], r'C:\support\home');
      expect(environment['DSH_HOME'], r'C:\support\dsh-home');
    });

    test('applies extra variables last so the caller wins', () {
      final environment = buildChildEnvironment(
        base: <String, String>{'PATH': '/usr/bin'},
        pathPrefixes: const <String>[],
        home: '/support/home',
        dshHome: '/support/dsh-home',
        extra: <String, String>{
          'DSH_HOME': '/user/dsh-home',
          'OPENAI_API_KEY': 'sk-test',
        },
      );
      expect(environment['DSH_HOME'], '/user/dsh-home');
      expect(environment['OPENAI_API_KEY'], 'sk-test');
      // No prefixes: the inherited PATH is left exactly as it was.
      expect(environment['PATH'], '/usr/bin');
    });

    test('does not add an empty PATH segment for missing prefixes', () {
      final environment = buildChildEnvironment(
        base: <String, String>{'PATH': '/usr/bin'},
        pathPrefixes: const <String>['', '   '],
        home: '/h',
        dshHome: '/d',
      );
      expect(environment['PATH'], '/usr/bin');
    });
  });

  group('dsh web announcement', () {
    test('reads the origin, the port and the launch token', () {
      final announcement = parseDshWebAnnouncement(
        'dsh web: http://127.0.0.1:3080/?token=abc123',
      );
      expect(announcement, isNotNull);
      expect(announcement!.uri.toString(), 'http://127.0.0.1:3080');
      expect(announcement.uri.query, isEmpty);
      expect(announcement.port, 3080);
      expect(announcement.token, 'abc123');
    });

    test('accepts https, any host and no trailing slash', () {
      final announcement = parseDshWebAnnouncement(
        'dsh web: https://dsl.example.test:8443?token=t0k',
      );
      expect(announcement!.uri.toString(), 'https://dsl.example.test:8443');
      expect(announcement.port, 8443);
      expect(announcement.token, 't0k');
    });

    test('keeps the brackets on an IPv6 loopback origin', () {
      final announcement = parseDshWebAnnouncement(
        'dsh web: http://[::1]:3080/?token=t0k',
      );
      expect(announcement!.uri.toString(), 'http://[::1]:3080');
      expect(announcement.port, 3080);
      expect(announcement.token, 't0k');
    });

    test('reads the token as a raw credential, not form data', () {
      // `+` is a literal plus in a token; only `%xx` is percent-encoding.
      final announcement = parseDshWebAnnouncement(
        'dsh web: http://127.0.0.1:3080/?token=a%2Bb',
      );
      expect(announcement!.token, 'a+b');
    });

    test('keeps other query parameters out of the announced origin', () {
      final announcement = parseDshWebAnnouncement(
        'dsh web: http://127.0.0.1:3080/?foo=bar&token=t0k',
      );
      expect(announcement!.token, 't0k');
      expect(announcement.uri.query, isEmpty);
      expect(announcement.uri.toString(), 'http://127.0.0.1:3080');
    });

    test('accepts an announcement without a token', () {
      final announcement = parseDshWebAnnouncement(
        'dsh web: http://127.0.0.1:3080/',
      );
      expect(announcement, isNotNull);
      expect(announcement!.token, isNull);
      expect(announcement.port, 3080);
    });

    test('falls back to the scheme default when no port is printed', () {
      expect(
        parseDshWebAnnouncement('dsh web: https://host.test/?token=x')!.port,
        443,
      );
      expect(
        parseDshWebAnnouncement('dsh web: http://host.test/?token=x')!.port,
        80,
      );
    });

    test('ignores lines that are not the printed URL', () {
      expect(
        parseDshWebAnnouncement(
          'dsh web: opening the default browser; pass --no-open to disable',
        ),
        isNull,
      );
      expect(parseDshWebAnnouncement('ready'), isNull);
      expect(parseDshWebAnnouncement(''), isNull);
    });

    test('finds the line inside a log line that carries a timestamp', () {
      final announcement = parseDshWebAnnouncement(
        '17:00:01  dsh web: http://127.0.0.1:3080/?token=t0k',
      );
      expect(announcement!.token, 't0k');
    });
  });

  group('token redaction', () {
    test('replaces the token in the printed line', () {
      final redacted = redactDshWebLaunchToken(
        'dsh web: http://127.0.0.1:3080/?token=abc123',
      );
      expect(redacted, isNot(contains('abc123')));
      expect(redacted, contains('token=<redacted>'));
      expect(redacted, contains('http://127.0.0.1:3080/'));
    });

    test('replaces an encoded token without decoding it', () {
      final redacted = redactDshWebLaunchToken(
        'dsh web: http://127.0.0.1:3080/?token=a%2Bb',
      );
      expect(redacted, isNot(contains('a%2Bb')));
      expect(redacted, contains('token=<redacted>'));
    });

    test('leaves unrelated lines alone', () {
      expect(
        redactDshWebLaunchToken('npm error code ENOTFOUND'),
        'npm error code ENOTFOUND',
      );
    });
  });

  group('version lines', () {
    test('finds the first version in command output', () {
      expect(firstVersionLine('v26.13.1\n'), 'v26.13.1');
      expect(firstVersionLine('10.9.2\n'), '10.9.2');
      expect(firstVersionLine('0.2.2-rc.5\n'), '0.2.2-rc.5');
      expect(firstVersionLine('v26.13.1\r\n'), 'v26.13.1');
      expect(firstVersionLine('some warning\n0.2.2\nmore\n'), '0.2.2');
    });

    test('returns null when there is no version', () {
      expect(firstVersionLine(''), isNull);
      expect(firstVersionLine('not a version'), isNull);
      expect(firstVersionLine('v26\n10\n'), isNull);
    });
  });

  group('failure details', () {
    test('summarizes the last npm error lines', () {
      final detail = summarizeHostFailure(
        exitCode: 1,
        stderr: <String>[
          'npm error code ENOTFOUND',
          '',
          'npm error network request failed',
        ],
        stdout: <String>['added 1 package'],
      );
      expect(detail, contains('npm error code ENOTFOUND'));
      expect(detail, contains('npm error network request failed'));
      expect(detail, isNot(contains('|  |')));
    });

    test('keeps only the tail', () {
      expect(
        summarizeHostFailure(
          exitCode: 1,
          stderr: const <String>['a', 'b', 'c', 'd', 'e'],
          maximumLines: 2,
        ),
        'd | e',
      );
    });

    test('clamps long details from the end', () {
      final detail = summarizeHostFailure(
        exitCode: 1,
        stderr: <String>['x' * 1000],
        maximumLength: 10,
      );
      expect(detail.length, 11);
      expect(detail.startsWith('…'), isTrue);
    });

    test('falls back to the exit code when there is no output', () {
      expect(summarizeHostFailure(exitCode: 7), 'exit code 7');
    });

    test('clips one log line and trims the newline tail', () {
      expect(clippedLogLine('added 1 package\n'), 'added 1 package');
      final clipped = clippedLogLine('y' * 600);
      expect(clipped.length, 501);
      expect(clipped.endsWith('…'), isTrue);
    });
  });

  group('process output', () {
    test('reads UTF-8 output and tolerates a non-text result', () {
      expect(
        processStdout(ProcessResult(1, 0, 'v26.13.1\n', 'oops')),
        'v26.13.1\n',
      );
      expect(processStderr(ProcessResult(1, 0, '', 'oops')), 'oops');
      expect(processStdout(ProcessResult(1, 0, <int>[118], '')), '');
    });
  });
}
