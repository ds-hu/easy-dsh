// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import '../../../l10n/generated/app_localizations.dart';
import '../../downloads/download_sink.dart';

/// The sentence shown after a file the Harness page downloaded was saved.
///
/// The three places read differently because the user has to look in a
/// different place: the shared Downloads folder, the Files app on iOS, or (for
/// Android below 10) the app's own storage, which is deleted with the app.
String downloadSavedText(AppLocalizations l10n, SavedDownload saved) =>
    switch (saved.place) {
      DownloadPlace.downloads => l10n.browserDownloadSaved(saved.name),
      DownloadPlace.appDocuments => l10n.browserDownloadSavedFiles(saved.name),
      DownloadPlace.appStorage => l10n.browserDownloadSavedAppStorage(
        saved.name,
      ),
    };

/// The sentence shown when a download could not be transferred or saved.
String downloadFailedText(AppLocalizations l10n, String name) =>
    l10n.browserDownloadFailed(name);
