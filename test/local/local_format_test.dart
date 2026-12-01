// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/local/runtime.dart';
import 'package:easy_dsh/src/ui/local/local_format.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final zh = lookupAppLocalizations(const Locale('zh'));

  test('a start stage reads as the work it describes', () {
    expect(
      localStartStageWord(en, LocalStartStage.preparing),
      'Preparing the environment',
    );
    expect(
      localStartStageWord(en, LocalStartStage.booting),
      'Starting the Linux environment',
    );
    // No stage reported yet: the phase's own word is the honest fallback.
    expect(localStartStageWord(en, null), 'Starting');
    expect(localStartStageWord(zh, LocalStartStage.preparing), '正在准备环境');
  });

  test('a server that stopped on its own is not a package failure', () {
    expect(
      localErrorSentence(en, 'dsh_exited'),
      contains('stopped unexpectedly'),
    );
    expect(localErrorSentence(zh, 'dsh_exited'), contains('意外停止'));
    // The generic `dsh` group must not win over the exact code.
    expect(localErrorSentence(en, 'dsh_exited'), isNot(contains('package')));
  });
}
