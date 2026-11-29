// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';

/// Which Linux environment runs a local DeepSeek Harness on this device.
///
/// The codes are stable: they are written into `assistants.json` and are used
/// as localization keys, so they do not follow the Dart enum names.
enum LocalRuntimeKind {
  /// The host itself: a desktop operating system with a process table.
  host('host'),

  /// Android: PRoot over an Ubuntu base root filesystem.
  proot('proot'),

  /// iOS: the iSH aarch64 Linux environment running in-process.
  ish('ish');

  const LocalRuntimeKind(this.code);

  /// The stable code stored on disk, such as `proot`.
  final String code;

  /// Reads a stored [code] back, or null when it is not one this app writes.
  static LocalRuntimeKind? fromCode(String code) {
    for (final kind in LocalRuntimeKind.values) {
      if (kind.code == code) return kind;
    }
    return null;
  }
}

/// Why an environment variable may not be passed to `dsh web`.
enum EnvVarProblem {
  /// The name is empty or only whitespace.
  emptyName,

  /// The name does not match `^[A-Za-z_][A-Za-z0-9_]*$`.
  invalidName,

  /// The environment owns this name and the app will not override it.
  reservedName,

  /// The value is empty.
  emptyValue,

  /// The value contains a NUL or an `=`, which an environment entry cannot
  /// carry.
  invalidValue,
}

/// One `KEY=VALUE` pair the user configured for the local environment.
///
/// Values whose name looks secret are stored in the private file and are
/// never logged or shown in full, which is what [looksSecret] is for.
final class EnvVar {
  /// Creates a variable. Validation is a separate step so a form can keep an
  /// invalid draft; [LocalEnvironmentConfig.environment] drops invalid ones.
  const EnvVar({required this.name, required this.value});

  /// Decodes one variable. Throws [FormatException] when it is not an object
  /// with string `name` and `value` fields.
  factory EnvVar.fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException(
        'an environment variable must be a JSON object',
      );
    }
    final name = json['name'];
    final value = json['value'];
    if (name is! String) {
      throw const FormatException(
        'an environment variable must have a string "name"',
      );
    }
    if (value is! String) {
      throw const FormatException(
        'an environment variable must have a string "value"',
      );
    }
    return EnvVar(name: name, value: value);
  }

  static final RegExp _namePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
  static const Set<String> _reservedNames = <String>{
    'PATH',
    'HOME',
    'DSH_HOME',
  };
  static final RegExp _secretNamePattern = RegExp(
    r'(?:^|_)(?:KEY|TOKEN|SECRET|PASSWORD|PASS|PAT|CREDENTIAL|AUTH)(?:_|$)',
  );

  /// The variable name, such as `DSH_HOST`.
  final String name;

  /// The value. Secret when [looksSecret] is true.
  final String value;

  /// Checks [name], returning null when it is usable.
  ///
  /// Names must be POSIX identifiers. `PATH`, `HOME` and `DSH_HOME` are
  /// reserved because the runtime sets them itself; the form warns instead of
  /// silently overriding them.
  static EnvVarProblem? validateName(String name) {
    if (name.trim().isEmpty) return EnvVarProblem.emptyName;
    if (!_namePattern.hasMatch(name)) return EnvVarProblem.invalidName;
    if (_reservedNames.contains(name)) return EnvVarProblem.reservedName;
    return null;
  }

  /// Checks [value], returning null when it is usable. Empty values and
  /// values containing NUL or `=` are rejected.
  static EnvVarProblem? validateValue(String value) {
    if (value.isEmpty) return EnvVarProblem.emptyValue;
    if (value.contains('\u0000') || value.contains('=')) {
      return EnvVarProblem.invalidValue;
    }
    return null;
  }

  /// Whether this variable's name looks like a credential, decided by the
  /// name alone (`OPENAI_API_KEY`, `GITHUB_TOKEN`, `DB_PASSWORD`, …).
  bool get looksSecret => _secretNamePattern.hasMatch(name.toUpperCase());

  /// Encodes the variable for storage. Contains the value, which may be
  /// secret.
  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'value': value,
  };

  @override
  bool operator ==(Object other) =>
      other is EnvVar && other.name == name && other.value == value;

  @override
  int get hashCode => Object.hash(name, value);

  @override
  String toString() => 'EnvVar($name, ${looksSecret ? '<redacted>' : value})';
}

