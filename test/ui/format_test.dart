// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh/src/theme/tokens.dart';
import 'package:easy_dsh/src/ui/assistants/local_status.dart';
import 'package:easy_dsh/src/ui/format.dart';
import 'package:easy_dsh/src/ui/local/local_format.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final zh = lookupAppLocalizations(const Locale('zh'));

  TunnelPath path({
    Duration latency = const Duration(milliseconds: 12),
    bool direct = true,
  }) => TunnelPath(
    latency: latency,
    direct: direct,
    endpoint: direct ? '203.0.113.7:41641' : null,
    relayCode: direct ? null : 'hkg',
    relayRegionId: direct ? 0 : 1,
  );

  test('status words follow the phase', () {
    expect(statusWord(en, SessionPhase.idle), 'Not connected');
    expect(statusWord(en, SessionPhase.connecting), 'Connecting');
    expect(statusWord(en, SessionPhase.online), 'Connected');
    expect(statusWord(en, SessionPhase.stopping), 'Disconnecting');
    expect(statusWord(en, SessionPhase.failed), 'Failed');
    expect(statusWord(zh, SessionPhase.online), '已连接');
  });

  test('the caption names the path and the figure', () {
    expect(pathCaption(en, SessionPhase.online, path()), '12 ms · direct');
    expect(
      pathCaption(
        en,
        SessionPhase.online,
        path(latency: const Duration(milliseconds: 84), direct: false),
      ),
      '84 ms · relay HKG',
    );
    expect(pathCaption(zh, SessionPhase.online, path()), '12 ms · 直连');
    expect(pathCaption(en, SessionPhase.connecting, null), 'Connecting');
    expect(pathCaption(en, SessionPhase.failed, path()), 'Failed');
    expect(pathCaption(en, SessionPhase.idle, null), 'No probe yet');
  });

  test('the local caption never names a latency', () {
    expect(localPathCaption(en, SessionPhase.online), 'Local');
    expect(localPathCaption(zh, SessionPhase.online), '本地');
    expect(localPathCaption(en, SessionPhase.connecting), 'Connecting');
    expect(localPathCaption(en, SessionPhase.failed), 'Failed');
    expect(localPathCaption(en, SessionPhase.idle), 'Not connected');
  });

  test('the meter keeps the last reading through a failure', () {
    expect(meterReading(SessionPhase.online, path()), '12 ms');
    expect(meterReading(SessionPhase.failed, path()), '12 ms');
    expect(meterReading(SessionPhase.idle, null), '—');
    expect(meterReading(SessionPhase.connecting, null), '—');
  });

  test('failures become sentences', () {
    expect(
      failureSentence(en, SessionFailure.addressRejected),
      contains('tailcat'),
    );
    expect(
      failureSentence(en, SessionFailure.relayUnreachable),
      contains('relay'),
    );
    expect(
      failureSentence(en, SessionFailure.libraryMissing),
      contains('library'),
    );
    expect(failureSentence(en, null), contains('Retry'));
    expect(
      failureSentence(en, SessionFailure.localPortBusy),
      contains('18080'),
    );
  });

  test('direct and local failures become sentences', () {
    expect(
      failureSentence(en, SessionFailure.hostUnreachable),
      contains('Nothing answered'),
    );
    expect(
      failureSentence(en, SessionFailure.hostTimeout),
      contains('too long'),
    );
    expect(
      failureSentence(en, SessionFailure.tlsRejected),
      contains('certificate'),
    );
    expect(
      failureSentence(en, SessionFailure.localNotInstalled),
      contains('not deployed'),
    );
    expect(
      failureSentence(en, SessionFailure.localStartFailed),
      contains('did not start'),
    );
    expect(
      failureSentence(en, SessionFailure.localUnsupported),
      contains('cannot deploy'),
    );
  });

  test('release-list failures name the network', () {
    for (final code in ['release_index_failed', 'distro_list_failed']) {
      expect(localErrorSentence(en, code), contains('network'));
      expect(localErrorSentence(zh, code), contains('网络'));
    }
    // The detail text never reaches the user.
    expect(localErrorSentence(en, 'unknown'), contains('Try again'));
  });

  test('local phases read as words with a live colour', () {
    expect(localStatusWord(en, null), 'Not deployed');
    expect(localStatusWord(en, LocalPhase.notInstalled), 'Not deployed');
    expect(localStatusWord(en, LocalPhase.installing), 'Deploying');
    expect(localStatusWord(en, LocalPhase.ready), 'Stopped');
    expect(localStatusWord(en, LocalPhase.running), 'Running');
    expect(localStatusWord(en, LocalPhase.failed), 'Needs attention');
    expect(
      localStatusColor(DshColors.dark, LocalPhase.running),
      DshColors.dark.accent,
    );
    expect(
      localStatusColor(DshColors.dark, LocalPhase.failed),
      DshColors.dark.danger,
    );
  });

  test('long identifiers keep both ends', () {
    const address = 'tc4f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f';
    expect(shortAddress(address), startsWith(address.substring(0, 9)));
    expect(shortAddress(address), contains('…'));
    expect(
      shortAddress(address),
      endsWith(address.substring(address.length - 6)),
    );
    expect(
      shortKey('nodekey:9f2c41ab77de03c5e8b6a1d4f70c928e5b3a6d1c8f4e2a7b'),
      contains('…'),
    );
  });
}
