// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:libtailcat/libtailcat.dart';

/// A stand-in for the DeepSeek Harness tailcat door, served on a
/// [TailcatServer] socket exactly the way the real door serves on its
/// listening endpoint:
///
/// * `GET /` without the session cookie answers `303` and sets it, the way a
///   browser's first visit is traded for the Harness cookie;
/// * `GET /` with the cookie answers the page a WebView would show;
/// * `GET /api/facts` answers JSON, to prove the cookie rides along;
/// * `GET /ws` upgrades, to prove the splice leaves WebSocket bytes alone;
/// * `GET /popup` answers the page a window opened from the root page lands on,
///   when the test asks for one;
/// * `GET /` with [gestures] answers a page that mimics just enough of the DSH
///   web client's sidebar DOM (the data attributes the app's injected swipe
///   script clicks) and reports every script-driven step to [gestureReports];
/// * `GET /` with [downloads] answers a page that waits for the app's
///   injected download script and then triggers a blob anchor, a detached
///   same-origin anchor and a clicked link; `/download/export.txt` and
///   `/download/link.txt` are the bodies the last two save.
///
/// The real door forwards bytes to the Harness web listener; here the handler
/// answers directly, which is the same contract from the client's side.
final class FakeDoor {
  FakeDoor._(
    this._http, {
    required this.openWindow,
    required this.gestures,
    required this.downloads,
  });

  /// Starts a door on [server]'s virtual port 13080.
  ///
  /// With [openWindow], the authenticated root page opens a window and moves it
  /// to `/popup` after a moment, the way the Harness account sign-in opens its
  /// authorization tab; the embedded-WebView e2e uses it to prove the page
  /// keeps its own document while the window is shown.
  ///
  /// With [gestures], the authenticated root page is the swipe-gesture
  /// fixture described in [gestureReports]; existing tests keep the plain
  /// page.
  ///
  /// With [downloads], the authenticated root page drives the app's injected
  /// download script as soon as it is installed.
  static Future<FakeDoor> start(
    TailcatServer server, {
    bool openWindow = false,
    bool gestures = false,
    bool downloads = false,
  }) async {
    final listener = await server.listen(port: 13080);
    final http = HttpServer.listenOn(listener);
    final door = FakeDoor._(
      http,
      openWindow: openWindow,
      gestures: gestures,
      downloads: downloads,
    );
    http.listen(door._handle);
    return door;
  }

  /// The cookie name the door mints, in the spirit of the Harness session.
  static const String cookieName = 'dsh_smoke';

  /// The value every minted cookie carries.
  static const String cookieValue = 'minted-by-the-door';

  /// The page title the door returns, which the tests look for.
  static const String pageTitle = 'Easy DSH E2E';

  /// The title of the page a window the root page opened lands on.
  static const String popupPageTitle = 'Easy DSH E2E window';

  final HttpServer _http;

  /// Whether the root page opens a window on load.
  final bool openWindow;

  /// Whether the root page is the swipe-gesture fixture.
  final bool gestures;

  /// Whether the root page is the download fixture.
  final bool downloads;

  /// The steps the gesture fixture's driver reported, in page order.
  ///
  /// The driver waits for the app's injected `window.__easyDshSwipe` hook,
  /// calls it the way a touch swipe would, and records each answer together
  /// with the sidebar state it produced. It then replays swipes through
  /// `window.__easyDshSwipeFrom` from viewport points across the page —
  /// including the old edge strip — so the test proves both the full-screen
  /// path and that a swipe starting at the edge still works. This is how the
  /// integration test reads the result: it cannot reach the page's JavaScript
  /// directly.
  final List<String> gestureReports = [];

  /// Requests handled since the door started.
  int requests = 0;

  /// The blob download's contents, for the e2e's assertion.
  static const String _downloadBlobName = 'easy-dsh-blob.txt';
  static const String _downloadExportName = 'easy-dsh-export.txt';
  static const String _downloadLinkName = 'easy-dsh-link.txt';
  static const String _downloadBlobBody = 'easy dsh blob download\n';
  static const String _downloadExportBody = 'easy dsh export download\n';
  static const String _downloadLinkBody = 'easy dsh link download\n';

