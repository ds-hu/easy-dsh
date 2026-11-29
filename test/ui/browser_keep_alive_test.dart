// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/ui/browser/browser_keep_alive.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final local = Uri.parse('http://127.0.0.1:39000');
  final localKey = browserPageKey('asst-1', local);

  test('the page key names the assistant and origin, never the token', () {
    expect(localKey, 'asst-1|http://127.0.0.1:39000');
    expect(
      browserPageKey('asst-1', Uri.parse('http://127.0.0.1:39000/?token=x')),
      localKey,
      reason: 'a new launch token for the same origin is the same page',
    );
    expect(browserPageKey('asst-2', local), isNot(localKey));
    expect(
      browserPageKey('asst-1', Uri.parse('http://127.0.0.1:39001')),
      isNot(localKey),
      reason: 'a restarted server on another port is another page',
    );
  });

  test('acquire reuses a live page for the same key', () {
    final disposed = <InAppWebViewKeepAlive>[];
    final pages = BrowserKeepAlives(
      dispose: (keepAlive) async {
        disposed.add(keepAlive);
      },
    );

    final first = pages.acquire(localKey);
    expect(pages.isLive(localKey), isTrue);
    expect(pages.liveCount, 1);
    expect(pages.acquire(localKey), same(first));
    expect(pages.liveCount, 1);
    expect(disposed, isEmpty);
  });

  test('a page for another origin is released first', () {
    final disposed = <InAppWebViewKeepAlive>[];
    final pages = BrowserKeepAlives(
      dispose: (keepAlive) async {
        disposed.add(keepAlive);
      },
    );
    final first = pages.acquire(localKey);

    final second = pages.acquire(
      browserPageKey('asst-1', Uri.parse('http://127.0.0.1:39001')),
    );

    expect(second, isNot(same(first)));
    expect(disposed, [first]);
    expect(pages.liveCount, 1);
    expect(pages.isLive(localKey), isFalse);
  });

  test('releaseAssistant drops only that assistant pages', () {
    final disposed = <InAppWebViewKeepAlive>[];
    final pages = BrowserKeepAlives(
      dispose: (keepAlive) async {
        disposed.add(keepAlive);
      },
    );
    final localPage = pages.acquire(localKey);
    // Keep a second assistant alive without the one-at-a-time acquire release.
    final remotePage = pages.acquire(
      browserPageKey('asst-2', Uri.parse('https://example.test')),
    );
    expect(pages.liveCount, 1, reason: 'only one Harness page is kept alive');

    pages.releaseAssistant('asst-2');
    expect(pages.liveCount, 0);
    expect(disposed, [localPage, remotePage]);

    pages.acquire(localKey);
    pages.releaseAll();
    expect(pages.liveCount, 0);
  });

  test('release only disposes a page that really exists', () {
    final disposed = <InAppWebViewKeepAlive>[];
    final pages = BrowserKeepAlives(
      dispose: (keepAlive) async {
        disposed.add(keepAlive);
      },
    );

    pages.release(localKey);
    pages.releaseAssistant('asst-1');

    expect(disposed, isEmpty);
  });
}
