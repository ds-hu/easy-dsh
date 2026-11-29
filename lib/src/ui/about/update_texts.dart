// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import '../../../l10n/generated/app_localizations.dart';
import '../../update/update_controller.dart';
import '../../update/update_platform.dart';

/// The sentence explaining why an update check failed.
String updateCheckFailureSentence(
  AppLocalizations l10n,
  UpdateFailure? failure,
) => switch (failure) {
  UpdateFailure.unreadable => l10n.aboutUpdateUnreadable,
  UpdateFailure.network ||
  UpdateFailure.download ||
  null => l10n.aboutUpdateCheckFailed,
};

/// The sentence explaining why the package installer could not take over.
String updateInstallFailureSentence(
  AppLocalizations l10n,
  UpdateInstallFailure failure,
) => switch (failure) {
  UpdateInstallFailure.permissionDenied => l10n.aboutUpdateInstallPermission,
  UpdateInstallFailure.signatureMismatch => l10n.aboutUpdateInstallSignature,
  UpdateInstallFailure.fileMissing => l10n.aboutUpdateInstallMissing,
  UpdateInstallFailure.noInstaller => l10n.aboutUpdateInstallNoInstaller,
  UpdateInstallFailure.unsupported => l10n.aboutUpdateInstallUnsupported,
  UpdateInstallFailure.failed => l10n.aboutUpdateInstallFailed,
};
