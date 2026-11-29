// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

/// Display formatting shared by the core and the app.
library;

/// Formats [latency] for the instrument readouts: `0.4 ms`, `12 ms`, `1.2 s`.
String formatLatency(Duration latency) {
  if (latency.isNegative) return '—';
  final microseconds = latency.inMicroseconds;
  if (microseconds < Duration.microsecondsPerMillisecond) {
    final tenths = (microseconds / 100).round();
    return '${(tenths / 10).toStringAsFixed(1)} ms';
  }
  if (microseconds < Duration.microsecondsPerSecond) {
    return '${(microseconds / Duration.microsecondsPerMillisecond).round()} ms';
  }
  final seconds = microseconds / Duration.microsecondsPerSecond;
  return '${seconds.toStringAsFixed(seconds < 10 ? 1 : 0)} s';
}

/// Formats [bytes] as `0 B`, `512 B`, `12.4 KB`, `3.1 MB`, `1.2 GB`.
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  if (unit == 0) return '${bytes.round()} B';
  return '${value.toStringAsFixed(value < 10 ? 1 : 0)} ${units[unit]}';
}

/// Keeps the start and the end of a long, monospaced string:
/// `ellipsize('tc4f...9a2c')` reads better than a wall of base32.
String shorten(String text, {int head = 8, int tail = 6}) {
  if (text.length <= head + tail + 1) return text;
  return '${text.substring(0, head)}…${text.substring(text.length - tail)}';
}
