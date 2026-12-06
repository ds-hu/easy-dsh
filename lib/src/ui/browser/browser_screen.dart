// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../downloads/download_scope.dart';
import '../../downloads/harness_downloads.dart';
import '../../platform/capabilities.dart';
import '../../state/app_model.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../detail/failure_note.dart';
import '../format.dart';
import '../local/local_setup_screen.dart';
import '../trace/signal_trace.dart';
import '../widgets/brand.dart';
import '../widgets/controls.dart';
import '../widgets/empty_state.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';
import 'browser_keep_alive.dart';
import 'browser_page_guard.dart';
import 'browser_safe_area.dart';
import 'browser_scripts.dart';
import 'download_texts.dart';
import 'harness_download_script.dart';
import 'microphone.dart';

/// Settings shared by the Harness page and every window it opens.
///
/// Multi-window support is what keeps a page's `window.open()` (DSH signs in
/// through a popup) from being handled as a top-level navigation that replaces
/// the Harness with the popup's first document; `onCreateWindow` supplies the
/// in-app window the engine then asks for.
InAppWebViewSettings _webViewSettings() => InAppWebViewSettings(
  mediaPlaybackRequiresUserGesture: false,
  supportZoom: false,
  javaScriptCanOpenWindowsAutomatically: true,
  supportMultipleWindows: true,
);

/// The harness itself, inside the app where the platform has an embeddable
/// WebView, and in the system browser on Linux.
final class BrowserScreen extends StatefulWidget {
  /// Creates the browser.
  const BrowserScreen({super.key, required this.assistant});

  /// The assistant whose Harness is shown.
  final DshAssistant assistant;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

final class _BrowserScreenState extends State<BrowserScreen> {
  InAppWebViewController? _webView;
  bool _loading = true;
  bool _failed = false;
  bool _externalOpened = false;
  bool _externalScheduled = false;
  bool _authRetried = false;
  int _generation = 0;
  String? _keepAliveKey;
  bool _restoredPage = false;
  Uri? _pageLaunchUri;
  Uri? _pageOrigin;

  /// The native window the page asked for, while its in-app window is shown.
  int? _popupWindowId;

  /// Whether the popup's first document is still loading.
  bool _popupLoading = true;

  /// The page (assistant + origin) the current popup belongs to.
  String? _popupOriginKey;

  /// One automatic recovery from a foreign top-level document (`about:blank`).
  bool _recoveredForeignPage = false;

  /// The app's download controller, when the tree provides one; the page's
  /// download bridge is installed only then.
  HarnessDownloadController? _downloads;

  /// The subscription that turns finished transfers into toasts.
  StreamSubscription<DownloadOutcome>? _downloadReports;

  /// The microphone policy the WebView asks before granting page capture.
  final BrowserMicrophone _microphone = BrowserMicrophone.platformDefault();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final downloads = DownloadScope.maybeOf(context);
    if (identical(downloads, _downloads)) return;
    unawaited(_downloadReports?.cancel());
    _downloads = downloads;
    _downloadReports = downloads?.outcomes.listen(_reportDownload);
  }

  @override
  void dispose() {
    unawaited(_downloadReports?.cancel());
    super.dispose();
  }

  /// Registers the page's download handler, when the app provided a
  /// controller.
  ///
  /// The injected script posts base64 chunks to this handler; the bytes are
  /// written under the app's cache and only a finished file is handed to the
  /// platform's Downloads folder, so a cancelled transfer never leaves a half
  /// file behind.
  void _installDownloadBridge(InAppWebViewController controller) {
    final downloads = _downloads;
    if (downloads == null) return;
    controller.addJavaScriptHandler(
      handlerName: harnessDownloadHandlerName,
      callback: downloads.handle,
    );
  }

  /// Tells the user where a downloaded file went, or that it failed.
  ///
  /// The message stays up longer than the usual toast: it names the file and
  /// the folder the user has to open.
  void _reportDownload(DownloadOutcome outcome) {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final message = switch (outcome) {
      DownloadSaved(:final saved) => downloadSavedText(l10n, saved),
      DownloadFailed(:final name) => downloadFailedText(l10n, name),
    };
    showToast(context, message, duration: const Duration(seconds: 4));
  }

  void _reload() {
    final controller = _webView;
    if (controller != null && !_failed) {
      unawaited(_reloadCurrentPage(controller));
      return;
    }
    _reloadFromLaunch();
  }

