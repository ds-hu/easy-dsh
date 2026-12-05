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
/// start checks, distance, direction, time and close-when-open decisions the
/// touch listener runs, hit-testing the start point for the page-owned regions
/// the listener would see, without needing real touch events. It exists because
/// the macOS CI WebView exposes no touch events to a desktop page: the
/// integration test still proves that a swipe starting at an arbitrary point of
/// the viewport reaches the sidebar controls, not only one that starts on an
/// edge.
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

/// The swipe script the main Harness WebView receives.
///
/// One entry for this feature; `browser_scripts.dart` combines it with the
/// download script into the one list BrowserScreen injects, so the page gets
/// each script once. The in-app window a page opens is left alone — it shows
/// sign-in or an external page, not the Harness UI whose sidebars the gesture
/// drives.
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
/// ([browserGestureHorizontalRatio]) within [browserGestureMaxDurationMs].
///
/// A sidebar that covers the page takes any qualifying horizontal swipe as its
/// close. That is the phone-width left drawer, and a right sidebar drawn
/// fullscreen (the default below 768 px wide, so a phone in portrait): opening
/// the other sidebar underneath a covering one would leave two panels fighting
/// for the same screen. A docked right sidebar still closes when the swipe
/// starts on the panel itself. With nothing else claiming the swipe, a rightward swipe
/// drives the left sidebar and a leftward swipe the right one. The right
/// sidebar opens and closes. The left sidebar opens; a drawer (phone-width)
/// layout closes it again when it is open, while a wide layout that docks the
/// sidebar open ignores the gesture instead of collapsing a sidebar the user
/// never hid.
///
/// The open left drawer is itself a modal dialog in DSH's DOM (it covers the
/// page and holds focus), so that one dialog is excluded from the page-dialog
/// rule: its whole surface is where the close swipe must be able to start. Any
/// other dialog keeps its touches. The page also keeps a touch that starts in a
/// text field or a horizontally scrollable element, a swipe that selects text
/// is dropped, and a swipe starting on a link keeps the link's own tap while
/// the sidebar it would open is closed. Nothing in the script calls the event's
/// default-prevention path, so scrolling, text selection and link taps stay
/// untouched.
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
  // The right panel's presentation attribute: `fullscreen` means it covers the
  // page, `push` means the frame makes room for it.
  var RIGHT_PANEL_ATTR = 'data-sidebar-right-panel';
  var RIGHT_FULLSCREEN = 'fullscreen';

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

  function insidePageDialog(element) {
    if (element === null || element === undefined || element.closest === undefined) {
      return false;
    }
    var dialog = element.closest('[role="dialog"], [aria-modal="true"]');
    if (dialog === null) {
      return false;
    }
    // The open left drawer is a dialog of the page's own making: it covers the
    // page and holds focus, but its surface is the close gesture's start
    // area. Any other dialog, including one opened above the drawer, owns its
    // touch.
    if (dialog === leftDrawerSurface() && leftDrawerOpen()) {
      return false;
    }
    return true;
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

  // Whether the touch started on the open right sidebar. Read at touch start,
  // not at touch end: a node the page replaces during the swipe must not lose
  // the gesture.
  function startsOnRightPanel(target) {
    if (target === null || target === undefined || target.closest === undefined) {
      return false;
    }
    var panel = openRightPanel();
    return panel !== null && panel.contains(target);
  }

  // A right sidebar drawn fullscreen covers the page: the default below 768 px
  // wide, and an option on wider layouts. While it covers the page, a
  // horizontal swipe means "close" rather than opening the left sidebar
  // underneath it. A docked (push) right sidebar is not covering the page, but
  // a swipe that starts on the panel itself still means "close it": the gesture
  // acts on the panel under the finger instead of opening the other sidebar
  // with a direction that happens to point at it.
  function rightPanelToClose(gesture) {
    var panel = openRightPanel();
    if (panel === null) {
      return null;
    }
    if (panel.getAttribute(RIGHT_PANEL_ATTR) === RIGHT_FULLSCREEN) {
      return panel;
    }
    return gesture.onRightPanel === true ? panel : null;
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

  // The drawer's own modal element. It is found from the sidebar's toggle so a
  // dialog opened above the drawer is a different element and keeps its touch.
  function leftDrawerSurface() {
    var toggle = document.querySelector(LEFT_TOGGLE);
    if (toggle === null || toggle.closest === undefined) {
      return null;
    }
    return toggle.closest('[role="dialog"], [aria-modal="true"]');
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
  // starts in a text field, in a page modal dialog (the open left drawer is the
  // one exception) or inside a region that scrolls horizontally; those are
  // checked before any tracking happens.
  function beginGesture(x, y, target) {
    if (isEditable(target)) {
      return null;
    }
    if (insidePageDialog(target)) {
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
      onRightPanel: startsOnRightPanel(target),
      onLink: startsOnLink(target)
    };
  }

  // Turns the tracked touch into an action, or drops it. A sidebar that covers
  // the page, or the right panel the swipe starts on, closes even when the
  // direction points at the other sidebar; otherwise the direction picks it.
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
    if (rightPanelToClose(current) !== null) {
      return runSwipe('right');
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
      // Hit-test the start so the replay runs the same page-owned-region checks
      // a real touch start runs, including the drawer's dialog exception.
      var target = document.elementFromPoint
        ? document.elementFromPoint(startX, startY)
        : null;
      var current = beginGesture(startX, startY, target);
      if (current === null) {
        return 'ignored';
      }
      current.startedAt = startedAt;
      current.lastX = endX;
      current.lastY = endY;
      return resolveGesture(current, endX, endY, Date.now());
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