LocalRuntimeKind _decodeRuntime(Object? raw) {
  if (raw == null) return LocalRuntimeKind.host;
  if (raw is! String) {
    throw const FormatException('the local runtime must be a string');
  }
  final kind = LocalRuntimeKind.fromCode(raw);
  if (kind == null) throw FormatException('unknown local runtime "$raw"');
  return kind;
}

/// How one local deployment is configured: the runtime to use, the Linux
/// distribution, the port `dsh web` binds and the variables passed to it.
final class LocalEnvironmentConfig {
  /// Creates a configuration.
  const LocalEnvironmentConfig({
    required this.runtime,
    required this.distroId,
    required this.port,
    this.env = const <EnvVar>[],
  });

  /// The configuration a fresh install starts from: the host runtime, a
  /// `host` distribution label, port 0 (let `dsh web` pick one) and no
  /// variables.
  factory LocalEnvironmentConfig.defaults() => const LocalEnvironmentConfig(
    runtime: LocalRuntimeKind.host,
    distroId: 'host',
    port: 0,
  );

  /// Decodes a stored configuration.
  ///
  /// A null document means no local deployment was ever configured and
  /// returns [LocalEnvironmentConfig.defaults]. A missing `runtime` field
  /// also means [LocalRuntimeKind.host]; an unknown runtime value or a bad
  /// port is a damaged document and throws [FormatException].
  factory LocalEnvironmentConfig.fromJson(Object? json) {
    if (json == null) return LocalEnvironmentConfig.defaults();
    if (json is! Map<String, Object?>) {
      throw const FormatException(
        'the local environment must be a JSON object',
      );
    }
    final runtime = _decodeRuntime(json['runtime']);
    final rawDistro = json['distro_id'] ?? json['distroId'];
    final String distroId;
    if (rawDistro == null) {
      distroId = '';
    } else if (rawDistro is String) {
      distroId = rawDistro;
    } else {
      throw const FormatException('the local distro must be a string');
    }
    final rawPort = json['port'];
    final int port;
    if (rawPort == null) {
      port = 0;
    } else if (rawPort is int && isValidPort(rawPort)) {
      port = rawPort;
    } else {
      throw const FormatException('the local port must be 0 to 65535');
    }
    final rawEnv = json['env'];
    final List<EnvVar> env;
    if (rawEnv == null) {
      env = const <EnvVar>[];
    } else if (rawEnv is List<Object?>) {
      env = List<EnvVar>.unmodifiable(rawEnv.map(EnvVar.fromJson));
    } else {
      throw const FormatException('the local env must be a list');
    }
    return LocalEnvironmentConfig(
      runtime: runtime,
      distroId: distroId,
      port: port,
      env: env,
    );
  }

  /// Which Linux environment this deployment runs in.
  final LocalRuntimeKind runtime;

  /// The distribution identifier, such as `ubuntu-26.04.1` or `alpine-3.24`.
  final String distroId;

  /// The port `dsh web` binds; 0 lets it pick a free one.
  final int port;

  /// The variables passed to `dsh web` on top of the runtime's fixed set.
  final List<EnvVar> env;

  /// Whether [port] is one the app can ask for: 0 (automatic) through 65535.
  static bool isValidPort(int port) => port >= 0 && port <= 65535;

  /// The usable variables, later entries winning over earlier ones with the
  /// same name. Reserved or malformed entries are left out; the form warns
  /// about them before saving.
  Map<String, String> get environment {
    final values = <String, String>{};
    for (final variable in env) {
      if (EnvVar.validateName(variable.name) != null) continue;
      if (EnvVar.validateValue(variable.value) != null) continue;
      values[variable.name] = variable.value;
    }
    return Map.unmodifiable(values);
  }

  /// A copy with the given fields replaced.
  LocalEnvironmentConfig copyWith({
    LocalRuntimeKind? runtime,
    String? distroId,
    int? port,
    List<EnvVar>? env,
  }) => LocalEnvironmentConfig(
    runtime: runtime ?? this.runtime,
    distroId: distroId ?? this.distroId,
    port: port ?? this.port,
    env: env ?? this.env,
  );

