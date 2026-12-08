// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

/// Runs one child process to completion.
///
/// Injected into the desktop runtime so unit tests can exercise probing,
/// version reading and path decisions without starting a real Node, npm or
/// DSH. Production uses [runHostProcess].
typedef HostProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments, {
  Map<String, String>? environment,
  String? workingDirectory,
});

/// The production [HostProcessRunner]: `Process.run` with UTF-8 decoding.
///
/// The future is not cancellable, so callers put a short `.timeout` on it for
/// metadata probes only; a probe that overruns is abandoned, never let to
/// block the UI. Long-running work (`npm install`) streams through
/// [HostCommand] instead and is killed explicitly.
Future<ProcessResult> runHostProcess(
  String executable,
  List<String> arguments, {
  Map<String, String>? environment,
  String? workingDirectory,
}) => Process.run(
  executable,
  arguments,
  environment: environment,
  workingDirectory: workingDirectory,
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
);

/// The nodejs.org platform name (`linux`, `darwin`, `win`) for a Dart
/// `Platform.operatingSystem` value.
///
/// Returns null for a platform Node.js publishes no desktop build for, which
/// is how the desktop runtime decides it is unsupported.
String? hostNodePlatform(String operatingSystem) => switch (operatingSystem) {
  'linux' => 'linux',
  'macos' => 'darwin',
  'windows' => 'win',
  _ => null,
};

/// Whether [operatingSystem] is one the desktop runtime runs on.
bool isDesktopOperatingSystem(String operatingSystem) =>
    hostNodePlatform(operatingSystem) != null;

/// A short platform label for the management screen, e.g. `macOS`.
String hostPlatformLabel(String operatingSystem) => switch (operatingSystem) {
  'linux' => 'Linux',
  'macos' => 'macOS',
  'windows' => 'Windows',
  _ => operatingSystem,
};

/// Normalizes a `uname -m` or `PROCESSOR_ARCHITECTURE` value to the names
/// nodejs.org uses: `x64`, `arm64` or `armv7l`.
///
/// Unknown values return null: guessing an architecture would download a Node
/// build this machine cannot execute.
String? normalizeHostArch(String machine) {
  final value = machine.trim().toLowerCase();
  return switch (value) {
    'x86_64' || 'x86-64' || 'x64' || 'amd64' => 'x64',
    'aarch64' || 'arm64' => 'arm64',
    'armv7l' || 'armv7' || 'armhf' => 'armv7l',
    _ => null,
  };
}

/// The host architecture from the Windows process environment, where
/// `PROCESSOR_ARCHITECTURE` (and `PROCESSOR_ARCHITEW6432` for a 32-bit process
/// on a 64-bit OS) names the machine.
///
/// Every other platform reports the machine through `uname -m`, which is a
/// process rather than a variable, so this returns null there.
String? hostArchFromEnvironment(
  String platform,
  Map<String, String> environment,
) {
  if (platform != 'windows') return null;
  final value =
      environment['PROCESSOR_ARCHITEW6432'] ??
      environment['PROCESSOR_ARCHITECTURE'];
  if (value == null || value.trim().isEmpty) return null;
  return normalizeHostArch(value);
}

/// The name of the system `node` executable: `node.exe` on Windows, because
/// `CreateProcess` does not append `PATHEXT` when `runInShell` is false.
String systemNodeExecutable({required bool windows}) =>
    windows ? 'node.exe' : 'node';

/// The name of the system `npm` executable: `npm.cmd` on Windows for the same
/// reason as [systemNodeExecutable].
String systemNpmExecutable({required bool windows}) =>
    windows ? 'npm.cmd' : 'npm';

/// The argv that asks a CLI for its version.
List<String> versionArguments() => const <String>['--version'];

/// The argv for installing [package] globally into [prefix].
///
/// `latest` on purpose: the npm tag is the only release channel the app
/// follows, so install and update are the same operation.
List<String> npmInstallArguments({
  required String prefix,
  String package = '@deepseek-ai/dsh@latest',
}) => <String>['install', '-g', package, '--prefix', prefix];

/// The npm command that installs [package] from the `latest` tag into [prefix].
HostCommand npmInstallCommand({
  required String npm,
  required String prefix,
  String package = '@deepseek-ai/dsh@latest',
}) => HostCommand(npm, npmInstallArguments(prefix: prefix, package: package));

