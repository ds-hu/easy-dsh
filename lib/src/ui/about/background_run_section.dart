// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../background/background_run.dart';
import '../../platform/capabilities.dart';
import '../../theme/tokens.dart';
import '../local/local_widgets.dart';
import '../widgets/surface.dart';

/// The background-running opt-in on the Settings page.
///
/// This is a device preference that belongs to the app, not to one connection
/// or one local deployment: it decides whether Easy DSH keeps running after it
/// leaves the foreground. It starts no DSH.
/// The section reads the one [BackgroundRunController] directly and sends the
/// user's intents back to it, so the state machine stays the only owner of the
/// permissions, the service and the stored choice.
///
/// Desktop platforms do not suspend an app the way a phone does, so they have
/// no such switch and the section draws nothing there.
final class BackgroundRunSection extends StatelessWidget {
  /// Creates the section over [controller].
  const BackgroundRunSection({super.key, required this.controller});

  /// The app's background-running state machine.
  final BackgroundRunController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!Capabilities.backgroundRun && !controller.supported) {
          return const SizedBox.shrink();
        }
        final l10n = AppLocalizations.of(context);
        final colors = DshColors.of(context);
        final textTheme = Theme.of(context).textTheme;
        final enabled = controller.enabled;
        final active = controller.active;
        final supported = controller.supported;
        final busy = controller.busy;
        final status = !enabled
            ? l10n.backgroundInactive
            : active
            ? l10n.backgroundActive
            : l10n.backgroundReady;
        final caption = textTheme.bodySmall?.copyWith(color: colors.inkMuted);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionLabel(l10n.sectionBackground),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.backgroundIntro, style: caption),
                  const SizedBox(height: DshSpace.sm),
                  Row(
                    children: [
                      LocalStatusDot(live: active),
                      const SizedBox(width: DshSpace.xs),
                      Expanded(
                        child: Text(
                          status,
                          style: textTheme.bodyMedium?.copyWith(
                            color: active ? colors.accent : colors.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!supported) ...[
                    const SizedBox(height: DshSpace.sm),
                    LocalNotice(
                      message: l10n.backgroundUnsupported,
                      danger: false,
                    ),
                  ] else ...[
                    // The permission hints only matter once the user opted in;
                    // before that the allow note below says what Android asks
                    // for.
                    if (enabled && !controller.notificationsGranted) ...[
                      const SizedBox(height: DshSpace.sm),
                      LocalNotice(
                        message: l10n.backgroundNotificationsDenied,
                        danger: false,
                        action: TextButton(
                          onPressed: busy
                              ? null
                              : () => unawaited(
                                  controller.grantMissingPermission(),
                                ),
                          child: Text(l10n.backgroundGrantPermission),
                        ),
                      ),
                    ],
                    if (enabled &&
                        Capabilities.backgroundRunAndroid &&
                        !controller.batteryUnrestricted) ...[
                      const SizedBox(height: DshSpace.sm),
                      LocalNotice(
                        message: l10n.backgroundBatteryHint,
                        danger: false,
                        action: TextButton(
                          onPressed: busy
                              ? null
                              : () =>
                                    unawaited(controller.openBatterySettings()),
                          child: Text(l10n.backgroundBatterySettings),
                        ),
                      ),
                    ],
                    if (Capabilities.backgroundRunIos) ...[
                      const SizedBox(height: DshSpace.xs),
                      Text(l10n.backgroundIosAudio, style: caption),
                    ],
                  ],
                  if (controller.errorCode != null) ...[
                    const SizedBox(height: DshSpace.sm),
                    LocalNotice(
                      message: l10n.backgroundFailed,
                      detail: controller.errorCode,
                    ),
                  ],
                  if (supported || enabled) ...[
                    const SizedBox(height: DshSpace.md),
                    LocalActionRow(
                      children: [
                        if (!enabled)
                          FilledButton(
                            onPressed: busy
                                ? null
                                : () => unawaited(_enable(context)),
                            child: Text(l10n.backgroundAllow),
                          )
                        else
                          OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => unawaited(controller.disable()),
                            child: Text(l10n.backgroundTurnOff),
                          ),
                      ],
                    ),
                  ],
                  if (!enabled &&
                      supported &&
                      Capabilities.backgroundRunAndroid) ...[
                    const SizedBox(height: DshSpace.xs),
                    Text(l10n.backgroundAllowNote, style: caption),
                  ],
                  if (busy) ...[
                    const SizedBox(height: DshSpace.xs),
                    Text(l10n.backgroundRequesting, style: caption),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Turns the opt-in on with the notification text this locale uses.
  Future<void> _enable(BuildContext context) async {
    // The controller owns no user-facing strings; the shell usually sets these
    // from the first frame, and the button repeats them for the opt-in itself.
    final l10n = AppLocalizations.of(context);
    await controller.enable(
      notificationTitle: l10n.backgroundNotificationTitle,
      notificationBody: l10n.backgroundNotificationBody,
    );
  }
}
