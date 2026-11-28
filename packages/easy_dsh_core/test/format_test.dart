// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

void main() {
  group('formatLatency', () {
    test('shows tenths below a millisecond', () {
      expect(formatLatency(const Duration(microseconds: 400)), '0.4 ms');
    });

    test('shows whole milliseconds', () {
      expect(formatLatency(const Duration(milliseconds: 12)), '12 ms');
      expect(formatLatency(const Duration(microseconds: 12500)), '13 ms');
    });

    test('switches to seconds for slow paths', () {
      expect(formatLatency(const Duration(milliseconds: 1200)), '1.2 s');
      expect(formatLatency(const Duration(seconds: 12)), '12 s');
    });

    test('never renders a negative number', () {
      expect(formatLatency(const Duration(seconds: -1)), '—');
    });
  });

  group('formatBytes', () {
    test('counts bytes, then binary units', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(-1), '0 B');
      expect(formatBytes(512), '512 B');
      expect(formatBytes(1024), '1.0 KB');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(1024 * 1024 * 3), '3.0 MB');
      expect(formatBytes(1024 * 1024 * 1024 * 2), '2.0 GB');
    });
  });

  group('shorten', () {
    test('keeps both ends of a long string', () {
      expect(shorten('abcdefghijklmnop', head: 4, tail: 4), 'abcd…mnop');
    });

    test('leaves short strings alone', () {
      expect(shorten('tc1234567890', head: 8, tail: 6), 'tc1234567890');
    });
  });
}
