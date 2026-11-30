// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/ui/browser/browser_page_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only http(s) documents are the Harness page itself', () {
    expect(browserIsForeignTopLevelDocument(null), isFalse);
    expect(browserIsForeignTopLevelDocument('http'), isFalse);
    expect(browserIsForeignTopLevelDocument('https'), isFalse);
    expect(
      browserIsForeignTopLevelDocument('about'),
      isTrue,
      reason: 'window.open("about:blank") is what strands the page',
    );
    expect(browserIsForeignTopLevelDocument('data'), isTrue);
    expect(browserIsForeignTopLevelDocument('javascript'), isTrue);
  });

  test('recovery prefers the cookie-minted origin over the launch token', () {
    final origin = Uri.parse('https://harness.example.test');
    final launch = Uri.parse('https://harness.example.test/?token=secret');
    expect(browserRecoveryTarget(origin: origin, launchUri: launch), origin);
    expect(browserRecoveryTarget(origin: null, launchUri: launch), launch);
    expect(browserRecoveryTarget(origin: null, launchUri: null), isNull);
  });
}
