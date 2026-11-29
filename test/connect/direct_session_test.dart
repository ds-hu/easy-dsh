// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/connect/direct_session.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reports the origin and the launch URL separately', () async {
    final link = DirectLink(
      origin: Uri.parse('http://192.168.1.20:3080'),
      token: 'launch-capability',
    );
    final session = DirectSession(
      link: link,
      check: (address) async => const DirectProbeResult(
        reachable: true,
        isHarness: true,
        latency: Duration(milliseconds: 4),
      ),
    );
    addTearDown(session.stop);

    await session.start();

    expect(session.status.phase, SessionPhase.online);
    expect(session.status.origin, Uri.parse('http://192.168.1.20:3080'));
    expect(session.status.localUri, Uri.parse('http://192.168.1.20:3080'));
    expect(
      session.status.launchUri?.queryParameters['token'],
      'launch-capability',
    );
  });

  test('a tokenless direct link has no launch URL', () async {
    final session = DirectSession(
      link: DirectLink(origin: Uri.parse('http://192.168.1.20:3080')),
      check: (address) async => const DirectProbeResult(
        reachable: true,
        isHarness: true,
        latency: Duration(milliseconds: 4),
      ),
    );
    addTearDown(session.stop);

    await session.start();

    expect(session.status.launchUri, isNull);
  });
}
