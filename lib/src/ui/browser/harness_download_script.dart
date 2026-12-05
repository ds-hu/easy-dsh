// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// Saves files the Harness page downloads.
///
/// The DSH web client builds a `Blob`, points an `<a download>` at it, and
/// clicks the anchor; the browser's own download machinery is what would save
/// it, and a WebView has none. This module injects one user script that takes
/// those clicks over: it reads the blob (or the same-origin URL) with `fetch`
/// and posts the bytes to [harnessDownloadHandlerName] in chunks, where
/// `lib/src/downloads/harness_downloads.dart` writes them to a temporary file
/// and hands the finished file to the platform's Downloads folder. DSH itself
/// is not changed, and its own "download started" message is left as it is.
library;

import 'dart:collection';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The JavaScript handler the page's script posts transfer messages to.
///
/// `BrowserScreen` registers it on the main Harness WebView, backed by
/// `HarnessDownloadController.handle`.
const String harnessDownloadHandlerName = 'easyDshDownload';

/// The `window` flag the script sets once its listeners are installed.
///
/// The WebView e2e's fixture waits for it before clicking a download; without
/// it the page could start a download before the document-end script ran.
const String harnessDownloadReadyHookName = '__easyDshDownloadReady';

/// The user-script group the download script belongs to.
///
/// A group name lets a future cleanup remove exactly this injection.
const String harnessDownloadScriptGroup = 'easy_dsh_downloads';

/// The one user script the main Harness WebView receives for downloads.
final UnmodifiableListView<UserScript> harnessDownloadUserScripts =
    UnmodifiableListView([
      UserScript(
        groupName: harnessDownloadScriptGroup,
        source: harnessDownloadScriptSource(),
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
        // A download link inside a frame of the Harness is the same user
        // action; the handler lives on the page's controller, which frames
        // reach through the same bridge.
        forMainFrameOnly: false,
      ),
    ]);

