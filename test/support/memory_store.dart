// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';

/// A [BookStore] held in memory.
final class MemoryStore implements BookStore {
  /// Creates a store, optionally already holding [contents].
  MemoryStore([this.contents]);

  /// The stored document, if any.
  String? contents;

  /// How many times the app wrote.
  int writes = 0;

  @override
  Future<String?> read() async => contents;

  @override
  Future<void> write(String value) async {
    writes++;
    contents = value;
  }
}