  /// Discards the native page and starts a new WebView from the launch URL.
  void _reloadFromLaunch() {
    // A failed page is kept alive like any other; discard it so the next
    // WebView starts from the launch URL instead of reattaching the failure.
    final key = _keepAliveKey;
    if (key != null) browserKeepAlives.release(key);
    setState(() {
      _failed = false;
      _loading = true;
      _authRetried = false;
      _recoveredForeignPage = false;
      _clearPopupState();
      _generation++;
    });
  }

  /// Reloads what the page is showing, healing a page a new-window request
  /// replaced with `about:blank` instead of reloading the blank document.
  Future<void> _reloadCurrentPage(InAppWebViewController controller) async {
    WebUri? current;
    try {
      current = await controller.getUrl();
    } on Object {
      current = null;
    }
    if (!mounted) return;
    if (current != null &&
        (current.scheme == 'http' || current.scheme == 'https')) {
      try {
        await controller.reload();
      } on Object {
        // The controller may already be detached; a fresh page is the fallback.
        if (mounted) _reloadFromLaunch();
      }
      return;
    }
    final target = browserRecoveryTarget(
      origin: _pageOrigin,
      launchUri: _pageLaunchUri,
    );
    if (target == null) {
      _reloadFromLaunch();
      return;
    }
    await _loadPage(controller, target);
  }

