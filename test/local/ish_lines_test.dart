// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:typed_data';

import 'package:easy_dsh/src/local/ish_lines.dart';
import 'package:flutter_test/flutter_test.dart';

/// Unit tests for the iOS runtime's pure helpers: line splitting over raw
/// pipe bytes (including UTF-8 sequences cut in half), Node/npm version
/// parsing, version comparison and the rootfs label.
///
/// Nothing here boots iSH or touches the method channel; the runtime itself
/// needs a device and is covered by the build's smoke test.
void main() {
  group('IshLineBuffer', () {
    test('splits complete lines and keeps the unterminated tail', () {
      final buffer = IshLineBuffer();
      expect(buffer.add(_bytes('one\ntwo\npart')), <String>['one', 'two']);
      expect(buffer.flush(), <String>['part']);
    });

    test('flushes nothing when the output ended on a newline', () {
      final buffer = IshLineBuffer();
      expect(buffer.add(_bytes('done\n')), <String>['done']);
      expect(buffer.flush(), isEmpty);
    });

    test('joins a line split across chunks', () {
      final buffer = IshLineBuffer();
      expect(buffer.add(_bytes('npm wa')), isEmpty);
      expect(buffer.add(_bytes('rning\nok\n')), <String>['npm warning', 'ok']);
      expect(buffer.flush(), isEmpty);
    });

    test('decodes a UTF-8 sequence split across chunks', () {
      // U+4E2D (中) is e4 b8 ad; the first chunk ends inside the sequence.
      final buffer = IshLineBuffer();
      expect(buffer.add(Uint8List.fromList(<int>[0xe4, 0xb8])), isEmpty);
      expect(buffer.add(Uint8List.fromList(<int>[0xad, 0x0a])), <String>['中']);
    });

    test('strips a trailing carriage return but keeps empty lines', () {
      final buffer = IshLineBuffer();
      // A bare trailing CR is not a line ending; the line arrives with flush.
      expect(buffer.add(_bytes('first\r\n\r\nthird\r')), <String>['first', '']);
      expect(buffer.flush(), <String>['third']);
    });

    test('decodes malformed bytes instead of throwing', () {
      final buffer = IshLineBuffer();
      final lines = buffer.add(Uint8List.fromList(<int>[0xff, 0xfe, 0x0a]));
      expect(lines, hasLength(1));
      expect(lines.single, contains('\uFFFD'));
    });
  });

  group('nodeAndNpmVersions', () {
    test('reads both version lines and ignores warnings', () {
      final versions = nodeAndNpmVersions(
        'npm warn config production Use `--omit=dev` instead.\n'
        'v24.22.3\n'
        '11.6.2\n',
      );
      expect(versions.node, 'v24.22.3');
      expect(versions.npm, '11.6.2');
    });

    test('reports a missing npm line as null instead of guessing', () {
      final versions = nodeAndNpmVersions('v24.22.3\n');
      expect(versions.node, 'v24.22.3');
      expect(versions.npm, isNull);
    });

    test('reports empty output as no versions', () {
      final versions = nodeAndNpmVersions('');
      expect(versions.node, isNull);
      expect(versions.npm, isNull);
    });
  });

  group('compareVersions', () {
    test('orders versions numerically, not lexically', () {
      expect(compareVersions('v24.22.3', '24.9.0'), greaterThan(0));
      expect(compareVersions('24.9.0', '24.22.3'), lessThan(0));
      expect(compareVersions('24.9.0', '24.9.0'), 0);
    });

    test('treats missing components as zero and tolerates suffixes', () {
      expect(compareVersions('24', '24.0.0'), 0);
      expect(compareVersions('24.22.3-rc.1', '24.22.3'), 0);
      expect(compareVersions('23.11.1', '24.0.0'), lessThan(0));
    });
  });

  group('rootfsLabelFromVersion', () {
    test('turns the build marker into a display label', () {
      expect(
        rootfsLabelFromVersion('alpine-3.24.4-aarch64-ish-r1'),
        'Alpine 3.24.4',
      );
      expect(
        rootfsLabelFromVersion('alpine-3.24.4-r0-aarch64-ish-r1'),
        'Alpine 3.24.4-r0',
      );
    });

    test('shows an unrecognised marker instead of hiding the mismatch', () {
      expect(rootfsLabelFromVersion('custom-image'), 'custom-image');
      expect(rootfsLabelFromVersion('   '), 'Alpine');
    });
  });
}

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));
