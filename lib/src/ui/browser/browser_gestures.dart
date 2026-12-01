// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// Adds edge-swipe gestures to the Harness inside the app's own WebView.
///
/// The DeepSeek Harness web client is a React app owned by DSH, so this module
/// does not change it: it injects one user script that watches touches in the
/// page and, after a qualifying horizontal swipe from an edge, clicks the
/// client's own sidebar controls. The page keeps every native touch behaviour;
/// the script only adds a click after a completed swipe.
library;

import 'dart:collection';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The `window` hook the injected script installs.
///
/// `window.__easyDshSwipe('left')` and `window.__easyDshSwipe('right')` run the
/// same decision a real edge swipe runs, and return what they clicked:
/// `left:open`, `left:close`, `right:open`, `right:close`, or `ignored`. The
/// hook exists for integration tests: Flutter cannot synthesise platform touch
/// events inside the WebView, so the e2e page calls the hook the touch listener
/// would have called. It is defined non-enumerably, so page code that iterates
/// the page window's own keys never sees an app hook.
const String browserGestureHookName = '__easyDshSwipe';

/// The user-script group the gesture script belongs to.
///
/// A group name lets a future cleanup remove exactly this injection
/// (`removeUserScriptsByGroupName`) without touching the plugin's own scripts.
const String browserGestureScriptGroup = 'easy_dsh_edge_gestures';

/// How close to a viewport edge, in CSS pixels, a touch must start.
///
/// Narrow enough for the page's own edge controls not to sit inside the strip,
/// wide enough for a thumb reaching over the bezel.
const int browserGestureEdgeZonePx = 28;

/// The shortest horizontal travel, in CSS pixels, that counts as a swipe.
///
/// Shorter movement is a tap with a little drift, and must stay a tap.
const int browserGestureMinDistancePx = 56;

/// How far horizontal travel must exceed vertical travel to count.
///
/// A mostly-vertical touch is the page scrolling under the finger.
const double browserGestureHorizontalRatio = 1.4;

/// The longest a qualifying swipe may take, in milliseconds.
///
/// A slow drag is a deliberate scroll or selection, not an edge swipe.
const int browserGestureMaxDurationMs = 700;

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

/// Builds the JavaScript source of the edge-swipe gesture script.
///
/// The script installs itself once per document (the platform may re-inject it
/// after a reload), exposes [browserGestureHookName] for tests, and, on a touch
/// device only, adds passive capture-phase touch listeners. A swipe qualifies
/// when it starts in an edge strip ([browserGestureEdgeZonePx]), travels at
/// least [browserGestureMinDistancePx] horizontally and mostly horizontally
/// ([browserGestureHorizontalRatio]) within [browserGestureMaxDurationMs], in
/// the inward direction for that edge. It then clicks the DSH control for that
/// sidebar. The right sidebar opens and closes. The left sidebar opens; a
/// drawer (phone-width) layout closes it again when it is open, while a wide
/// layout that docks the sidebar open ignores the gesture instead of collapsing
/// a sidebar the user never hid.
///
/// Nothing in the script calls the event's default-prevention path, so the page
/// keeps scrolling, text selection and link taps untouched.
String browserGestureScriptSource() =>
    '''
(function () {
  'use strict';

  // The platform re-injects the script on every navigation; a document keeps
  // one instance, so listeners and the hook are installed exactly once.
  if (typeof window.$browserGestureHookName === 'function') {
    return;
  }

  var EDGE_PX = $browserGestureEdgeZonePx;
  var MIN_DX = $browserGestureMinDistancePx;
  var MIN_RATIO = $browserGestureHorizontalRatio;
  var MAX_MS = $browserGestureMaxDurationMs;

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
    // inward swipe closes it when it is open.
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

  // The decision a swipe runs and the integration test calls. Returns which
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

  // The hook is the contract integration tests drive. It is non-enumerable so
  // page code iterating the window's own keys does not see an app hook.
  Object.defineProperty(window, '$browserGestureHookName', {
    value: runSwipe,
    configurable: true,
    enumerable: false,
    writable: true
  });

  // Pointer-only WebViews keep the hook but install no touch listeners: the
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
    var width = window.innerWidth || document.documentElement.clientWidth;
    var zone = null;
    if (touch.clientX <= EDGE_PX) {
      zone = 'left';
    } else if (width - touch.clientX <= EDGE_PX) {
      zone = 'right';
    }
    if (zone === null) {
      return;
    }
    // A text field owns its touches. A link in the edge strip keeps its own tap
    // while the sidebar a swipe would open is closed; an open drawer covers that
    // strip and the swipe is its close gesture.
    if (isEditable(event.target)) {
      return;
    }
    if (startsOnLink(event.target)) {
      if (zone === 'left' && !leftSidebarOpen()) {
        return;
      }
      if (zone === 'right' && openRightPanel() === null) {
        return;
      }
    }
    gesture = {
      zone: zone,
      x: touch.clientX,
      y: touch.clientY,
      lastX: touch.clientX,
      lastY: touch.clientY,
      startedAt: Date.now()
    };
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

  function finishGesture() {
    var current = gesture;
    gesture = null;
    if (current === null) {
      return;
    }
    if (Date.now() - current.startedAt > MAX_MS) {
      return;
    }
    var dx = current.lastX - current.x;
    var dy = Math.abs(current.lastY - current.y);
    if (Math.abs(dx) < MIN_DX) {
      return;
    }
    if (Math.abs(dx) <= dy * MIN_RATIO) {
      return;
    }
    if (current.zone === 'left' && dx > 0) {
      runSwipe('left');
    } else if (current.zone === 'right' && dx < 0) {
      runSwipe('right');
    }
  }

  function touchEnd(event) {
    if (gesture !== null && event.changedTouches.length === 1) {
      gesture.lastX = event.changedTouches[0].clientX;
      gesture.lastY = event.changedTouches[0].clientY;
    }
    finishGesture();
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
