// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// Adds swipe gestures to the Harness inside the app's own WebView.
///
/// The DeepSeek Harness web client is a React app owned by DSH, so this module
/// does not change it: it injects one user script that watches touches in the
/// page and, after a qualifying horizontal swipe anywhere on the page, clicks
/// the client's own sidebar controls. The page keeps every native touch
/// behaviour; the script only adds a click after a completed swipe.
library;

import 'dart:collection';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The `window` hook the injected script installs.
///
/// `window.__easyDshSwipe('left')` and `window.__easyDshSwipe('right')` run the
/// same decision a real swipe runs, and return what they clicked:
/// `left:open`, `left:close`, `right:open`, `right:close`, or `ignored`. The
/// hook exists for integration tests: Flutter cannot synthesise platform touch
/// events inside the WebView, so the e2e page calls the hook the touch listener
/// would have called. It is defined non-enumerably, so page code that iterates
/// the page window's own keys never sees an app hook.
const String browserGestureHookName = '__easyDshSwipe';

/// The `window` hook that replays a swipe from its coordinates.
///
/// `window.__easyDshSwipeFrom(x1, y1, x2, y2[, durationMs])` runs the same
/// distance, direction, time and close-when-open decisions the touch listener
/// runs, without needing real touch events. It exists because the macOS CI
/// WebView exposes no touch events to a desktop page: the integration test
/// still proves that a swipe starting at an arbitrary point of the viewport
/// reaches the sidebar controls, not only one that starts on an edge.
const String browserGestureSwipeFromHookName = '__easyDshSwipeFrom';

/// The user-script group the gesture script belongs to.
///
/// A group name lets a future cleanup remove exactly this injection
/// (`removeUserScriptsByGroupName`) without touching the plugin's own scripts.
const String browserGestureScriptGroup = 'easy_dsh_swipe_gestures';

/// The shortest horizontal travel, in CSS pixels, that counts as a swipe.
///
/// Shorter movement is a tap with a little drift, and must stay a tap. There is
/// no edge requirement: the swipe may start anywhere the page does not own the
/// touch.
const int browserGestureMinDistancePx = 56;

/// How far horizontal travel must exceed vertical travel to count.
///
/// A mostly-vertical touch is the page scrolling under the finger.
const double browserGestureHorizontalRatio = 1.4;

/// The longest a qualifying swipe may take, in milliseconds.
///
/// A slow drag is a deliberate scroll or selection, not a sidebar swipe.
const int browserGestureMaxDurationMs = 700;

/// How many ancestors are inspected for a horizontally scrollable element.
///
/// The page owns a horizontal drag inside a scrolled region (a code block, a
/// wide table); the walk is bounded because it runs on every touch start.
const int _scrollAncestorLimit = 6;

/// The one user script the main Harness WebView receives.
///
/// One entry, not one per feature: a second copy of the same source would
/// install the same listeners twice. The in-app window a page opens is left
/// alone — it shows sign-in or an external page, not the Harness UI whose
/// sidebars the gesture drives.
final UnmodifiableListView<UserScript> browserGestureUserScripts =
    UnmodifiableListView([
      UserScript(
        groupName: browserGestureScriptGroup,
        source: browserGestureScriptSource(),
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
        forMainFrameOnly: false,
      ),
    ]);

