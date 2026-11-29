// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The two ARB files are the source of truth for every sentence in the app.
/// A key that exists in one language and not the other ships as an
/// untranslated hole, so the test compares them before a build can.
void main() {
  test('both locales define exactly the same keys', () {
    final english = _keys('lib/l10n/app_en.arb');
    final chinese = _keys('lib/l10n/app_zh.arb');
    expect(english.difference(chinese), isEmpty, reason: 'missing from zh');
    expect(chinese.difference(english), isEmpty, reason: 'missing from en');
    expect(english, isNotEmpty);
  });

  test('every placeholder is spelled the same in both locales', () {
    final english = _messages('lib/l10n/app_en.arb');
    final chinese = _messages('lib/l10n/app_zh.arb');
    for (final entry in english.entries) {
      final translated = chinese[entry.key];
      if (translated == null) continue;
      expect(
        _placeholders(translated),
        _placeholders(entry.value),
        reason: 'placeholders differ for "${entry.key}"',
      );
    }
  });
}

Set<String> _keys(String path) {
  final json = _load(path);
  return {
    for (final key in json.keys)
      if (!key.startsWith('@')) key,
  };
}

Map<String, String> _messages(String path) {
  final json = _load(path);
  return {
    for (final entry in json.entries)
      if (!entry.key.startsWith('@') && entry.value is String)
        entry.key: entry.value as String,
  };
}

Map<String, Object?> _load(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;

Set<String> _placeholders(String message) => {
  for (final match in RegExp(r'\{(\w+)\}').allMatches(message)) match.group(1)!,
};
