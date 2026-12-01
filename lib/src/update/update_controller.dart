// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/link_opener.dart';
import '../storage/update_skip_store.dart';
import '../version.dart';
import 'apk_download.dart';
import 'github_release.dart';
import 'release_client.dart';
import 'update_platform.dart';
import 'update_selection.dart';

/// Where an update check stands.
enum UpdateStatus {
  /// No check has run in this app session.
  idle,

  /// A check is in flight.
  checking,

  /// The installed build is current (or the release was not comparable).
  upToDate,

  /// A newer release was found; [UpdateController.release] describes it.
  available,

  /// The last check failed; [UpdateController.checkFailure] says why.
  error,
}

/// Why a check or a download failed.
enum UpdateFailure {
  /// The release document could not be read over the network.
  network,

  /// GitHub answered, but the document was not a usable release.
  unreadable,

  /// The APK could not be downloaded, or arrived incomplete.
  download,
}

/// The app-update state machine behind the Settings page.
///
/// It owns the only network and installer calls the app makes for updating
/// itself: GitHub's `releases/latest` document, the APK download into the app
/// cache, and the Android package-installer hand-off. Every seam is injectable,
/// so tests run without a network, a device or a file system, and no failure
/// ever escapes as an exception into the widget tree.
final class UpdateController extends ChangeNotifier {
  /// Creates a controller for [installedVersion] (the app's own version by
  /// default).
  ///
  /// [android] defaults to the running platform; tests set it to exercise the
  /// APK path on a desktop test host.
  UpdateController({
    String? installedVersion,
    ReleaseFetcher? fetchRelease,
    ApkPreparer? prepareApk,
    UpdatePlatform? platform,
    LinkOpener? openLink,
    UpdateSkipStore? skipStore,
    bool? android,
  }) : _installedVersion = installedVersion ?? appVersion,
       _fetchRelease = fetchRelease ?? fetchReleaseDocument,
       _prepareApk = prepareApk ?? prepareUpdateApk,
       _platform = platform ?? const ChannelUpdatePlatform(),
       _openLink = openLink ?? openInSystemBrowser,
       // ignore: prefer_initializing_formals
       _skipStore = skipStore,
       _android = android ?? Platform.isAndroid;

  final String _installedVersion;
  final ReleaseFetcher _fetchRelease;
  final ApkPreparer _prepareApk;
  final UpdatePlatform _platform;
  final LinkOpener _openLink;
  final UpdateSkipStore? _skipStore;
  final bool _android;

  UpdateStatus _status = UpdateStatus.idle;
  GitHubRelease? _release;
  UpdateCandidate? _candidate;
  UpdateFailure? _checkFailure;
  UpdateFailure? _downloadFailure;
  bool _downloading = false;
  int _received = 0;
  int? _total;
  File? _downloaded;
  bool _installing = false;
  UpdateInstallResult? _installResult;
  String? _skippedVersion;
  bool _promptOnAvailable = false;
  bool _promptDismissed = false;
  bool _disposed = false;

  /// The installed version the check compares against.
  String get installedVersion => _installedVersion;

  /// Whether updates arrive as an APK installed by Android's package installer.
  bool get isAndroid => _android;

  /// Where the check stands.
  UpdateStatus get status => _status;

  /// The newest final release GitHub advertised, once a check succeeded.
  GitHubRelease? get release => _release;

  /// The APK picked for this device; null off Android, and on Android when the
  /// release attached none.
  UpdateCandidate? get candidate => _candidate;

  /// Why the last check failed, when [status] is [UpdateStatus.error].
  UpdateFailure? get checkFailure => _checkFailure;

  /// Why the last download failed, when it failed.
  UpdateFailure? get downloadFailure => _downloadFailure;

  /// Whether an APK download is in flight.
  bool get downloading => _downloading;

  /// Bytes received by the current download.
  int get received => _received;

  /// Total bytes the download expects, when known.
  int? get total => _total;

  /// The fraction downloaded (0 to 1), or null while the size is unknown.
  double? get progress {
    final expected = _total;
    if (expected == null || expected <= 0) return null;
    return (_received / expected).clamp(0.0, 1.0).toDouble();
  }

  /// The APK downloaded and ready for the installer, if there is one.
  File? get downloadedFile => _downloaded;

  /// Whether the installer hand-off is in flight.
  bool get installing => _installing;

  /// The last installer result, once an install was attempted.
  UpdateInstallResult? get installResult => _installResult;

  /// The release tag the user asked not to be prompted about, if any.
  ///
  /// The Settings page keeps offering the release; only the launch prompt
  /// respects the choice.
  String? get skippedVersion => _skippedVersion;

  /// Whether the launch prompt should currently show an available update.
  ///
  /// A prompt only exists for a check started with `prompt: true` (the launch
  /// check), only while that check found a newer release, and only until the
  /// user answers it (Later) or skips that release.
  bool get promptPending =>
      _promptOnAvailable &&
      !_promptDismissed &&
      _status == UpdateStatus.available &&
      _release?.tag != _skippedVersion;