/// Builds the JavaScript source of the swipe gesture script.
///
/// The script installs itself once per document (the platform may re-inject it
/// after a reload), exposes [browserGestureHookName] and
/// [browserGestureSwipeFromHookName] for tests, and, on a touch device only,
/// adds passive capture-phase touch listeners. A swipe qualifies when it starts
/// anywhere on the page the page itself does not own, travels at least
/// [browserGestureMinDistancePx] horizontally and mostly horizontally
/// ([browserGestureHorizontalRatio]) within [browserGestureMaxDurationMs]. A
/// rightward swipe drives the left sidebar and a leftward swipe the right one.
/// The right sidebar opens and closes. The left sidebar opens; a drawer
/// (phone-width) layout closes it again when it is open, while a wide layout
/// that docks the sidebar open ignores the gesture instead of collapsing a
/// sidebar the user never hid.
///
/// The page keeps its touches where a horizontal drag means something to it: a
/// touch starting in a text field, a dialog, or a horizontally scrollable
/// element never becomes a gesture, a swipe that selects text is dropped, and a
/// swipe starting on a link keeps the link's own tap while the sidebar it would
/// open is closed. Nothing in the script calls the event's default-prevention
/// path, so scrolling, text selection and link taps stay untouched.
String browserGestureScriptSource() =>
    '''
(function () {
  'use strict';

  // The platform re-injects the script on every navigation; a document keeps
  // one instance, so listeners and the hooks are installed exactly once.
  if (typeof window.$browserGestureHookName === 'function') {
    return;
  }

  var MIN_DX = $browserGestureMinDistancePx;
  var MIN_RATIO = $browserGestureHorizontalRatio;
  var MAX_MS = $browserGestureMaxDurationMs;
  var SCROLL_LIMIT = $_scrollAncestorLimit;

  // DSH's own sidebar controls. These data attributes are the web client's
  // stable DOM hooks (dsh-client-ui-sidebar, dsh-client-ui-layout and
  // dsh-client-ui-sidebar-right); clicking them runs the same code the user's
  // own tap runs, so DSH needs no change.
  var LEFT_TOGGLE = '[data-sidebar-toggle]';
  var LEFT_OPENER = '[data-sidebar-opener]';
  var LEFT_CLOSED = '[data-sidebar-collapsed]';
  var LEFT_DRAWER = '[data-sidebar-drawer]';
  var RIGHT_SESSION = '[data-sidebar-right-session]';
  var RIGHT_EXPAND = '[data-sidebar-right-expand]';
  var RIGHT_TOGGLE = '[data-sidebar-right-toggle]';

  function isEditable(element) {
    if (element === null || element === undefined || element.tagName === undefined) {
      return false;
    }
    var tag = element.tagName.toLowerCase();
    if (tag === 'input' || tag === 'textarea' || tag === 'select') {
      return true;
    }
    return element.isContentEditable === true;
  }

  function startsOnLink(element) {
    if (element === null || element === undefined || element.closest === undefined) {
      return false;
    }
    return element.closest('a[href]') !== null;
  }

  function insideDialog(element) {
    if (element === null || element === undefined || element.closest === undefined) {
      return false;
    }
    return element.closest('[role="dialog"], [aria-modal="true"]') !== null;
  }

  // A horizontal drag inside a scrolled region belongs to that region. The
  // widths are read before the computed style so the common case of a plain
  // ancestor only costs a layout read; the walk stops at the body and at
  // SCROLL_LIMIT so a touch start stays cheap.
  function insideHorizontalScroller(element) {
    var node = element;
    var depth = 0;
    while (node !== null && node !== undefined
        && node !== document.body && node.nodeType === 1
        && depth < SCROLL_LIMIT) {
      if (node.scrollWidth > node.clientWidth + 1) {
        var style = window.getComputedStyle(node);
        var overflow = style.overflowX;
        if (overflow === 'auto' || overflow === 'scroll'
            || overflow === 'overlay') {
          return true;
        }
      }
      node = node.parentElement;
      depth++;
    }
    return false;
  }

  function hasSelection() {
    var selection = window.getSelection ? window.getSelection() : null;
    return selection !== null && selection.toString().length > 0;
  }

  // A Session keeps its right sidebar mounted while it is not the selected
  // Conversation, so the on-screen Session is the one whose container was not
  // rendered with the hidden attribute.
  function visibleRightPanels() {
    var panels = [];
    var sessions = document.querySelectorAll(RIGHT_SESSION);
    for (var i = 0; i < sessions.length; i++) {
      if (sessions[i].closest('[hidden]') === null) {
        panels.push(sessions[i]);
      }
    }
    return panels;
  }

  function openRightPanel() {
    var panels = visibleRightPanels();
    for (var i = 0; i < panels.length; i++) {
      if (panels[i].hasAttribute('data-sidebar-right-open')) {
        return panels[i];
      }
    }
    return null;
  }

  function leftSidebarOpen() {
    return document.querySelector(LEFT_TOGGLE) !== null
      && document.querySelector(LEFT_CLOSED) === null;
  }

  // A phone-width layout shows the left sidebar as a drawer that covers the
  // page. While it is open a horizontal swipe means "close", in either
  // direction: opening the other sidebar underneath a covering drawer would
  // leave two panels fighting for the same screen.
  function leftDrawerOpen() {
    return document.querySelector(LEFT_DRAWER) !== null && leftSidebarOpen();
  }

  function toggleLeftSidebar() {
    var opener = document.querySelector(LEFT_OPENER);
    var toggle = document.querySelector(LEFT_TOGGLE);
    if (opener === null && toggle === null) {
      return 'ignored';
    }
    var collapsed = document.querySelector(LEFT_CLOSED) !== null;
    if (document.querySelector(LEFT_DRAWER) === null) {
      // A wide layout docks the sidebar open, so the gesture only ever opens:
      // collapsing a docked sidebar would fight the layout the user chose.
      if (!collapsed) {
        return 'ignored';
      }
      var wide = toggle !== null ? toggle : opener;
      wide.click();
      return 'left:open';
    }
    // Drawer (phone-width) layout: the sidebar covers the page, so the same
    // swipe closes it when it is open.
    if (!collapsed) {
      if (toggle === null) {
        return 'ignored';
      }
      toggle.click();
      return 'left:close';
    }
    // Collapsed drawer: the sidebar's own toggle is slid off-canvas and inert,
    // so the opener is the control a tap would use.
    var opened = opener !== null ? opener : toggle;
    opened.click();
    return 'left:open';
  }

  function toggleRightSidebar() {
    var panel = openRightPanel();
    if (panel !== null) {
      var collapse = panel.querySelector(RIGHT_TOGGLE);
      if (collapse === null) {
        collapse = document.querySelector(RIGHT_TOGGLE);
      }
      if (collapse === null) {
        return 'ignored';
      }
      collapse.click();
      return 'right:close';
    }
    var expand = document.querySelector(RIGHT_EXPAND);
    if (expand === null) {
      return 'ignored';
    }
    expand.click();
    return 'right:open';
  }

  // The decision a swipe runs and the integration tests call. Returns which
  // action it took, or 'ignored'.
  function runSwipe(side) {
    try {
      if (side === 'left') {
        return toggleLeftSidebar();
      }
      if (side === 'right') {
        return toggleRightSidebar();
      }
    } catch (error) {
      // A document can lose its DOM while navigating; a gesture is never worth
      // surfacing an error to the page.
    }
    return 'ignored';
  }

  // What a touch start may become a gesture. The page owns the touch when it
  // starts in a text field, in a modal dialog or inside a region that scrolls
  // horizontally; those are checked before any tracking happens.
  function beginGesture(x, y, target) {
    if (isEditable(target)) {
      return null;
    }
    if (insideDialog(target)) {
      return null;
    }
    if (insideHorizontalScroller(target)) {
      return null;
    }
    return {
      x: x,
      y: y,
      lastX: x,
      lastY: y,
      startedAt: Date.now(),
      onLink: startsOnLink(target)
    };
  }

  // Turns the tracked touch into an action, or drops it. The swipe direction
  // picks the sidebar; a drawer that already covers the page takes any swipe as
  // its close gesture.
  function resolveGesture(current, endX, endY, now) {
    if (current === null) {
      return 'ignored';
    }
    if (now - current.startedAt > MAX_MS) {
      return 'ignored';
    }
    var dx = endX - current.x;
    var dy = Math.abs(endY - current.y);
    if (Math.abs(dx) < MIN_DX) {
      return 'ignored';
    }
    if (Math.abs(dx) <= dy * MIN_RATIO) {
      return 'ignored';
    }
    if (hasSelection()) {
      return 'ignored';
    }
    if (leftDrawerOpen()) {
      return runSwipe('left');
    }
    if (dx > 0) {
      // A swipe that starts on a link could otherwise navigate as well; while
      // the sidebar it would open is closed, the link keeps its own tap.
      if (current.onLink === true && !leftSidebarOpen()) {
        return 'ignored';
      }
      return runSwipe('left');
    }
    if (current.onLink === true && openRightPanel() === null) {
      return 'ignored';
    }
    return runSwipe('right');
  }

  // The hooks are the contract integration tests drive. They are
  // non-enumerable so page code iterating the window's own keys does not see
  // app hooks.
  Object.defineProperty(window, '$browserGestureHookName', {
    value: runSwipe,
    configurable: true,
    enumerable: false,
    writable: true
  });
  Object.defineProperty(window, '$browserGestureSwipeFromHookName', {
    value: function (startX, startY, endX, endY, durationMs) {
      var startedAt = Date.now();
      if (typeof durationMs === 'number') {
        startedAt -= durationMs;
      }
      return resolveGesture(
        {
          x: startX,
          y: startY,
          lastX: startX,
          lastY: startY,
          startedAt: startedAt,
          onLink: false
        },
        endX,
        endY,
        Date.now());
    },
    configurable: true,
    enumerable: false,
    writable: true
  });

  // Pointer-only WebViews keep the hooks but install no touch listeners: the
  // script stays out of the way where no touch event can ever arrive.
  if (!('ontouchstart' in window) && !(navigator.maxTouchPoints > 0)) {
    return;
  }

  var gesture = null;

  function touchStart(event) {
    gesture = null;
    if (event.touches.length !== 1) {
      return;
    }
    var touch = event.touches[0];
    gesture = beginGesture(touch.clientX, touch.clientY, event.target);
  }

  function touchMove(event) {
    if (gesture === null) {
      return;
    }
    if (event.touches.length !== 1) {
      gesture = null;
      return;
    }
    gesture.lastX = event.touches[0].clientX;
    gesture.lastY = event.touches[0].clientY;
  }

  function touchEnd(event) {
    if (gesture !== null && event.changedTouches.length === 1) {
      gesture.lastX = event.changedTouches[0].clientX;
      gesture.lastY = event.changedTouches[0].clientY;
    }
    var current = gesture;
    gesture = null;
    if (current === null) {
      return;
    }
    resolveGesture(current, current.lastX, current.lastY, Date.now());
  }

  function touchCancel() {
    gesture = null;
  }

  // Capture phase so the gesture still sees a touch whose target stops
  // propagation, and passive so no listener of ours can delay scrolling. No
  // listener ever touches the event's default-prevention path: the page keeps
  // every native touch behaviour and only receives an extra click after a
  // completed swipe.
  document.addEventListener(
    'touchstart', touchStart, {capture: true, passive: true});
  document.addEventListener(
    'touchmove', touchMove, {capture: true, passive: true});
  document.addEventListener(
    'touchend', touchEnd, {capture: true, passive: true});
  document.addEventListener(
    'touchcancel', touchCancel, {capture: true, passive: true});
})();
''';
