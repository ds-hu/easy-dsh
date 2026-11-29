// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

/// Pure helpers for reading output from the iSH sandbox.
///
/// Guest commands are watched through a byte-channel: chunks are raw pipe
/// reads, so they split lines and even UTF-8 sequences wherever the pipe
/// happened to fill. Everything here is deliberately free of Flutter and of
/// the platform channel so it can be unit-tested on any machine.

/// Splits a byte stream into lines on `\n`, tolerating chunks that end in the
/// middle of a UTF-8 sequence or in the middle of a line.
///
/// A trailing `\r` is stripped (guest tools occasionally emit CRLF), and
/// malformed bytes decode to U+FFFD instead of throwing: a command's output is
/// diagnostic text, not data the app must validate.
final class IshLineBuffer {
  final BytesBuilder _pending = BytesBuilder(copy: false);

  /// Feeds one chunk and returns every line it completed.
  List<String> add(Uint8List chunk) {
    _pending.add(chunk);
    final bytes = _pending.takeBytes();
    final lines = <String>[];
    var start = 0;
    for (var index = 0; index < bytes.length; index++) {
      if (bytes[index] != 0x0a) continue;
      lines.add(_decode(bytes, start, index));
      start = index + 1;
    }
    if (start < bytes.length) {
      _pending.add(bytes.sublist(start));
    }
    return lines;
  }

  /// Returns the unterminated tail, if any. Call when the command exits: a
  /// last line without a newline is still output.
  List<String> flush() {
    final bytes = _pending.takeBytes();
    if (bytes.isEmpty) return const <String>[];
    return <String>[_decode(bytes, 0, bytes.length)];
  }

  String _decode(Uint8List bytes, int start, int end) {
    var slice = bytes.sublist(start, end);
    if (slice.isNotEmpty && slice.last == 0x0d) {
      slice = slice.sublist(0, slice.length - 1);
    }
    return utf8.decode(slice, allowMalformed: true);
  }
}

final RegExp _versionPattern = RegExp(r'^v?\d+\.\d+\.\d+');

/// The `(node, npm)` versions from `node --version && npm --version` output.
///
/// Both tools print one bare version line; banners and warnings are ignored.
/// Returns nulls for whichever line is missing, so the caller can decide
/// which failure to report.
({String? node, String? npm}) nodeAndNpmVersions(String output) {
  final versions = <String>[
    for (final line in const LineSplitter().convert(output))
      if (_versionPattern.hasMatch(line.trim())) line.trim(),
  ];
  return (
    node: versions.isNotEmpty ? versions[0] : null,
    npm: versions.length > 1 ? versions[1] : null,
  );
}

/// Compares dotted version strings numerically, ignoring a leading `v` and any
/// suffix. Returns a negative number when [left] is older than [right].
///
/// Only major/minor/patch are significant here: the check this backs is
/// DSH's minimum Node.js, which no prerelease is allowed to satisfy.
int compareVersions(String left, String right) {
  List<int> parse(String value) {
    final trimmed = value.trim().replaceFirst(RegExp(r'^v'), '');
    return <int>[
      for (final part in trimmed.split('.'))
        int.tryParse(RegExp(r'^\d+').stringMatch(part) ?? '') ?? 0,
    ];
  }

  final a = parse(left);
  final b = parse(right);
  for (var index = 0; index < 3; index++) {
    final x = index < a.length ? a[index] : 0;
    final y = index < b.length ? b[index] : 0;
    if (x != y) return x - y;
  }
  return 0;
}

final RegExp _alpineVersionPattern = RegExp(
  r'^alpine-(\d+\.\d+\.\d+(?:-r\d+)?)',
);

/// A display label for the rootfs `/.version` marker.
///
/// The marker is written by ios/sandbox/prepare_alpine_rootfs.sh as
/// `alpine-<version>-<arch>-ish-<revision>`; an unrecognised value is shown
/// as-is rather than hidden, so a mismatch is visible in the probe.
String rootfsLabelFromVersion(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return 'Alpine';
  final match = _alpineVersionPattern.firstMatch(trimmed);
  return match == null ? trimmed : 'Alpine ${match.group(1)}';
}