/// The argv for `dsh web`: loopback only, no browser handoff, explicit port.
///
/// The desktop runtime reserves a concrete loopback port before starting, so
/// the WebView always knows the authority before the server prints it.
List<String> dshWebArguments({required int port, String host = '127.0.0.1'}) =>
    <String>['web', '--no-open', '--port', '$port', '--host', host];

/// The `dsh web` command for a launcher path.
HostCommand dshWebCommand({required String dsh, required int port}) =>
    HostCommand(dsh, dshWebArguments(port: port));

/// The system `node --version` command for this platform.
HostCommand systemNodeCommand({required bool windows}) =>
    HostCommand(systemNodeExecutable(windows: windows), versionArguments());

/// The system npm command for this platform.
HostCommand systemNpmCommand({
  required bool windows,
  required List<String> arguments,
}) => HostCommand(systemNpmExecutable(windows: windows), arguments);

/// One child process invocation: an executable plus an argument list.
///
/// Nothing the user configured is ever handed to a shell: install and server
/// commands are fixed argument lists. The one platform quirk is Windows,
/// where npm and DSH are installed as `.cmd` launchers. `CreateProcess`
/// cannot execute batch files, so those are routed through `%ComSpec% /c`
/// while the process still starts with `runInShell: false` — the app owns the
/// argument list, not a shell string.
final class HostCommand {
  /// Creates a command.
  const HostCommand(this.executable, [this.arguments = const <String>[]]);

  /// The absolute path or PATH-resolved name to run.
  final String executable;

  /// The arguments, in order.
  final List<String> arguments;

  /// Whether Windows must route this command through the command interpreter.
  bool get isBatchLauncher {
    final name = executable.toLowerCase();
    return name.endsWith('.cmd') || name.endsWith('.bat');
  }

  /// The executable `Process.start`/`Process.run` receives.
  String processExecutable({
    required bool windows,
    String comspec = 'cmd.exe',
  }) => windows && isBatchLauncher ? comspec : executable;

  /// The argument list `Process.start`/`Process.run` receives.
  List<String> processArguments({
    required bool windows,
    String comspec = 'cmd.exe',
  }) => windows && isBatchLauncher
      ? <String>['/c', executable, ...arguments]
      : arguments;

  /// The command as a log line shows it. Quoting is for reading only; the
  /// process is always started from the argument list.
  String get display =>
      <String>[executable, ...arguments.map(_quoteForDisplay)].join(' ');
}

String _quoteForDisplay(String value) =>
    value.contains(' ') ? '"$value"' : value;

/// Builds the environment for a child of the desktop runtime from [base].
///
/// [pathPrefixes] go first on PATH (the Node installation and the npm-global
/// bin directory), [home] becomes `HOME` so npm's cache and any other child
/// state stay inside app support, and [dshHome] becomes `DSH_HOME`. [extra]
/// is applied last: the user's variables are added on top of the fixed set,
/// as the controller's contract says.
///
/// On Windows the existing PATH key is reused whatever its case, so the child
/// environment never carries both `Path` and `PATH`.
Map<String, String> buildChildEnvironment({
  required Map<String, String> base,
  required List<String> pathPrefixes,
  required String home,
  required String dshHome,
  Map<String, String> extra = const <String, String>{},
  bool windows = false,
}) {
  final values = <String, String>{...base};
  final prefixes = <String>[
    for (final prefix in pathPrefixes)
      if (prefix.trim().isNotEmpty) prefix,
  ];
  if (prefixes.isNotEmpty) {
    final key = _pathKey(values, windows);
    final current = values[key];
    values[key] = <String>[
      ...prefixes,
      if (current != null && current.isNotEmpty) current,
    ].join(windows ? ';' : ':');
  }
  values['HOME'] = home;
  values['DSH_HOME'] = dshHome;
  values.addAll(extra);
  return Map<String, String>.unmodifiable(values);
}

String _pathKey(Map<String, String> values, bool windows) {
  if (!windows) return 'PATH';
  for (final key in values.keys) {
    if (key.toUpperCase() == 'PATH') return key;
  }
  return 'Path';
}

/// The URL `dsh web` prints when it is ready, split into the origin the
/// WebView opens and the launch token.
final class DshWebAnnouncement {
  /// Creates an announcement.
  const DshWebAnnouncement({required this.uri, this.token});

  /// The origin to open, with the token query removed.
  final Uri uri;

