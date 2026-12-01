// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/ui/browser/browser_safe_area.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The child fills whatever the inset leaves.
const Key _childKey = ValueKey('browser-child');

Future<void> _pump(WidgetTester tester, MediaQueryData media) async {
  await tester.binding.setSurfaceSize(const Size(400, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MediaQuery(
      data: media,
      child: const Directionality(
        textDirection: TextDirection.ltr,
        child: BrowserSafeArea(child: SizedBox.expand(key: _childKey)),
      ),
    ),
  );
}

/// The padding the browser body still sees inside the inset.
EdgeInsets _innerPadding(WidgetTester tester) {
  final context = tester.element(find.byKey(_childKey));
  return MediaQuery.paddingOf(context);
}

void main() {
  testWidgets('reserves the system navigation bar below the page', (
    tester,
  ) async {
    await _pump(
      tester,
      const MediaQueryData(
        size: Size(400, 800),
        // Android 3-button bar: 48; status bar: 24.
        padding: EdgeInsets.only(top: 24, bottom: 48),
      ),
    );

    final rect = tester.getRect(find.byKey(_childKey));
    expect(rect.left, 0);
    expect(
      rect.top,
      0,
      reason: 'the browser bar handles the status bar itself',
    );
    expect(rect.width, 400);
    expect(rect.height, 800 - 48);
    expect(_innerPadding(tester).bottom, 0);
    expect(_innerPadding(tester).top, 24);
  });

  testWidgets('adapts to the inset the device reports in landscape', (
    tester,
  ) async {
    await _pump(
      tester,
      const MediaQueryData(
        size: Size(400, 800),
        padding: EdgeInsets.only(left: 44, right: 44, bottom: 21),
      ),
    );

    final rect = tester.getRect(find.byKey(_childKey));
    expect(rect.left, 44);
    expect(rect.width, 400 - 88);
    expect(rect.height, 800 - 21);
  });

  testWidgets('stacks no second gap on top of the keyboard', (tester) async {
    // The keyboard covers the navigation bar area: viewInsets carries the
    // keyboard, padding is already zero, and the Scaffold shrinks the body by
    // the keyboard. Reserving viewPadding here would leave a strip above the
    // keyboard.
    await _pump(
      tester,
      const MediaQueryData(
        size: Size(400, 800),
        viewPadding: EdgeInsets.only(bottom: 34),
        viewInsets: EdgeInsets.only(bottom: 320),
      ),
    );

    final rect = tester.getRect(find.byKey(_childKey));
    expect(rect.top, 0);
    expect(rect.height, 800);
    expect(_innerPadding(tester).bottom, 0);
  });

  testWidgets('reserves nothing on a device with no system insets', (
    tester,
  ) async {
    await _pump(tester, const MediaQueryData(size: Size(400, 800)));

    final rect = tester.getRect(find.byKey(_childKey));
    expect(rect, const Rect.fromLTWH(0, 0, 400, 800));
  });
}
