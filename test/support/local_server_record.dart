// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh/src/local/server_record.dart';

/// An in-memory [LocalServerRecordStore]: the saved port and its write history.
final class MemoryLocalServerRecordStore implements LocalServerRecordStore {
  /// Creates a store, optionally already holding [record].
  MemoryLocalServerRecordStore({LocalServerRecord? record})
    // The record stays private; the canonical read is [read].
    // ignore: prefer_initializing_formals
    : _record = record;

  LocalServerRecord? _record;

  /// The saved record, visible to the test.
  LocalServerRecord? get record => _record;

  /// Every value written, in order (including nulls that clear it).
  final List<LocalServerRecord?> writes = [];

  /// When set, [read] throws it.
  Object? readError;

  /// When set, [write] throws it.
  Object? writeError;

  @override
  Future<LocalServerRecord?> read() async {
    final error = readError;
    if (error != null) throw error;
    return _record;
  }

  @override
  Future<void> write(LocalServerRecord? record) async {
    writes.add(record);
    final error = writeError;
    if (error != null) throw error;
    _record = record;
  }
}