  /// The launch token from the printed URL, when it carried one.
  ///
  /// This is a process credential: it may be stored on
  /// `LocalServer.launchToken`, but it never reaches a log line.
  final String? token;

  /// The port the announced URL names.
  int get port => uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
}

final RegExp _announcementPattern = RegExp(r'dsh web:\s*(https?://\S+)');

/// Reads the `dsh web:` URL line out of one output line, or null when the
/// line is something else (for example the "opening the default browser"
/// notice the same prefix introduces).
///
/// The printed URL always names a real origin; the token is read raw because
/// it is a credential rather than form data, and an announcement without one
/// is still a valid announcement (the runtime then reports no token).
DshWebAnnouncement? parseDshWebAnnouncement(String line) {
  final match = _announcementPattern.firstMatch(line);
  if (match == null) return null;
  final parsed = Uri.tryParse(match.group(1)!);
  if (parsed == null || parsed.host.isEmpty) return null;
  final token = _queryValue(parsed, 'token');
  return DshWebAnnouncement(
    uri: Uri(
      scheme: parsed.scheme,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
    ),
    token: token == null || token.isEmpty ? null : token,
  );
}

/// Replaces a printed launch token with a marker so a log line never contains
/// the process credential. Lines without an announcement are returned as-is.
String redactDshWebLaunchToken(String line) {
  final match = _announcementPattern.firstMatch(line);
  if (match == null) return line;
  final url = match.group(1)!;
  final redacted = url.replaceAllMapped(
    RegExp(r'([?&]token=)[^&\s]*'),
    (token) => '${token.group(1)}<redacted>',
  );
  return line.replaceFirst(url, redacted);
}

String? _queryValue(Uri uri, String name) {
  for (final pair in uri.query.split('&')) {
    if (pair.isEmpty) continue;
    final separator = pair.indexOf('=');
    final key = separator < 0 ? pair : pair.substring(0, separator);
    if (_decodeQueryPart(key) != name) continue;
    return separator < 0 ? '' : _decodeQueryPart(pair.substring(separator + 1));
  }
  return null;
}

/// Percent-decodes one query component, keeping the raw text when the
/// encoding is broken: a malformed token must not crash the line handler.
String _decodeQueryPart(String value) {
  try {
    return Uri.decodeComponent(value);
  } on ArgumentError {
    return value;
  }
}

final RegExp _versionLinePattern = RegExp(
  r'^v?\d+\.\d+\.\d+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?$',
);

/// The first complete version line in [output] (`v26.13.1`, `10.9.2`,
/// `0.2.2-rc.5`), skipping banners, warnings and blank lines.
String? firstVersionLine(String output) {
  for (final line in const LineSplitter().convert(output)) {
    final trimmed = line.trim();
    if (_versionLinePattern.hasMatch(trimmed)) return trimmed;
  }
  return null;
}

/// A short, secret-free failure detail: the last few non-empty output lines,
/// stderr before stdout, joined on one line.
///
/// Used as [LocalRuntimeException.detail] for npm and `dsh --version`
/// failures, so the UI has a technical disclosure without a wall of output.
String summarizeHostFailure({
  required int exitCode,
  List<String> stderr = const <String>[],
  List<String> stdout = const <String>[],
  int maximumLines = 4,
  int maximumLength = 400,
}) {
  final lines = <String>[
    for (final line in <String>[...stderr, ...stdout])
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty) return 'exit code $exitCode';
  final tail = lines.length <= maximumLines
      ? lines
      : lines.sublist(lines.length - maximumLines);
  final joined = tail.join(' | ');
  return joined.length <= maximumLength
      ? joined
      : '…${joined.substring(joined.length - maximumLength)}';
}

/// Clips one command-output line for the install log: npm can print very long
/// progress and error lines, and the management log is a small ring.
String clippedLogLine(String line, {int maximumLength = 500}) {
  final trimmed = line.trimRight();
  if (trimmed.length <= maximumLength) return trimmed;
  return '${trimmed.substring(0, maximumLength)}…';
}

/// The UTF-8 stdout of a finished command, or the empty string when the
/// runner captured bytes instead of text.
String processStdout(ProcessResult result) => _processText(result.stdout);

/// The UTF-8 stderr of a finished command.
String processStderr(ProcessResult result) => _processText(result.stderr);

String _processText(Object? output) => output is String ? output : '';
