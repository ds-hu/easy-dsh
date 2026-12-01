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
///   script clicks) and reports every script-driven step to [gestureReports].
///
/// The real door forwards bytes to the Harness web listener; here the handler
/// answers directly, which is the same contract from the client's side.
final class FakeDoor {
  FakeDoor._(this._http, {required this.openWindow, required this.gestures});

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
  static Future<FakeDoor> start(
    TailcatServer server, {
    bool openWindow = false,
    bool gestures = false,
  }) async {
    final listener = await server.listen(port: 13080);
    final http = HttpServer.listenOn(listener);
    final door = FakeDoor._(http, openWindow: openWindow, gestures: gestures);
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

  /// The steps the gesture fixture's driver reported, in page order.
  ///
  /// The driver waits for the app's injected `window.__easyDshSwipe` hook,
  /// calls it the way a touch swipe would, and records each answer together
  /// with the sidebar state it produced. It then replays swipes through
  /// `window.__easyDshSwipeFrom` from viewport points nowhere near an edge, so
  /// the test also proves the full-screen path. This is how the integration
  /// test reads the result: it cannot reach the page's JavaScript directly.
  final List<String> gestureReports = [];

  /// Requests handled since the door started.
  int requests = 0;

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
        request.response.write(gestures ? _gesturePage() : _harnessPage());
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

  /// The swipe-gesture fixture.
  ///
  /// The body mimics the subset of the DSH web client's DOM the app's injected
  /// swipe script selects: the frame's sidebar state attributes, the left
  /// sidebar's toggle and drawer opener, the right sidebar's expand and collapse
  /// controls, and one hidden Session whose mounted right sidebar must never be
  /// touched. The inline driver waits for `window.__easyDshSwipe`, calls it the
  /// way a touch swipe would, and reports each answer with the state it produced
  /// to [gestureReports]. The middle calls open and close the two sidebars; the
  /// last two drop the drawer attribute, where an open left sidebar must be left
  /// alone instead of collapsed.
  String _gesturePage() =>
      '''
<!doctype html><html><head><title>$pageTitle</title></head><body>
<h1>$pageTitle</h1>
<div id="frame" data-sidebar-drawer data-sidebar-collapsed>
  <button id="left-opener" type="button" data-sidebar-opener>open</button>
  <div id="left-panel">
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
    <div id="right-panel" data-sidebar-right-session="e2e">
      <button id="right-toggle" type="button"
          data-sidebar-right-toggle>collapse</button>
    </div>
  </div>
  <button id="right-expand" type="button" data-sidebar-right-expand>expand</button>
</div>
<script>
(function () {
  var frame = document.getElementById('frame');
  var rightPanel = document.getElementById('right-panel');
  var ghostPanel = document.getElementById('right-ghost-panel');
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

  document.getElementById('left-opener').addEventListener('click', function () {
    frame.removeAttribute('data-sidebar-collapsed');
  });
  document.getElementById('left-toggle').addEventListener('click', function () {
    if (frame.hasAttribute('data-sidebar-collapsed')) {
      frame.removeAttribute('data-sidebar-collapsed');
    } else {
      frame.setAttribute('data-sidebar-collapsed', '');
    }
  });
  document.getElementById('right-expand').addEventListener('click', function () {
    rightPanel.setAttribute('data-sidebar-right-open', '');
  });
  document.getElementById('right-toggle').addEventListener('click', function () {
    rightPanel.removeAttribute('data-sidebar-right-open');
  });
  document.getElementById('right-ghost-toggle').addEventListener(
    'click', function () {
      ghostPanel.removeAttribute('data-sidebar-right-open');
    });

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
      report(window.__easyDshSwipe('left') + '|' + snapshot());
      report(window.__easyDshSwipe('left') + '|' + snapshot());
      // Whole-screen swipes, replayed from the middle of the viewport: a
      // drawer that covers the page closes on either direction, then a
      // leftward swipe opens the right sidebar. The last three are too short,
      // too vertical and too slow, so they stay with the page.
      frame.setAttribute('data-sidebar-drawer', '');
      report(
        window.__easyDshSwipeFrom(120, 300, 240, 300, 80) + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(300, 400, 180, 400, 80) + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(120, 300, 140, 300, 80) + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(120, 300, 180, 420, 80) + '|' + snapshot());
      report(
        window.__easyDshSwipeFrom(300, 400, 180, 400, 1200) + '|' + snapshot());
      // The old edge strip still works: the gesture is not an edge gesture any
      // more, but a swipe that happens to start there must not regress.
      report(
        window.__easyDshSwipeFrom(8, 300, 200, 300, 80) + '|' + snapshot());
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
