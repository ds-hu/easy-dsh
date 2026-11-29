// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/storage/appearance_store.dart';
import 'package:flutter/material.dart' show ThemeMode;

/// An [AppearanceStore] held in memory.
final class MemoryAppearanceStore implements AppearanceStore {
  /// Creates a store, optionally already holding [mode].
  MemoryAppearanceStore([this.mode]);

  /// The stored mode, if any.
  ThemeMode? mode;

  /// How many times the app wrote.
  int writes = 0;

  @override
  Future<ThemeMode?> read() async => mode;

  @override
  Future<void> write(ThemeMode value) async {
    writes++;
    mode = value;
  }
}
