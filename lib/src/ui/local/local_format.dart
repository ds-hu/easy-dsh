// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart' as core;
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/runtime.dart';
import '../../theme/tokens.dart';

/// The quiet label of one provisioning [step].
String stepLabel(AppLocalizations l10n, LocalStep step) => switch (step) {
  LocalStep.runtime => l10n.stepRuntime,
  LocalStep.rootfs => l10n.stepRootfs,
  LocalStep.base => l10n.stepBase,
  LocalStep.node => l10n.stepNode,
  LocalStep.dsh => l10n.stepDsh,
  LocalStep.office => l10n.stepOffice,
  LocalStep.check => l10n.stepCheck,
};

/// The word for a [LocalPhase] in the status hero.
///
/// An unsupported platform still gets a short word here; the explanatory
/// sentence is [AppLocalizations.localUnsupported], used as body copy.
String phaseLabel(AppLocalizations l10n, LocalPhase phase) => switch (phase) {
  LocalPhase.unsupported => l10n.localStatusUnavailable,
  LocalPhase.notInstalled => l10n.localStatusNotInstalled,
  LocalPhase.installing => l10n.localStatusInstalling,
  LocalPhase.ready => l10n.localStatusStopped,
  LocalPhase.starting => l10n.localStatusStarting,
  LocalPhase.running => l10n.localStatusRunning,
  LocalPhase.failed => l10n.localStatusFailed,
};

/// The word for a start [stage], for the status hero while a start is running.
///
/// A null stage means no stage was reported yet, which the phase's own word
/// still describes honestly; the UI can always render the result.
String localStartStageWord(AppLocalizations l10n, LocalStartStage? stage) =>
    switch (stage) {
      LocalStartStage.preparing => l10n.localStartPreparing,
      LocalStartStage.booting => l10n.localStartBooting,
      null => l10n.localStatusStarting,
    };

/// The colour that belongs to [phase]: teal only while the server is live,
/// red only when something broke, quiet ink otherwise.
Color phaseColor(DshColors colors, LocalPhase phase) => switch (phase) {
  LocalPhase.running => colors.accent,
  LocalPhase.failed => colors.danger,
  LocalPhase.installing || LocalPhase.starting => colors.inkSecondary,
  LocalPhase.ready ||
  LocalPhase.notInstalled ||
  LocalPhase.unsupported => colors.inkMuted,
};

/// The glyph for a step [state], or null when the row should animate instead
/// (a running step draws a spinner or its own thin progress).
(IconData?, Color?) stepGlyph(DshColors colors, LocalStepState state) =>
    switch (state) {
      LocalStepState.pending => (
        Icons.radio_button_unchecked_rounded,
        colors.inkMuted,
      ),
      LocalStepState.running => (null, colors.inkSecondary),
      LocalStepState.done => (Icons.check_rounded, colors.accent),
      LocalStepState.failed => (Icons.close_rounded, colors.danger),
      LocalStepState.skipped => (Icons.remove_rounded, colors.inkMuted),
    };

/// The trailing word for a step [state] worth naming, or null for the quiet
/// states.
String? stepStateWord(AppLocalizations l10n, LocalStepState state) =>
    switch (state) {
      LocalStepState.failed => l10n.stepFailed,
      LocalStepState.skipped => l10n.stepSkipped,
      _ => null,
    };

/// The sentence for a stable local error [code].
///
/// Codes are matched by prefix groups here (runtime exceptions append context,
/// e.g. `rootfs_download_failed`), so a new detail never turns into an English
/// technical string in front of the user. [localErrorUnknown] is the fallback.
String localErrorSentence(AppLocalizations l10n, String? code) {
  if (code == null || code.trim().isEmpty) return l10n.localErrorUnknown;
  final normalized = code.toLowerCase();
  bool mentions(List<String> needles) => needles.any(normalized.contains);
  if (normalized == 'environment_not_ready') return l10n.errorNotReady;
  // An exact code: `dsh_exited` would otherwise land in the generic npm/dsh
  // group below and read as a package failure instead of a stopped server.
  if (normalized == 'dsh_exited') return l10n.localErrorExited;
  if (mentions(const ['update_check'])) return l10n.localErrorUpdateCheck;
  if (mentions(const ['relaunch'])) return l10n.localErrorRelaunch;
  if (mentions(const ['remove'])) return l10n.localErrorRemove;
  if (mentions(const ['download'])) return l10n.localErrorDownload;
  if (mentions(const ['rootfs']) && !mentions(const ['extract'])) {
    return l10n.localErrorRootfs;
  }
  if (mentions(const ['unsupported_arch', 'arch'])) return l10n.localErrorArch;
  if (mentions(const ['extract', 'tar'])) return l10n.localErrorExtract;
  if (mentions(const ['disk', 'space', 'storage'])) return l10n.localErrorDisk;
  if (mentions(const ['release', 'distro_list'])) {
    return l10n.localErrorReleaseList;
  }
  if (mentions(const [
    'unsupported_platform',
    'runtime',
    'proot',
    'ish',
    'sandbox',
    'command',
    'boot',
  ])) {
    return l10n.localErrorRuntime;
  }
  if (mentions(const ['base', 'apt'])) return l10n.localErrorBase;
  if (mentions(const ['node'])) return l10n.localErrorNode;
  if (mentions(const ['exec', 'permission'])) return l10n.localErrorExec;
  if (mentions(const ['start'])) return l10n.localErrorStart;
  if (mentions(const ['dsh_version', 'version'])) {
    return l10n.localErrorDshVersion;
  }
  if (mentions(const ['npm', 'dsh', 'install', 'update'])) {
    return l10n.localErrorNpm;
  }
  return l10n.localErrorUnknown;
}

/// Formats [bytes] as the app does everywhere; a missing figure is a dash.
String formatBytes(int? bytes) => bytes == null ? '—' : core.formatBytes(bytes);

/// A short local timestamp for a file row: `11-28 17:02`.
String formatTime(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// Keeps both ends of a long value so a row stays one line: `sk-1…f8aa`.
String shortenMiddle(String text, {int max = 38}) {
  if (text.length <= max || max < 5) return text;
  final head = (max - 1) ~/ 2;
  final tail = max - 1 - head;
  return '${text.substring(0, head)}…${text.substring(text.length - tail)}';
}

/// The path below [root] as breadcrumb segments; [root] itself is the empty
/// list. The root comes from the runtime's probe, because the desktop
/// runtime's sandbox is an absolute host path rather than `/root`.
List<String> sandboxSegments(String path, {required String root}) {
  if (path == root) return const [];
  final normalized = core.SandboxPaths.normalize(path);
  if (!core.SandboxPaths.isWithin(root, normalized)) {
    return const [];
  }
  return core.SandboxPaths.relative(root, normalized).split('/');
}

/// The sandbox path of the first [count] breadcrumb [segments].
String sandboxPathOf(List<String> segments, int count, {required String root}) {
  if (count <= 0) return root;
  return '${root.endsWith('/') ? root.substring(0, root.length - 1) : root}'
      '/${segments.take(count).join('/')}';
}
