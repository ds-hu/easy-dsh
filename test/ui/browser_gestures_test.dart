// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/ui/browser/browser_gestures.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

/// The DSH web client's DOM contract the script reads and clicks.
///
/// These values are the contract with a client this repository does not own:
/// pinning them here makes a DSH rename fail the suite instead of silently
/// turning the gesture into a no-op. The right sidebar's open state and its
/// presentation are attributes, hence the spellings without brackets.
const List<String> _dshDomHooks = [
  '[data-sidebar-toggle]',
  '[data-sidebar-opener]',
  '[data-sidebar-collapsed]',
  '[data-sidebar-drawer]',
  '[data-sidebar-right-session]',
  '[data-sidebar-right-expand]',
  '[data-sidebar-right-toggle]',
  'data-sidebar-right-open',
  'data-sidebar-right-panel',
  'fullscreen',
];

void main() {
  final source = browserGestureScriptSource();

  test('the Harness page gets exactly one document-end user script', () {
    expect(
      browserGestureUserScripts,
      hasLength(1),
      reason: 'a second copy would install the same listeners twice',
    );
    final script = browserGestureUserScripts.single;
    expect(script.source, source);
    expect(script.injectionTime, UserScriptInjectionTime.AT_DOCUMENT_END);
    expect(script.groupName, browserGestureScriptGroup);
    expect(
      script.forMainFrameOnly,
      isFalse,
      reason: 'child frames of the page must not keep a stale copy either',
    );
  });

  test(
    'the script clicks the DSH sidebar controls instead of patching DSH',
    () {
      for (final hook in _dshDomHooks) {
        expect(source, contains(hook), reason: 'missing DSH DOM hook $hook');
      }
    },
  );

  test('the window hook reports which action it took', () {
    expect(
      source,
      contains('Object.defineProperty(window, \'$browserGestureHookName\''),
      reason: 'the hook is a property, defined non-enumerably',
    );
    expect(source, contains('value: runSwipe'));
    expect(source, contains('enumerable: false'));
    for (final action in const [
      'left:open',
      'left:close',
      'right:open',
      'right:close',
      'ignored',
    ]) {
      expect(source, contains("'$action'"), reason: 'hook contract $action');
    }
  });

  test('a coordinate hook replays a swipe without touch events', () {
    expect(
      source,
      contains(
        'Object.defineProperty(window, \'$browserGestureSwipeFromHookName\'',
      ),
      reason: 'the macOS CI WebView has no touch events to drive',
    );
    expect(
      source,
      contains('function (startX, startY, endX, endY, durationMs)'),
    );
    expect(
      source,
      contains('document.elementFromPoint(startX, startY)'),
      reason: 'the replay must run the page-owned-region checks too',
    );
    expect(
      source,
      contains('var current = beginGesture(startX, startY, target);'),
    );
    expect(
      source,
      contains('return resolveGesture(current, endX, endY, Date.now());'),
    );
  });

  test('a wide layout never collapses the left sidebar it docks open', () {
    final wideAt = source.indexOf(
      'if (document.querySelector(LEFT_DRAWER) === null)',
    );
    final closeAt = source.indexOf("return 'left:close'");
    expect(wideAt, isNonNegative);
    expect(
      wideAt,
      lessThan(closeAt),
      reason:
          'the wide-layout branch must decide before the drawer close path; '
          'a docked-open sidebar is ignored instead of collapsed',
    );
  });

  test('a repeated injection leaves the first script in charge', () {
    expect(
      source,
      contains('typeof window.$browserGestureHookName === \'function\''),
      reason: 'the platform re-injects user scripts after a page reload',
    );
  });

  test('the swipe thresholds come from the documented constants', () {
    expect(source, contains('var MIN_DX = $browserGestureMinDistancePx;'));
    expect(source, contains('var MIN_RATIO = $browserGestureHorizontalRatio;'));
    expect(source, contains('var MAX_MS = $browserGestureMaxDurationMs;'));
    expect(
      RegExp(r'var SCROLL_LIMIT = \d+;').hasMatch(source),
      isTrue,
      reason: 'the scrollable-region walk stays bounded on every touch start',
    );
    expect(source, contains('depth < SCROLL_LIMIT'));
  });

  test('touch listeners are passive and never claim the event', () {
    for (final type in const [
      'touchstart',
      'touchmove',
      'touchend',
      'touchcancel',
    ]) {
      expect(
        source,
        contains(
          "'$type', ${_handlerOf(type)}, {capture: true, passive: true}",
        ),
        reason: '$type must be a capture-phase, passive listener',
      );
    }
    expect(RegExp(r'passive:\s*true').allMatches(source), hasLength(4));
    expect(
      RegExp(r'\.preventDefault\s*\(').hasMatch(source),
      isFalse,
      reason: 'the page must keep scrolling, selection and tap behaviour',
    );
  });

  test('a qualifying swipe may start anywhere on the page', () {
    expect(
      source,
      contains('if (event.touches.length !== 1)'),
      reason: 'multi-touch belongs to the page, not the gesture',
    );
    // No edge strip: the start only needs to be a single touch the page does
    // not own. A left-over edge comparison would silently restore the old
    // behaviour the user asked to remove.
    expect(source, isNot(contains('EDGE_PX')));
    expect(source, isNot(contains('touch.clientX <=')));
    expect(source, isNot(contains('width - touch.clientX')));
    expect(
      source,
      contains('beginGesture(touch.clientX, touch.clientY, event.target)'),
    );
    expect(source, contains('Math.abs(dx) < MIN_DX'));
    expect(source, contains('Math.abs(dx) <= dy * MIN_RATIO'));
    expect(source, contains('now - current.startedAt > MAX_MS'));
    // A rightward swipe drives the left sidebar, a leftward swipe the right.
    expect(source, contains('if (dx > 0)'));
    expect(source, contains("return runSwipe('left');"));
    expect(source, contains("return runSwipe('right');"));
  });

  test('the page keeps touches it needs for its own drags', () {
    for (final token in const ['input', 'textarea', 'select']) {
      expect(source, contains("'$token'"));
    }
    expect(source, contains('isContentEditable'));
    expect(source, contains('role="dialog"'));
    expect(source, contains('aria-modal="true"'));
    expect(source, contains('function insidePageDialog(element)'));
    expect(source, contains('overflowX'));
    expect(source, contains('scrollWidth > node.clientWidth'));
    expect(
      source,
      contains('if (hasSelection())'),
      reason: 'a swipe that selects text must not also toggle a sidebar',
    );
  });

  test('the open left drawer keeps its whole surface swipeable', () {
    // DSH renders the phone-width drawer as a modal dialog, so the generic
    // dialog rule used to swallow every swipe that began on the drawer itself
    // and only the page strip beside it could close it.
    expect(source, contains('function leftDrawerSurface()'));
    expect(
      source,
      contains('toggle.closest(\'[role="dialog"], [aria-modal="true"]\')'),
      reason: 'the drawer dialog is found from its own toggle',
    );
    final carveOutAt = source.indexOf(
      'if (dialog === leftDrawerSurface() && leftDrawerOpen())',
    );
    expect(carveOutAt, isNonNegative);
    expect(
      source.indexOf('return true;', carveOutAt),
      greaterThan(carveOutAt),
      reason: 'any other dialog keeps its touch',
    );
  });

  test('a swipe that started on a link keeps the link own tap', () {
    expect(source, contains('a[href]'));
    expect(source, contains('onLink'));
    expect(source, contains('!leftSidebarOpen()'));
    expect(source, contains('openRightPanel() === null'));
  });

  test('a covering sidebar takes any horizontal swipe as its close', () {
    expect(source, contains('function leftDrawerOpen()'));
    expect(source, contains('function rightPanelToClose(gesture)'));
    expect(
      source,
      contains("panel.getAttribute(RIGHT_PANEL_ATTR) === RIGHT_FULLSCREEN"),
      reason: 'a fullscreen right panel covers the page',
    );
    expect(
      source,
      contains('function startsOnRightPanel(target)'),
      reason: 'a swipe that starts on a docked right panel closes it too',
    );
    expect(
      source,
      contains('onRightPanel: startsOnRightPanel(target),'),
      reason: 'panel ownership is captured at touch start, before nodes move',
    );
    expect(
      source,
      contains('return gesture.onRightPanel === true ? panel : null;'),
      reason: 'the captured ownership decides the docked-panel close',
    );
    final drawerAt = source.indexOf('if (leftDrawerOpen())');
    final rightAt = source.indexOf('if (rightPanelToClose(current) !== null)');
    final directionAt = source.indexOf('if (dx > 0)');
    expect(drawerAt, isNonNegative);
    expect(rightAt, isNonNegative);
    expect(directionAt, isNonNegative);
    expect(
      drawerAt,
      lessThan(rightAt),
      reason: 'a left drawer above a fullscreen right panel closes first',
    );
    expect(
      rightAt,
      lessThan(directionAt),
      reason: 'the panel under the swipe decides before the direction',
    );
  });

  test('only the on-screen session of the right sidebar is toggled', () {
    expect(
      source,
      contains("closest('[hidden]')"),
      reason: 'inactive Sessions keep their right sidebar mounted but hidden',
    );
  });

  test('pointer-only WebViews keep the hook but install no listeners', () {
    final hookAt = source.indexOf(
      'Object.defineProperty(window, \'$browserGestureHookName\'',
    );
    final touchOnlyAt = source.indexOf("'ontouchstart' in window");
    expect(hookAt, isNonNegative);
    expect(
      touchOnlyAt,
      greaterThan(hookAt),
      reason: 'the hook must exist before the touch-only early return',
    );
    expect(source, contains('navigator.maxTouchPoints > 0'));
  });
}

/// The listener function the script registers for [type].
String _handlerOf(String type) => switch (type) {
  'touchstart' => 'touchStart',
  'touchmove' => 'touchMove',
  'touchend' => 'touchEnd',
  _ => 'touchCancel',
};
