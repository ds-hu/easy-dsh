// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:ui' show Color;

import '../../../l10n/generated/app_localizations.dart';
import '../../local/runtime.dart';
import '../../theme/tokens.dart';

/// How the one local deployment reads in the UI: a word, and whether it is a
/// live state. A missing controller means the environment was never attached
/// on this build, which reads like "not deployed".
String localStatusWord(AppLocalizations l10n, LocalPhase? phase) =>
    switch (phase) {
      null => l10n.localStatusNotInstalled,
      LocalPhase.unsupported => l10n.localStatusUnavailable,
      LocalPhase.notInstalled => l10n.localStatusNotInstalled,
      LocalPhase.installing => l10n.localStatusInstalling,
      LocalPhase.starting => l10n.localStatusStarting,
      LocalPhase.ready => l10n.localStatusStopped,
      LocalPhase.running => l10n.localStatusRunning,
      LocalPhase.failed => l10n.localStatusFailed,
    };

/// The colour that word is painted in: teal only while it really runs, red
/// when it needs attention, quiet otherwise.
Color localStatusColor(DshColors colors, LocalPhase? phase) => switch (phase) {
  LocalPhase.running => colors.accent,
  LocalPhase.installing || LocalPhase.starting => colors.inkSecondary,
  LocalPhase.failed => colors.danger,
  _ => colors.inkMuted,
};
