// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/platform/link_opener.dart';
import 'package:easy_dsh/src/theme/theme.dart';
import 'package:easy_dsh/src/theme/tokens.dart';
import 'package:easy_dsh/src/ui/widgets/release_notes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';

/// A release body that uses every construct the app cares about.
const String _richNotes = r'''
## What's changed

### Fixes

A **bold fix** and `inlineCode` in one paragraph.

- first item
- second item

```dart
void main() {}
```
''';

/// Markdown a hostile release body could contain: unclosed constructs, a broken
/// table, an unclosed fence and a remote image.
const String _brokenNotes = r'''
# Unclosed [link](https://example.com

**bold with no close and `code with no close

- item with __nested [text](https://example.com/x

| broken | table |
| ---

```dart
void main() {
```
![a screenshot](https://example.com/shot.png)
''';

Future<void> _pumpNotes(
  WidgetTester tester,
  String markdown, {
  LinkOpener? openLink,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: EasyTheme.of(Brightness.dark),
      home: Scaffold(
        body: SingleChildScrollView(
          // Align keeps the width constraint loose, so blank notes can be
          // asserted to be exactly zero-size.
          child: Align(
            alignment: Alignment.topLeft,
            child: ReleaseNotes(markdown: markdown, openLink: openLink),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// The span that renders [text], so a test can assert the style Markdown gave
/// it (the markdown package renders through `Text.rich`, not plain [Text]).
TextSpan? _spanWithText(WidgetTester tester, String text) {
  for (final element in find.byType(Text).evaluate()) {
    final widget = element.widget;
    if (widget is! Text) continue;
    final span = widget.textSpan;
    if (span == null) continue;
    TextSpan? match;
    void visit(InlineSpan current) {
      if (match != null || current is! TextSpan) return;
      if (current.text?.contains(text) ?? false) {
        match = current;
        return;
      }
      for (final child in current.children ?? const <InlineSpan>[]) {
        visit(child);
      }
    }

    visit(span);
    if (match != null) return match;
  }
  return null;
}

void main() {
  testWidgets('renders headings, bold, lists and code as styled text', (
    tester,
  ) async {
    await _pumpNotes(tester, _richNotes);

    // `##`/`###` headings keep their text but are scaled down to panel size.
    final heading = tester.widget<Text>(find.text("What's changed"));
    expect(heading.textSpan!.style!.fontSize, 15);
    expect(find.text('Fixes'), findsOneWidget);

    // Paragraph text, with the bold and inline-code spans the notes use.
    expect(find.textContaining('A bold fix and'), findsOneWidget);
    expect(
      _spanWithText(tester, 'bold fix')?.style?.fontWeight,
      FontWeight.w600,
    );
    expect(
      _spanWithText(tester, 'inlineCode')?.style?.fontFamily,
      DshType.monoFamily,
    );

    // Bullet lists.
    expect(find.textContaining('first item'), findsOneWidget);
    expect(find.textContaining('second item'), findsOneWidget);

    // Fenced code keeps its text and the monospaced face.
    expect(find.textContaining('void main()'), findsOneWidget);
    expect(
      _spanWithText(tester, 'void main()')?.style?.fontFamily,
      DshType.monoFamily,
    );
  });

  testWidgets('a link tap opens the URL through the injected opener', (
    tester,
  ) async {
    final opened = <Uri>[];
    await _pumpNotes(
      tester,
      '[the release notes](https://example.com/releases/v0.3.0)',
      openLink: (uri) async {
        opened.add(uri);
        return true;
      },
    );

    expect(
      _spanWithText(tester, 'the release notes')?.style?.color,
      DshColors.dark.accent,
    );

    await tester.tap(find.text('the release notes'));
    await tester.pump();

    expect(opened, hasLength(1));
    expect(opened.single.toString(), 'https://example.com/releases/v0.3.0');
  });

  testWidgets('links that are not web or mail URLs are ignored', (
    tester,
  ) async {
    final opened = <Uri>[];
    await _pumpNotes(
      tester,
      '[local settings](app://settings)',
      openLink: (uri) async {
        opened.add(uri);
        return true;
      },
    );

    await tester.tap(find.text('local settings'));
    await tester.pump();

    expect(opened, isEmpty);
  });

  testWidgets('blank notes render nothing', (tester) async {
    for (final notes in <String>['', '   ', '\n\t\n']) {
      await _pumpNotes(tester, notes);
      expect(find.byType(MarkdownBody), findsNothing);
      expect(tester.getSize(find.byType(ReleaseNotes)), Size.zero);
    }
  });

  testWidgets('malformed markdown degrades without throwing', (tester) async {
    await _pumpNotes(tester, _brokenNotes);

    expect(tester.takeException(), isNull);
    expect(find.byType(MarkdownBody), findsOneWidget);
    // Remote images are never fetched.
    expect(find.byType(Image), findsNothing);
  });
}