  Future<void> _handle(HttpRequest request) async {
    requests++;
    final cookies = request.cookies
        .where((cookie) => cookie.name == cookieName)
        .toList();
    final authenticated = cookies.isNotEmpty;
    switch (request.uri.path) {
      case '/':
        if (!authenticated) {
          request.response.statusCode = HttpStatus.seeOther;
          request.response.headers.set(HttpHeaders.locationHeader, '/');
          request.response.cookies
            ..clear()
            ..add(
              Cookie(cookieName, cookieValue)
                ..path = '/'
                ..httpOnly = true,
            );
          await request.response.close();
          return;
        }
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          downloads
              ? _downloadPage()
              : gestures
              ? _gesturePage()
              : _harnessPage(),
        );
        await request.response.close();
      case '/download/export.txt':
        // The body the download fixture's detached anchor saves; the app's
        // script fetches it with the page's cookies, like the DSH Session
        // export route.
        request.response.headers.contentType = ContentType.text;
        request.response.write(_downloadExportBody);
        await request.response.close();
      case '/download/link.txt':
        // The body the fixture's dispatched click saves, the way a link the
        // user taps would.
        request.response.headers.contentType = ContentType.text;
        request.response.write(_downloadLinkBody);
        await request.response.close();
      case '/popup':
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          '<!doctype html><html><head><title>$popupPageTitle</title></head>'
          '<body><h1>$popupPageTitle</h1></body></html>',
        );
        await request.response.close();
      case '/gesture/report':
        final step = request.uri.queryParameters['step'];
        if (step != null) gestureReports.add(step);
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
      case '/api/facts':
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({'ok': authenticated, 'server': 'e2e'}),
        );
        await request.response.close();
      case '/ws':
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen(socket.add, onDone: socket.close);
      default:
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
    }
  }

  /// The plain page the door has always answered: a title and maybe a window.
  String _harnessPage() {
    final windowScript = openWindow
        ? '<script>'
              'window.open(location.origin + "/popup", "_blank");'
              '</script>'
        : '';
    return '<!doctype html><html><head><title>$pageTitle</title></head>'
        '<body><h1>$pageTitle</h1>$windowScript</body></html>';
  }

  /// The download fixture.
  ///
  /// The body waits for the app's injected download script, then triggers
  /// the three downloads the app has to handle: an attached blob anchor with
  /// a `download` name clicked from script (the file menu), a detached
  /// same-origin anchor clicked from script (the Session export), and a
  /// same-origin link dispatched as a real bubbling click (a page link). The
  /// three saved files are what the e2e looks for.
  String _downloadPage() =>
      '''
<!doctype html><html><head><title>$pageTitle</title></head><body>
<h1>$pageTitle</h1>
<script>
(function () {
  var waited = 0;
  function go() {
    if (window.__easyDshDownloadReady !== true) {
      waited += 50;
      if (waited < 15000) {
        setTimeout(go, 50);
      }
      return;
    }
    var blob = new Blob([${jsonEncode(_downloadBlobBody)}], {type: 'text/plain'});
    var attached = document.createElement('a');
    attached.href = URL.createObjectURL(blob);
    attached.download = '$_downloadBlobName';
    document.body.append(attached);
    attached.click();
    attached.remove();
    setTimeout(function () {
      var detached = document.createElement('a');
      detached.href = '/download/export.txt';
      detached.download = '$_downloadExportName';
      detached.click();
    }, 250);
    setTimeout(function () {
      var link = document.createElement('a');
      link.href = '/download/link.txt';
      link.download = '$_downloadLinkName';
      document.body.append(link);
      link.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true}));
      link.remove();
    }, 500);
  }
  go();
})();
</script></body></html>
''';

  /// The swipe-gesture fixture.
  ///
  /// The body mimics the subset of the DSH web client's DOM the app's injected
  /// swipe script selects: the frame's sidebar state attributes, the phone-width
  /// left drawer (which DSH renders as a modal dialog covering the page), the
  /// right sidebar's fullscreen panel and its expand/collapse controls, and one
  /// hidden Session whose mounted right sidebar must never be touched. The
  /// inline driver waits for `window.__easyDshSwipe`, calls it the way a touch
  /// swipe would, and replays swipes from coordinates the app's hook hit-tests.
  /// Every step is reported with the sidebar state it produced to
  /// [gestureReports]. The middle calls open and close the two sidebars; the
  /// replay steps prove a swipe that starts on the open drawer still closes it,
  /// a rightward swipe closes the covering right panel instead of opening the
  /// left sidebar, and a page modal dialog keeps its own touch. The last steps
  /// switch to a wide layout, where the docked (push) right panel closes only
  /// when the swipe starts on the panel and the same swipe beside it still
  /// opens the left sidebar; the two direct calls before that drop the drawer
  /// attribute, where an open left sidebar must be left alone instead of
  /// collapsed.
  String _gesturePage() =>
      '''
<!doctype html><html><head><title>$pageTitle</title>
<style>
  html, body { margin: 0; height: 100%; }
  #left-panel, #right-panel, #page-modal {
    position: fixed; inset: 0; background: #fff;
  }
  #left-panel { z-index: 3; }
  #right-panel { z-index: 2; background: #eee; }
  #right-panel[data-sidebar-right-panel="push"] { left: 50%; }
  #page-modal { z-index: 4; }
  #left-panel[hidden], #right-panel[hidden], #page-modal[hidden] {
    display: none;
  }
</style></head><body>
<h1>$pageTitle</h1>
<div id="frame" data-sidebar-drawer data-sidebar-collapsed>
  <button id="left-opener" type="button" data-sidebar-opener>open</button>
  <div id="left-panel" role="dialog" aria-modal="true" hidden>
    <button id="left-toggle" type="button" data-sidebar-toggle>toggle</button>
  </div>
  <div id="right-ghost" data-sidebar-right-session="ghost" hidden>
    <div id="right-ghost-panel" data-sidebar-right-session="ghost"
        data-sidebar-right-open>
      <button id="right-ghost-toggle" type="button"
          data-sidebar-right-toggle>ghost</button>
    </div>
  </div>
  <div id="right-session" data-sidebar-right-session="e2e">
    <div id="right-panel" data-sidebar-right-session="e2e"
        data-sidebar-right-panel="fullscreen" hidden>
      <button id="right-toggle" type="button"
          data-sidebar-right-toggle>collapse</button>
    </div>
  </div>
  <button id="right-expand" type="button" data-sidebar-right-expand>expand</button>
  <div id="page-modal" role="dialog" aria-modal="true" hidden>page modal</div>
</div>
<script>
(function () {
  var frame = document.getElementById('frame');
  var leftPanel = document.getElementById('left-panel');
  var rightPanel = document.getElementById('right-panel');
  var ghostPanel = document.getElementById('right-ghost-panel');
  var pageModal = document.getElementById('page-modal');
  var queue = [];
  var busy = false;

  function drain() {
    if (busy || queue.length === 0) {
      return;
    }
    busy = true;
    var request = new XMLHttpRequest();
    request.open(
      'GET', '/gesture/report?step=' + encodeURIComponent(queue.shift()), true);
    request.onloadend = function () {
      busy = false;
      drain();
    };
    request.send();
  }

  function report(step) {
    queue.push(step);
    drain();
  }

  function snapshot() {
    var left = frame.hasAttribute('data-sidebar-collapsed') ? 'closed' : 'open';
    var right = rightPanel.hasAttribute('data-sidebar-right-open')
      ? 'open' : 'closed';
    var ghost = ghostPanel.hasAttribute('data-sidebar-right-open')
      ? 'open' : 'closed';
    return 'left=' + left + ',right=' + right + ',ghost=' + ghost;
  }

  // Viewport-relative start points, so a replay does not depend on the CI
  // window's width.
  function xAt(fraction) {
    return Math.floor(window.innerWidth * fraction);
  }

  // DSH marks the open left drawer as the page's modal dialog, and the right
  // panel only covers the page while it is open. Hide the closed overlays so a
  // coordinate replay hit-tests what a finger would touch.
  function sync() {
    var drawerOpen = frame.hasAttribute('data-sidebar-drawer')
      && !frame.hasAttribute('data-sidebar-collapsed');
    leftPanel.hidden = !drawerOpen;
    if (drawerOpen) {
      leftPanel.setAttribute('aria-modal', 'true');
    } else {
      leftPanel.removeAttribute('aria-modal');
    }
    rightPanel.hidden = !rightPanel.hasAttribute('data-sidebar-right-open');
  }

  document.getElementById('left-opener').addEventListener('click', function () {
    frame.removeAttribute('data-sidebar-collapsed');
    sync();
  });
  document.getElementById('left-toggle').addEventListener('click', function () {
    if (frame.hasAttribute('data-sidebar-collapsed')) {
      frame.removeAttribute('data-sidebar-collapsed');
    } else {
      frame.setAttribute('data-sidebar-collapsed', '');
    }
    sync();
  });
  document.getElementById('right-expand').addEventListener('click', function () {
    rightPanel.setAttribute('data-sidebar-right-open', '');
    sync();
  });
  document.getElementById('right-toggle').addEventListener('click', function () {
    rightPanel.removeAttribute('data-sidebar-right-open');
    sync();
  });
  document.getElementById('right-ghost-toggle').addEventListener(
    'click', function () {
      ghostPanel.removeAttribute('data-sidebar-right-open');
    });

  sync();

  var waited = 0;
  function drive() {
    if (typeof window.__easyDshSwipe !== 'function') {
      waited += 50;
      if (waited > 15000) {
        report('hook-missing');
        return;
      }
      setTimeout(drive, 50);
      return;
    }
    try {
      report('installed');
      report(window.__easyDshSwipe('left') + '|' + snapshot());
      report(window.__easyDshSwipe('right') + '|' + snapshot());
      report(window.__easyDshSwipe('right') + '|' + snapshot());
      report(window.__easyDshSwipe('left') + '|' + snapshot());
      // A wide layout docks the sidebar open: the gesture opens a collapsed one
      // and ignores an open one instead of collapsing it.
      frame.removeAttribute('data-sidebar-drawer');
      sync();
      report(window.__easyDshSwipe('left') + '|' + snapshot());
      report(window.__easyDshSwipe('left') + '|' + snapshot());
      frame.setAttribute('data-sidebar-drawer', '');
      sync();
      // The open drawer is itself a dialog; the close swipe still starts on
      // its surface (the old dialog rule only let the strip beside it work).
      report(
        window.__easyDshSwipeFrom(120, 300, 240, 300, 80) + '|' + snapshot());
      // A leftward swipe opens the fullscreen right panel, which covers the
      // page; a rightward swipe then closes it instead of opening the left
      // sidebar underneath it.
      report(
        window.__easyDshSwipeFrom(300, 400, 180, 400, 80) + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(300, 400, 420, 400, 80) + '|' + snapshot());
      // Too short, too vertical and too slow stay with the page.
      report(
        window.__easyDshSwipeFrom(120, 300, 140, 300, 80) + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(120, 300, 180, 420, 80) + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(300, 400, 180, 400, 1200) + '|' + snapshot());
      // A page modal dialog keeps its own touch.
      pageModal.hidden = false;
      report(
        window.__easyDshSwipeFrom(120, 300, 240, 300, 80) + '|' + snapshot());
      pageModal.hidden = true;
      // The old edge strip still works: the gesture is not an edge gesture any
      // more, but a swipe that happens to start there must not regress.
      report(
        window.__easyDshSwipeFrom(8, 300, 200, 300, 80) + '|' + snapshot());
      // On a wide layout the right panel is docked (push) instead of covering
      // the page. A swipe beside it still opens the left sidebar, while a
      // swipe that starts on the panel itself closes it, even pointing right.
      report(window.__easyDshSwipe('left') + '|' + snapshot());
      frame.removeAttribute('data-sidebar-drawer');
      rightPanel.setAttribute('data-sidebar-right-panel', 'push');
      sync();
      report(
        window.__easyDshSwipeFrom(xAt(0.2), 300, xAt(0.2) - 120, 300, 80)
          + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(xAt(0.2), 300, xAt(0.2) + 120, 300, 80)
          + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(xAt(0.8), 300, xAt(0.8) + 120, 300, 80)
          + '|' + snapshot());
    } catch (error) {
      report('driver-error:' + error);
    }
  }
  drive();
})();
</script>
</body></html>
''';

  /// Stops listening and drops open sockets.
  Future<void> close() => _http.close(force: true);
}