  Future<void> _loadPage(InAppWebViewController controller, Uri uri) async {
    try {
      await controller.loadUrl(
        urlRequest: URLRequest(url: WebUri(uri.toString())),
      );
    } on Object {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  /// The route back into the page for a foreign top-level document.
  ///
  /// A window request that an engine routes into the page itself (instead of
  /// opening the in-app window `onCreateWindow` provides) replaces the Harness
  /// with `about:blank`. Recover once; a second foreign document is a failure
  /// the Retry button can rebuild from.
  void _healForeignPage(
    InAppWebViewController controller,
    WebUri? url,
    Uri origin,
  ) {
    final scheme = url?.scheme;
    if (browserIsForeignTopLevelDocument(scheme)) {
      if (!_recoveredForeignPage) {
        _recoveredForeignPage = true;
        unawaited(_loadPage(controller, origin));
        return;
      }
      setState(() {
        _loading = false;
        _failed = true;
      });
      return;
    }
    _recoveredForeignPage = false;
    setState(() {
      _loading = false;
      _failed = false;
      _authRetried = false;
    });
  }

  /// Opens the in-app window a page's `window.open()` / `target="_blank"` asked
  /// for. Returning `true` makes the engine hand the window to this WebView
  /// instead of navigating the Harness page to its first document.
  Future<bool> _onCreateWindow(
    InAppWebViewController controller,
    CreateWindowAction action,
  ) async {
    if (!mounted) return false;
    setState(() {
      _popupWindowId = action.windowId;
      _popupLoading = true;
    });
    return true;
  }

  /// Answers a permission request for the page's own origin.
  ///
  /// The page URL is read at request time rather than remembered from the
  /// build, so a redirect or a page that is still loading is compared by the
  /// document that actually asked. A WebView that cannot answer has no page
  /// and is denied by [BrowserMicrophone].
  Future<PermissionResponse?> _onPermissionRequest(
    InAppWebViewController controller,
    PermissionRequest request,
  ) async {
    Uri? page;
    try {
      page = await controller.getUrl();
    } on Object {
      page = null;
    }
    return _microphone.handle(request, pageUrl: page);
  }

  void _setPopupLoading(int windowId, bool loading) {
    if (!mounted || _popupWindowId != windowId || _popupLoading == loading) {
      return;
    }
    setState(() => _popupLoading = loading);
  }

  void _closePopup() {
    if (!mounted || _popupWindowId == null) return;
    setState(_clearPopupState);
  }

  void _closePopupWindow(int windowId) {
    if (!mounted || _popupWindowId != windowId) return;
    setState(_clearPopupState);
  }

  void _clearPopupState() {
    _popupWindowId = null;
    _popupLoading = true;
  }

  Future<void> _openExternally(AppModel model) async {
    _externalOpened = true;
    final opened = await model.openExternally();
    if (!opened && mounted) {
      showToast(context, AppLocalizations.of(context).browserOpenFailed);
    }
  }

  Future<void> _copyAddress(AppModel model) async {
    final uri = model.harnessUri;
    if (uri == null) return;
    await Clipboard.setData(ClipboardData(text: uri.toString()));
    if (mounted) {
      showToast(context, AppLocalizations.of(context).addressCopied);
    }
  }

  Future<void> _disconnect(AppModel model) async {
    await model.disconnect();
    if (mounted) Navigator.of(context).pop();
  }

  /// Drops the stored cookies and loads the Harness's launch URL again.
  ///
  /// A Harness that answers 401 wants the one-time token from the URL
  /// `dsh web` printed; the tokenless origin can never authenticate. Loading
  /// the launch URL exchanges the token for the cookie, so this heals a stale
  /// or missing cookie instead of reloading the address that just failed.
  Future<void> _healCookies(Uri launchUri) async {
    if (_authRetried) {
      // The token was rejected too. Show the ordinary failure instead of the
      // server's raw 401 page; Retry builds a fresh WebView and token.
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
      return;
    }
    _authRetried = true;
    try {
      await CookieManager.instance().deleteAllCookies();
    } on Object {
      // The cookie store is per platform; when it cannot be cleared the
      // launch URL still mints a fresh cookie for this authority.
    }
    if (!mounted) return;
    final controller = _webView;
    if (controller == null) {
      _reload();
      return;
    }
    await controller.loadUrl(
      urlRequest: URLRequest(url: WebUri(launchUri.toString())),
    );
  }

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final live = model.sessionAssistant?.id == widget.assistant.id;
    final status = live
        ? model.status
        : const SessionStatus(phase: SessionPhase.idle);
    final uri = status.localUri;
    final online = uri != null;
    if (!online) {
      // The page of a dead session can never be reattached; release its native
      // view instead of keeping a stale page alive for the whole app run.
      browserKeepAlives.releaseAssistant(widget.assistant.id);
      _keepAliveKey = null;
    }

    if (online &&
        !Capabilities.browserMode.hasWebView &&
        !_externalOpened &&
        !_externalScheduled) {
      _externalScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_externalOpened) unawaited(_openExternally(model));
      });
    }

    return PopScope(
      // The in-app window is a layer over the Harness page: Back closes it
      // instead of leaving the screen behind it.
      canPop: _popupWindowId == null,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _closePopup();
      },
      child: Scaffold(
        body: BrowserSafeArea(
          child: Column(
            children: [
              _BrowserBar(
                assistant: widget.assistant,
                status: status,
                live: live,
                local: widget.assistant.kind == AssistantKind.local,
                onBack: () => Navigator.of(context).maybePop(),
                onRefresh: online ? _reload : null,
                onOpenExternal: online ? () => _openExternally(model) : null,
                onCopyAddress: online ? () => _copyAddress(model) : null,
                onDisconnect: live && status.isOnline
                    ? () => _disconnect(model)
                    : null,
              ),
              if (online && _loading && Capabilities.browserMode.hasWebView)
                SizedBox(
                  height: 1.5,
                  child: LinearProgressIndicator(
                    minHeight: 1.5,
                    backgroundColor: colors.hairline,
                    color: colors.accent,
                  ),
                ),
              Expanded(
                child: uri == null
                    ? _buildOffline(context, model, l10n, status)
                    // Load the launch URL when the session has one: it is how
                    // a direct or local Harness authenticates this client, and
                    // the server answers with the cookie the rest of the
                    // session uses.
                    : _buildBody(
                        context,
                        model,
                        l10n,
                        status.launchUri ?? uri,
                        uri,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppModel model,
    AppLocalizations l10n,
    Uri launchUri,
    Uri origin,
  ) {
    if (!Capabilities.browserMode.hasWebView) {
      return _ExternalPane(
        l10n: l10n,
        uri: launchUri,
        onOpen: () => _openExternally(model),
        onCopy: () => _copyAddress(model),
      );
    }
    final colors = DshColors.of(context);
    _pageLaunchUri = launchUri;
    _pageOrigin = origin;
    // The native page outlives this route: closing the Harness screen only
    // detached it, and reopening the same Harness origin reattaches it, so the
    // user returns to the page they left instead of the root URL.
    final keepAliveKey = browserPageKey(widget.assistant.id, origin);
    _keepAliveKey = keepAliveKey;
    if (_popupOriginKey != keepAliveKey) {
      // A window belongs to the page that opened it; a new page must not show
      // the old native window.
      _popupOriginKey = keepAliveKey;
      _clearPopupState();
    }
    final restored = browserKeepAlives.isLive(keepAliveKey);
    if (restored && !_restoredPage) {
      _restoredPage = true;
      // A reattached page fires no load event, so clear the initial progress
      // bar once the first frame is up.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _loading = false);
      });
    }
    final keepAlive = browserKeepAlives.acquire(keepAliveKey);
    final popupWindowId = _popupWindowId;
    return Stack(
      children: [
        InAppWebView(
          // The key carries no token: widget keys can end up in diagnostics.
          key: ValueKey('$origin#$_generation'),
          keepAlive: keepAlive,
          initialUrlRequest: URLRequest(url: WebUri(launchUri.toString())),
          initialSettings: _webViewSettings(),
          // Swipes open the sidebars DSH itself draws and downloads are
          // taken from the page's own download anchors; both scripts click or
          // read the client's own controls, so no DSH change is involved.
          initialUserScripts: browserUserScripts,
          onWebViewCreated: (controller) {
            _webView = controller;
            _installDownloadBridge(controller);
          },
          onCreateWindow: _onCreateWindow,
          onPermissionRequest: _onPermissionRequest,
          onCloseWindow: (controller) => _closePopup(),
          onLoadStart: (controller, url) {
            if (mounted) setState(() => _loading = true);
          },
          onLoadStop: (controller, url) {
            if (!mounted) return;
            _healForeignPage(controller, url, origin);
          },
          onReceivedError: (controller, request, error) {
            if (mounted && (request.isForMainFrame ?? true)) {
              setState(() {
                _loading = false;
                _failed = true;
              });
            }
          },
          onReceivedHttpError: (controller, request, response) {
            if (!mounted || !(request.isForMainFrame ?? true)) return;
            final code = response.statusCode ?? 0;
            if (code == 401 || code == 403) {
              unawaited(_healCookies(launchUri));
            } else if (code >= 500) {
              setState(() {
                _loading = false;
                _failed = true;
              });
            }
          },
        ),
        if (popupWindowId != null)
          _buildPopupWindow(context, l10n, popupWindowId),
        if (_failed)
          ColoredBox(
            color: colors.backdrop,
            child: EmptyState(
              title: l10n.browserFailed,
              body: l10n.browserFailedBody,
              action: FilledButton(onPressed: _reload, child: Text(l10n.retry)),
            ),
          ),
      ],
    );
  }

  /// The in-app window a page opened, drawn over the Harness page so the page
  /// (and DSH's "waiting for sign in" state) survives the round trip.
  Widget _buildPopupWindow(
    BuildContext context,
    AppLocalizations l10n,
    int windowId,
  ) {
    final colors = DshColors.of(context);
    return Positioned.fill(
      child: Material(
        color: colors.backdrop,
        child: Column(
          children: [
            // The page below the app's own bar: its safe-area top inset is
            // already consumed, so the window bar must not add it again.
            MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: TopBar(
                leading: IconButton(
                  onPressed: _closePopup,
                  tooltip: l10n.close,
                  icon: const Icon(Icons.close_rounded, size: 22),
                ),
                title: l10n.browserWindow,
                showBorder: true,
              ),
            ),
            if (_popupLoading)
              SizedBox(
                height: 1.5,
                child: LinearProgressIndicator(
                  minHeight: 1.5,
                  backgroundColor: colors.hairline,
                  color: colors.accent,
                ),
              ),
            Expanded(
              child: InAppWebView(
                key: ValueKey('browser-window#$windowId'),
                windowId: windowId,
                initialSettings: _webViewSettings(),
                onCreateWindow: _onCreateWindow,
                onPermissionRequest: _onPermissionRequest,
                onCloseWindow: (controller) => _closePopupWindow(windowId),
                onLoadStart: (controller, url) {
                  _setPopupLoading(windowId, true);
                },
                onLoadStop: (controller, url) {
                  _setPopupLoading(windowId, false);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOffline(
    BuildContext context,
    AppModel model,
    AppLocalizations l10n,
    SessionStatus status,
  ) {
    if (status.phase == SessionPhase.connecting ||
        status.phase == SessionPhase.stopping) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2),
            const SizedBox(height: DshSpace.md),
            Text(
              statusWord(l10n, status.phase),
              style: DshType.sans(
                size: 13,
                color: DshColors.of(context).inkMuted,
              ),
            ),
          ],
        ),
      );
    }
    if (status.phase == SessionPhase.failed) {
      final setup = status.failure == SessionFailure.localNotInstalled;
      final hint = setup
          ? l10n.localNotInstalledNote
          : widget.assistant.kind == AssistantKind.direct
          ? l10n.directServerHelp
          : null;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(DshSpace.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.failureTitle,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: DshSpace.md),
                FailureNote(status: status, hint: hint),
                const SizedBox(height: DshSpace.lg),
                FilledButton(
                  onPressed: setup
                      ? () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (context) =>
                                LocalSetupScreen(assistant: widget.assistant),
                          ),
                        )
                      : () => model.retry(),
                  child: Text(setup ? l10n.localSetup : l10n.retry),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return EmptyState(
      title: l10n.statusIdle,
      body: l10n.browserDisconnected,
      action: FilledButton(
        onPressed: () => model.connect(widget.assistant),
        child: Text(l10n.connect),
      ),
    );
  }
}

final class _BrowserBar extends StatelessWidget {
  const _BrowserBar({
    required this.assistant,
    required this.status,
    required this.live,
    required this.local,
    required this.onBack,
    this.onRefresh,
    this.onOpenExternal,
    this.onCopyAddress,
    this.onDisconnect,
  });

  final DshAssistant assistant;
  final SessionStatus status;
  final bool live;
  final bool local;
  final VoidCallback onBack;
  final VoidCallback? onRefresh;
  final VoidCallback? onOpenExternal;
  final VoidCallback? onCopyAddress;
  final VoidCallback? onDisconnect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final online = live && status.isOnline;
    final traceState = traceStateOf(status.phase, status.path);
    final items = <PopupMenuEntry<String>>[
      if (onRefresh != null)
        menuItem(
          context,
          value: 'refresh',
          icon: Icons.refresh_rounded,
          label: l10n.browserRefresh,
        ),
      if (onOpenExternal != null)
        menuItem(
          context,
          value: 'external',
          icon: Icons.open_in_browser_rounded,
          label: l10n.browserOpenExternal,
        ),
      if (onCopyAddress != null)
        menuItem(
          context,
          value: 'copy',
          icon: Icons.link_rounded,
          label: l10n.browserCopyUrl,
        ),
      if (onDisconnect != null)
        menuItem(
          context,
          value: 'disconnect',
          icon: Icons.link_off_rounded,
          label: l10n.disconnect,
          destructive: true,
        ),
    ];
    return TopBar(
      leading: IconButton(
        onPressed: onBack,
        tooltip: l10n.close,
        icon: const Icon(Icons.close_rounded, size: 22),
      ),
      title: assistant.label,
      // A local Harness has no measured path: its subtitle names the
      // environment instead of a loopback latency.
      subtitle: live
          ? local
                ? localPathCaption(l10n, status.phase)
                : pathCaption(l10n, status.phase, status.path)
          : l10n.statusIdle,
      showBorder: true,
      actions: [
        if (online)
          Padding(
            padding: const EdgeInsets.only(right: DshSpace.xxs),
            child: LiveDot(color: traceColor(traceState, colors), size: 6),
          ),
        if (items.isNotEmpty)
          MoreMenu(
            items: items,
            onSelected: (value) {
              switch (value) {
                case 'refresh':
                  onRefresh?.call();
                case 'external':
                  onOpenExternal?.call();
                case 'copy':
                  onCopyAddress?.call();
                case 'disconnect':
                  onDisconnect?.call();
              }
            },
          )
        else
          const SizedBox(width: DshSpace.md),
      ],
    );
  }
}

final class _ExternalPane extends StatelessWidget {
  const _ExternalPane({
    required this.l10n,
    required this.uri,
    required this.onOpen,
    required this.onCopy,
  });

  final AppLocalizations l10n;
  final Uri uri;
  final VoidCallback onOpen;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(DshSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                WaitingTrace(width: 128),
                const SizedBox(width: DshSpace.sm),
                WhaleMark(size: 24, color: colors.inkMuted),
              ],
            ),
            const SizedBox(height: DshSpace.xl),
            Text(
              l10n.externalTitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: DshSpace.xs),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Text(
                l10n.externalBody,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: DshSpace.lg),
            Panel(
              padding: const EdgeInsets.symmetric(
                horizontal: DshSpace.md,
                vertical: DshSpace.xxs,
              ),
              borderRadius: DshRadius.control,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${uri.host}:${uri.port}',
                    style: DshType.mono(size: 13, color: colors.ink),
                  ),
                  const SizedBox(width: DshSpace.xxs),
                  CopyIconButton(
                    text: uri.toString(),
                    copiedMessage: l10n.addressCopied,
                    tooltip: l10n.browserCopyUrl,
                  ),
                ],
              ),
            ),
            const SizedBox(height: DshSpace.lg),
            FilledButton.icon(
              onPressed: onOpen,
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(l10n.browserOpenExternal),
            ),
            const SizedBox(height: DshSpace.xs),
            TextButton(onPressed: onCopy, child: Text(l10n.browserCopyUrl)),
          ],
        ),
      ),
    );
  }
}