/// Builds the JavaScript source of the download script.
///
/// The script installs itself once per document. It takes over two paths:
/// a real click on an `<a download>` (the page's own links) and
/// `HTMLAnchorElement.prototype.click`, because the DSH client clicks a
/// detached anchor for its Session export, which never reaches a document
/// listener. Only blob, data and same-origin HTTP(S) URLs are handled: a
/// cross-origin download cannot be read with the page's credentials and is
/// left to the platform.
///
/// The bytes travel as base64 chunks, because the plugin's handler arguments
/// are JSON. The script awaits each chunk, so a slow disk pushes back on the
/// page instead of piling the whole file into the channel.
String harnessDownloadScriptSource() =>
    '''
(function () {
  'use strict';

  // The document keeps one instance: the platform re-injects the script after
  // a reload, and a second copy would handle every click twice.
  if (window.$harnessDownloadReadyHookName === true) {
    return;
  }
  var BRIDGE = window.flutter_inappwebview;
  if (BRIDGE === null || BRIDGE === undefined ||
      typeof BRIDGE.callHandler !== 'function') {
    // Outside the app's WebView there is no handler to post to; leave the
    // page's own download behaviour untouched.
    return;
  }

  var HANDLER = '$harnessDownloadHandlerName';
  // Raw bytes per handler call. The base64 form is about a third larger; the
  // size keeps one message small enough for a phone without turning a large
  // file into thousands of round trips.
  var CHUNK = 256 * 1024;
  var sequence = 0;

  function call(payload) {
    return BRIDGE.callHandler(HANDLER, JSON.stringify(payload)).then(
      function (answer) {
        if (answer !== null && answer !== undefined && answer.ok === false) {
          throw new Error('download bridge refused ' + payload.t);
        }
        return answer;
      });
  }

  function encode(bytes) {
    var binary = '';
    var step = 0x8000;
    for (var index = 0; index < bytes.length; index += step) {
      binary += String.fromCharCode.apply(
        null, bytes.subarray(index, index + step));
    }
    return btoa(binary);
  }

  function nameFromUrl(href) {
    try {
      var url = new URL(href, document.baseURI);
      var segments = url.pathname.split('/');
      var last = segments[segments.length - 1] || '';
      return decodeURIComponent(last);
    } catch (error) {
      return '';
    }
  }

  function downloadName(anchor) {
    var declared = anchor.getAttribute('download');
    if (declared) {
      return declared;
    }
    return nameFromUrl(anchor.href);
  }

  function supported(href) {
    try {
      var url = new URL(href, document.baseURI);
      if (url.protocol === 'blob:' || url.protocol === 'data:') {
        return true;
      }
      if (url.protocol !== 'http:' && url.protocol !== 'https:') {
        return false;
      }
      return url.origin === location.origin;
    } catch (error) {
      return false;
    }
  }

  // Batches the reader's chunks up to CHUNK before one handler call, so a
  // stream that arrives in small pieces still travels efficiently.
  function sender(id) {
    var parts = [];
    var pending = 0;
    function flush() {
      if (pending === 0) {
        return Promise.resolve();
      }
      var merged = new Uint8Array(pending);
      var offset = 0;
      for (var index = 0; index < parts.length; index++) {
        merged.set(parts[index], offset);
        offset += parts[index].length;
      }
      parts = [];
      pending = 0;
      return call({t: 'chunk', id: id, data: encode(merged)});
    }
    return {
      add: function (bytes) {
        parts.push(bytes);
        pending += bytes.length;
        return pending >= CHUNK ? flush() : Promise.resolve();
      },
      end: flush,
    };
  }

  function transfer(anchor) {
    var href = anchor.href;
    var name = downloadName(anchor);
    var id = 'dl' + (++sequence) + '-' + Date.now();
    var started = false;
    var sent = null;
    // Start the read now: DSH revokes a blob URL when the next download
    // starts, and this click is the only moment the URL is certain to live.
    // The early catch keeps a fetch that fails before `begin` from becoming an
    // unhandled rejection; the chain below reports it.
    var response = fetch(href, {
      credentials: 'include',
      referrerPolicy: 'no-referrer',
    });
    response.catch(function () {});
    call({t: 'begin', id: id, name: name}).then(function () {
      started = true;
      return response;
    }).then(function (reply) {
      if (!reply.ok) {
        throw new Error('HTTP ' + reply.status);
      }
      var type = (reply.headers.get('content-type') || '').split(';')[0];
      return call({t: 'meta', id: id, type: type}).then(function () {
        return reply;
      });
    }).then(function (reply) {
      sent = sender(id);
      var body = reply.body;
      if (body === null || body === undefined ||
          typeof body.getReader !== 'function') {
        return reply.arrayBuffer().then(function (buffer) {
          return sent.add(new Uint8Array(buffer)).then(sent.end);
        });
      }
      var reader = body.getReader();
      function pump() {
        return reader.read().then(function (step) {
          if (step.done) {
            return sent.end();
          }
          return sent.add(step.value).then(pump);
        });
      }
      return pump();
    }).then(function () {
      return call({t: 'end', id: id});
    }).catch(function (error) {
      if (started) {
        call({t: 'fail', id: id}).catch(function () {});
      }
      if (window.console && typeof window.console.error === 'function') {
        window.console.error('Easy DSH download failed', error);
      }
    });
  }

  // A real click, including one the page forwards from its own handler. The
  // capture phase runs before the page's own listeners, so the download is
  // ours before anything else can navigate.
  document.addEventListener('click', function (event) {
    var target = event.target;
    if (target === null || target === undefined ||
        typeof target.closest !== 'function') {
      return;
    }
    var anchor = target.closest('a[download]');
    if (anchor === null || !supported(anchor.href)) {
      return;
    }
    event.preventDefault();
    event.stopImmediatePropagation();
    transfer(anchor);
  }, true);

  // DSH's Session export creates its anchor, clicks it and drops it without
  // ever putting it in the document, so no click event reaches a listener.
  // The prototype hook is the one place that sees that click; every anchor
  // without a download attribute keeps the platform's own behaviour.
  var nativeClick = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (this.getAttribute('download') !== null && supported(this.href)) {
      transfer(this);
      return;
    }
    return nativeClick.apply(this, arguments);
  };

  // The e2e fixture waits for this before clicking; it also proves the
  // listeners above are installed.
  Object.defineProperty(window, '$harnessDownloadReadyHookName', {
    value: true,
    enumerable: false,
  });
})();
''';
