// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/ui/browser/browser_gestures.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

/// The DSH web client's DOM hooks the script clicks.
///
/// These values are the contract with a client this repository does not own:
/// pinning them here makes a DSH rename fail the suite instead of silently
/// turning the gesture into a no-op. The right sidebar's open state is an
/// attribute, hence the two spellings.
const List<String> _dshDomHooks = [
  '[data-sidebar-toggle]',
  '[data-sidebar-opener]',
  '[data-sidebar-collapsed]',
  '[data-sidebar-drawer]',
  '[data-sidebar-right-session]',
  '[data-sidebar-right-expand]',
  '[data-sidebar-right-toggle]',
  'data-sidebar-right-open',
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
    expect(source, contains('var EDGE_PX = $browserGestureEdgeZonePx;'));
    expect(source, contains('var MIN_DX = $browserGestureMinDistancePx;'));
    expect(source, contains('var MIN_RATIO = $browserGestureHorizontalRatio;'));
    expect(source, contains('var MAX_MS = $browserGestureMaxDurationMs;'));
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

  test('only a qualifying edge swipe in the inward direction acts', () {
    expect(
      source,
      contains('if (event.touches.length !== 1)'),
      reason: 'multi-touch belongs to the page, not the gesture',
    );
    expect(source, contains('touch.clientX <= EDGE_PX'));
    expect(source, contains('width - touch.clientX <= EDGE_PX'));
    expect(source, contains('Math.abs(dx) < MIN_DX'));
    expect(source, contains('Math.abs(dx) <= dy * MIN_RATIO'));
    expect(source, contains('Date.now() - current.startedAt > MAX_MS'));
    expect(source, contains("current.zone === 'left' && dx > 0"));
    expect(source, contains("current.zone === 'right' && dx < 0"));
  });

  test('gestures starting in text fields or on links stay with the page', () {
    for (final token in const ['input', 'textarea', 'select']) {
      expect(source, contains("'$token'"));
    }
    expect(source, contains('isContentEditable'));
    expect(source, contains('a[href]'));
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