  /// Fetches GitHub's newest release and decides whether it is an update.
  ///
  /// Never throws: a network or document problem lands in [status] and
  /// [checkFailure] so the page can show it and retry. Checking again forgets a
  /// downloaded file from an earlier candidate.
  ///
  /// [prompt] is the launch check's request to open the update dialog when a
  /// newer release exists; a check the user asks for from the Settings page leaves
  /// it false and reports inline only.
  Future<void> check({bool prompt = false}) async {
    if (_status == UpdateStatus.checking || _downloading || _installing) {
      return;
    }
    _promptOnAvailable = prompt;
    _promptDismissed = false;
    _status = UpdateStatus.checking;
    _checkFailure = null;
    _downloadFailure = null;
    _release = null;
    _candidate = null;
    _downloaded = null;
    _installResult = null;
    _received = 0;
    _total = null;
    _notify();
    try {
      final document = await _fetchRelease(Uri.parse(latestReleaseApiUrl));
      final release = parseLatestRelease(document);
      _release = release;
      if (!isNewerRelease(release, _installedVersion)) {
        _status = UpdateStatus.upToDate;
        _notify();
        return;
      }
      // Read the stored choice before the dialog can see the offer; a failed
      // read only means the release is offered again.
      _skippedVersion = await _skipStore?.read();
      if (_android) {
        // ABI discovery is best effort: without it the selector still falls back
        // to the first APK in the release, so a broken native channel must not
        // turn an available update into an error.
        var abis = const <String>[];
        try {
          abis = await _platform.supportedAbis();
        } on Object {
          abis = const <String>[];
        }
        _candidate = selectAndroidUpdate(release, abis);
      }
      _status = UpdateStatus.available;
    } on FormatException {
      _checkFailure = UpdateFailure.unreadable;
      _status = UpdateStatus.error;
    } on Object {
      _checkFailure = UpdateFailure.network;
      _status = UpdateStatus.error;
    }
    _notify();
  }

  /// Downloads the candidate APK into the app cache, reporting progress.
  ///
  /// Never throws: failures land in [downloadFailure]. A complete file from an
  /// earlier attempt is reused instead of downloaded again.
  Future<void> download() async {
    final candidate = _candidate;
    if (_downloading ||
        candidate == null ||
        _status != UpdateStatus.available) {
      return;
    }
    _downloading = true;
    _downloadFailure = null;
    _installResult = null;
    _received = 0;
    _total = candidate.asset.size > 0 ? candidate.asset.size : null;
    _notify();
    try {
      _downloaded = await _prepareApk(candidate, onProgress: _onProgress);
    } on Object {
      _downloadFailure = UpdateFailure.download;
      _downloaded = null;
    } finally {
      _downloading = false;
      _notify();
    }
  }

  void _onProgress(int received, int? total) {
    _received = received;
    final expected = total ?? _candidate?.asset.size;
    if (expected != null && expected > 0) _total = expected;
    _notify();
  }

  /// Hands the downloaded APK to the system package installer.
  ///
  /// Returns whether the installer was opened; a refusal lands in
  /// [installResult] so the page can explain it.
  Future<bool> install() async {
    final file = _downloaded;
    if (_installing || file == null) return false;
    _installing = true;
    _installResult = null;
    _notify();
    try {
      final result = await _platform.installApk(file.path);
      _installResult = result;
      return result.launched;
    } on Object {
      _installResult = const UpdateInstallResult.failed(
        UpdateInstallFailure.failed,
      );
      return false;
    } finally {
      _installing = false;
      _notify();
    }
  }

  /// Dismisses the launch prompt for this app run.
  ///
  /// The update stays available on the Settings page; the next launch asks again
  /// rather than skipping the release.
  void later() {
    if (!_promptOnAvailable) return;
    _promptDismissed = true;
    _notify();
  }

  /// Stops offering this release in the launch prompt, now and in later runs.
  ///
  /// The Settings page still lists it, and [clearSkippedRelease] undoes the choice.
  Future<void> skipRelease() async {
    final tag = _release?.tag;
    if (tag == null) return;
    _skippedVersion = tag;
    _promptDismissed = true;
    _notify();
    try {
      await _skipStore?.write(tag);
    } on Object {
      // The in-memory choice still hides the prompt this run; a lost file only
      // offers the release once more after a restart.
    }
  }

  /// Offers the skipped release in the launch prompt again.
  Future<void> clearSkippedRelease() async {
    if (_skippedVersion == null) return;
    _skippedVersion = null;
    _notify();
    try {
      await _skipStore?.write(null);
    } on Object {
      // Offering the release again must not fail because a preference file
      // could not be written.
    }
  }

  /// Opens the system page where installing unknown apps is allowed.
  ///
  /// Only meaningful after [install] reported a permission failure; returns
  /// false when the platform has no such page or refused to open it.
  Future<bool> openInstallSettings() async {
    try {
      return await _platform.openInstallSettings();
    } on Object {
      return false;
    }
  }

  /// Opens the release page in the system browser.
  ///
  /// Returns false when no release was read yet or the platform refused; never
  /// throws.
  Future<bool> openReleasePage() async {
    final page = _release?.pageUrl;
    if (page == null) return false;
    try {
      return await _openLink(page);
    } on Object {
      return false;
    }
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
