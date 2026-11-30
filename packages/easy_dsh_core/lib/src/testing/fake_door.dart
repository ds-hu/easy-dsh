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
///   when the test asks for one.
///
/// The real door forwards bytes to the Harness web listener; here the handler
/// answers directly, which is the same contract from the client's side.
final class FakeDoor {
  FakeDoor._(this._http, {required this.openWindow});

  /// Starts a door on [server]'s virtual port 13080.
  ///
  /// With [openWindow], the authenticated root page opens a window and moves it
  /// to `/popup` after a moment, the way the Harness account sign-in opens its
  /// authorization tab; the embedded-WebView e2e uses it to prove the page
  /// keeps its own document while the window is shown.
  static Future<FakeDoor> start(
    TailcatServer server, {
    bool openWindow = false,
  }) async {
    final listener = await server.listen(port: 13080);
    final http = HttpServer.listenOn(listener);
    final door = FakeDoor._(http, openWindow: openWindow);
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
        final windowScript = openWindow
            ? '<script>'
                  'const w = window.open("about:blank", "_blank");'
                  // Resolve against the opener: a relative URL cannot be
                  // resolved from the new window's own about:blank document.
                  'if (w) setTimeout(() => w.location.replace('
                  'location.origin + "/popup"), 300);'
                  '</script>'
            : '';
        request.response.write(
          '<!doctype html><html><head><title>$pageTitle</title></head>'
          '<body><h1>$pageTitle</h1>$windowScript</body></html>',
        );
        await request.response.close();
      case '/popup':
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          '<!doctype html><html><head><title>$popupPageTitle</title></head>'
          '<body><h1>$popupPageTitle</h1></body></html>',
        );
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

  /// Stops listening and drops open sockets.
  Future<void> close() => _http.close(force: true);
}