  /// Encodes the configuration for storage. Contains secrets when [env] does.
  Map<String, Object?> toJson() => <String, Object?>{
    'runtime': runtime.code,
    'distro_id': distroId,
    'port': port,
    'env': [for (final variable in env) variable.toJson()],
  };
}

/// The one workspace a local environment owns, and the path helpers every
/// sandbox operation goes through.
///
/// Paths are absolute POSIX paths; `..` is resolved rather than trusted, so a
/// file-manager request can never step outside [workspace] by string
/// construction alone. Callers still validate the final path with
/// [isWithin].
abstract final class SandboxPaths {
  /// The workspace inside the environment, and the working directory of
  /// `dsh web`.
  static const String workspace = '/workspace';

  /// The guest directory the Harness stores its own state in.
  static const String dshHome = '/root/.dsh';

  /// Resolves `.` and `..` and removes repeated and trailing slashes, so
  /// `/workspace/../etc` becomes `/etc`. Dot-dot above the root is clamped
  /// at `/` rather than rejected.
  ///
  /// Throws [ArgumentError] when the path is not absolute or contains NUL.
  static String normalize(String path) {
    _checkUsable(path);
    if (!path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'must be an absolute POSIX path');
    }
    final segments = <String>[];
    for (final segment in path.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (segments.isNotEmpty) segments.removeLast();
        continue;
      }
      segments.add(segment);
    }
    return segments.isEmpty ? '/' : '/${segments.join('/')}';
  }

  /// Whether [child] is strictly inside [parent], after normalizing both.
  /// A path is not inside itself; `/workspace2` is not inside `/workspace`.
  ///
  /// Throws [ArgumentError] for non-absolute paths or NUL.
  static bool isWithin(String parent, String child) {
    final base = normalize(parent);
    final target = normalize(child);
    if (base == '/') return target != '/';
    return target.length > base.length && target.startsWith('$base/');
  }

  /// Appends [name] to [parent], normalizing the result.
  ///
  /// Throws [ArgumentError] when the combined path escapes [parent], so a
  /// file name from a list cannot be used for traversal.
  static String join(String parent, String name) {
    _checkUsable(name);
    final base = normalize(parent);
    final combined = normalize(name.startsWith('/') ? name : '$base/$name');
    if (combined != base && !isWithin(base, combined)) {
      throw ArgumentError.value(name, 'name', 'escapes $base');
    }
    return combined;
  }

  /// The parent of [path]; the parent of the root is the root. Trailing
  /// slashes are ignored.
  static String parentOf(String path) {
    final normalized = normalize(path);
    if (normalized == '/') return '/';
    final slash = normalized.lastIndexOf('/');
    return slash <= 0 ? '/' : normalized.substring(0, slash);
  }

  /// The last segment of [path]; the root's basename is `/`.
  static String basename(String path) {
    final normalized = normalize(path);
    if (normalized == '/') return '/';
    return normalized.substring(normalized.lastIndexOf('/') + 1);
  }

  /// [child] relative to [parent], without a leading slash; the empty string
  /// when they are the same path.
  ///
  /// Throws [ArgumentError] when [child] is not inside [parent].
  static String relative(String parent, String child) {
    final base = normalize(parent);
    final target = normalize(child);
    if (target == base) return '';
    if (!isWithin(base, target)) {
      throw ArgumentError.value(child, 'child', 'is not inside $base');
    }
    final prefixLength = base == '/' ? 1 : base.length + 1;
    return target.substring(prefixLength);
  }

  static void _checkUsable(String path) {
    if (path.contains('\u0000')) {
      throw ArgumentError.value(path, 'path', 'must not contain NUL');
    }
  }
}

/// One downloadable Ubuntu base rootfs archive.
final class UbuntuRelease {
  /// Creates a release entry.
  const UbuntuRelease({
    required this.version,
    required this.series,
    required this.arch,
    required this.download,
    this.sha256,
    this.bytes,
  });

  /// The full release version, such as `26.04.1`.
  final String version;

  /// The release series the file belongs to, such as `26.04`.
  final String series;

  /// The guest architecture, such as `arm64`.
  final String arch;

  /// The archive to download.
  final Uri download;

