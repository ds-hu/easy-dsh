// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:test/test.dart';

void main() {
  group('SessionStatus', () {
    test('carries the launch URL without exposing it in the origin', () {
      final launch = Uri.parse(
        'http://127.0.0.1:37867/?token=launch-capability',
      );
      final status = SessionStatus(
        phase: SessionPhase.online,
        origin: Uri.parse('http://127.0.0.1:37867'),
        launchUri: launch,
      );

      expect(status.launchUri, launch);
      expect(status.localUri, Uri.parse('http://127.0.0.1:37867'));
      expect(status.copyWith(phase: SessionPhase.stopping).launchUri, launch);
    });

    test('a tunnel status has no launch URL', () {
      const status = SessionStatus(phase: SessionPhase.idle);
      expect(status.launchUri, isNull);
      expect(status.localUri, isNull);
    });

    test('never prints the token', () {
      final status = SessionStatus(
        phase: SessionPhase.online,
        origin: Uri.parse('http://127.0.0.1:37867'),
        launchUri: Uri.parse('http://127.0.0.1:37867/?token=secret-token'),
      );

      expect(status.toString(), isNot(contains('secret-token')));
      expect(status.toString(), contains('launch token'));
    });
  });
}
