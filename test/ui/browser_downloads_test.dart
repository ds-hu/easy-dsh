// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/l10n/generated/app_localizations.dart';
import 'package:easy_dsh/src/downloads/download_sink.dart';
import 'package:easy_dsh/src/ui/browser/browser_gestures.dart';
import 'package:easy_dsh/src/ui/browser/browser_scripts.dart';
import 'package:easy_dsh/src/ui/browser/download_texts.dart';
import 'package:easy_dsh/src/ui/browser/harness_download_script.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the injected download script', () {
    final script = harnessDownloadUserScripts.single;

    test('is one document-end script in its own group', () {
      expect(harnessDownloadUserScripts, hasLength(1));
      expect(script.source, harnessDownloadScriptSource());
      expect(script.groupName, harnessDownloadScriptGroup);
      expect(script.injectionTime, UserScriptInjectionTime.AT_DOCUMENT_END);
      expect(
        script.forMainFrameOnly,
        isFalse,
        reason: 'a download inside a frame is the same user action',
      );
    });

    test('takes over both the click and the detached-anchor click', () {
      expect(script.source, contains("closest('a[download]')"));
      expect(
        script.source,
        contains('HTMLAnchorElement.prototype.click'),
        reason: 'DSH clicks a detached anchor for its Session export',
      );
    });

    test('handles only bytes it can read with the page credentials', () {
      expect(script.source, contains("url.protocol === 'blob:'"));
      expect(script.source, contains("url.protocol === 'data:'"));
      expect(
        script.source,
        contains('url.origin === location.origin'),
        reason: 'a cross-origin URL cannot be fetched with the page cookies',
      );
    });

    test('posts to the handler the app registers', () {
      expect(
        script.source,
        contains("var HANDLER = '$harnessDownloadHandlerName'"),
      );
      expect(script.source, contains(harnessDownloadReadyHookName));
      expect(script.source, contains("credentials: 'include'"));
    });

    test('does nothing outside the app WebView', () {
      expect(
        script.source,
        contains("typeof BRIDGE.callHandler !== 'function'"),
        reason: 'a page without the app bridge keeps its own behaviour',
      );
    });
  });

  test('the Harness page receives each script exactly once', () {
    expect(browserUserScripts, hasLength(2));
    expect(browserUserScripts.map((script) => script.groupName).toSet(), {
      browserGestureScriptGroup,
      harnessDownloadScriptGroup,
    });
    expect(
      browserUserScripts.map((script) => script.source).toSet(),
      hasLength(2),
      reason: 'a duplicated source would install every listener twice',
    );
  });

  group('the saved download message', () {
    final zh = lookupAppLocalizations(const Locale('zh'));

    test('names the shared Downloads folder', () {
      final text = downloadSavedText(
        zh,
        const SavedDownload(name: '报表.pdf', place: DownloadPlace.downloads),
      );
      expect(text, contains('报表.pdf'));
      expect(text, contains('下载'));
    });

    test('points at the Files app on iOS', () {
      final text = downloadSavedText(
        zh,
        const SavedDownload(name: '报表.pdf', place: DownloadPlace.appDocuments),
      );
      expect(text, contains('文件'));
      expect(text, contains('Easy DSH'));
    });

    test('warns that app storage disappears with the app', () {
      final text = downloadSavedText(
        zh,
        const SavedDownload(name: '报表.pdf', place: DownloadPlace.appStorage),
      );
      expect(text, contains('应用专属存储'));
      expect(text, contains('卸载'));
    });

    test('a failure names the file', () {
      expect(downloadFailedText(zh, '报表.pdf'), contains('报表.pdf'));
    });
  });
}