  /// The SHA-256 of the archive, when the channel lists it separately; the
  /// caller joins this with [parseSha256Sums].
  final String? sha256;

  /// The archive size in bytes, when the directory listing shows one.
  final int? bytes;
}

/// Reads the Ubuntu base download directory listing for [series].
///
/// Matches entries named `ubuntu-base-<version>-base-<arch>.tar.gz`, keeps
/// the ones whose version belongs to [series] and whose architecture is
/// [arch], and reads a size from the same line when the listing shows one
/// (`59M`, `123456789`). Results keep the listing's order. An empty list
/// means the listing has no usable entry; malformed HTML never throws.
///
/// Relative links are resolved against the canonical
/// `https://cdimage.ubuntu.com/ubuntu-base/releases/<series>/release/`
/// directory; absolute links are kept as written.
List<UbuntuRelease> parseUbuntuBaseDirectory(
  String html, {
  required String arch,
  required String series,
}) {
  final releases = <UbuntuRelease>[];
  final seen = <String>{};
  final filePattern = RegExp(
    r'ubuntu-base-(\d+(?:\.\d+){1,2})-base-([A-Za-z0-9_]+)\.tar\.gz',
  );
  final hrefPattern = RegExp(r'href="([^"]+)"');
  for (final line in const LineSplitter().convert(html)) {
    final hrefs = hrefPattern
        .allMatches(line)
        .map((match) => match.group(1)!)
        .toList();
    for (final match in filePattern.allMatches(line)) {
      final version = match.group(1)!;
      if (match.group(2) != arch) continue;
      if (version != series && !version.startsWith('$series.')) continue;
      if (!seen.add(version)) continue;
      final fileName = match.group(0)!;
      final remainder = line.substring(match.end);
      final bytes = _sizeFrom(remainder);
      releases.add(
        UbuntuRelease(
          version: version,
          series: series,
          arch: arch,
          download: _downloadUri(fileName, hrefs, series),
          bytes: bytes,
        ),
      );
    }
  }
  return List<UbuntuRelease>.unmodifiable(releases);
}

Uri _downloadUri(String fileName, List<String> hrefs, String series) {
  for (final href in hrefs) {
    final uri = Uri.tryParse(href);
    if (uri == null) continue;
    if (!uri.path.endsWith(fileName)) continue;
    if (uri.hasScheme) return uri;
    return Uri.parse(
      'https://cdimage.ubuntu.com/ubuntu-base/releases/$series/release/'
      '$fileName',
    );
  }
  return Uri.parse(
    'https://cdimage.ubuntu.com/ubuntu-base/releases/$series/release/'
    '$fileName',
  );
}

int? _sizeFrom(String text) {
  final withUnit = RegExp(
    r'\b(\d+(?:\.\d+)?)\s*([KMGT])i?B?\b',
    caseSensitive: false,
  ).firstMatch(text);
  if (withUnit != null) {
    final value = double.tryParse(withUnit.group(1)!);
    if (value == null) return null;
    final unit = withUnit.group(2)!.toUpperCase();
    final power = switch (unit) {
      'K' => 1,
      'M' => 2,
      'G' => 3,
      'T' => 4,
      _ => 0,
    };
    if (power == 0) return null;
    var bytes = value;
    for (var index = 0; index < power; index++) {
      bytes *= 1024;
    }
    return bytes.round();
  }
  final plain = RegExp(r'\b(\d{5,})\b').firstMatch(text);
  return plain == null ? null : int.tryParse(plain.group(1)!);
}

/// Parses a `SHA256SUMS` file into archive name to lowercase hex digest.
///
/// Lines are `<64 hex>  <name>` (GNU coreutils also marks binary names with
/// `*`). Malformed lines are ignored rather than failing the whole file, so
/// one bad line does not block an install.
Map<String, String> parseSha256Sums(String text) {
  final sums = <String, String>{};
  final linePattern = RegExp(r'^([0-9A-Fa-f]{64})\s+\*?(\S.*)$');
  for (final line in const LineSplitter().convert(text)) {
    final match = linePattern.firstMatch(line.trim());
    if (match == null) continue;
    final name = match.group(2)!.trim();
    if (name.isEmpty) continue;
    sums[name.split('/').last] = match.group(1)!.toLowerCase();
  }
  return sums;
}
