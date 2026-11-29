// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../state/scope.dart';
import '../browser/browser_screen.dart';
import 'assistant_detail_view.dart';

/// The detail view as its own route, for phones and small windows. Wide
/// windows embed the same view in the two-pane layout instead.
///
/// The route can also carry the launch intent: with [autoConnect] it starts
/// the session for its assistant once, and with [openBrowserWhenOnline] it
/// opens the Harness as soon as the session is up — that is how the one
/// auto-open assistant is honoured.
final class AssistantDetailScreen extends StatefulWidget {
  /// Creates the route.
  const AssistantDetailScreen({
    super.key,
    required this.assistant,
    this.autoConnect = false,
    this.openBrowserWhenOnline = false,
  });

  /// The assistant to show.
  final DshAssistant assistant;

  /// Whether to start the session on the first frame.
  final bool autoConnect;

  /// Whether to open the Harness once the session comes online.
  final bool openBrowserWhenOnline;

  @override
  State<AssistantDetailScreen> createState() => _AssistantDetailScreenState();
}

final class _AssistantDetailScreenState extends State<AssistantDetailScreen> {
  bool _started = false;
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoConnect) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    }
  }

  void _start() {
    if (!mounted || _started) return;
    _started = true;
    final model = AppScope.read(context);
    if (model.sessionAssistant?.id == widget.assistant.id) return;
    unawaited(model.connect(widget.assistant));
  }

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    if (widget.openBrowserWhenOnline && !_opened) {
      final live = model.sessionAssistant?.id == widget.assistant.id;
      if (live && model.isOnline) {
        _opened = true;
        final target = model.book.byId(widget.assistant.id) ?? widget.assistant;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(_open(target));
        });
      }
    }
    return Scaffold(body: AssistantDetailView(assistant: widget.assistant));
  }

  Future<void> _open(DshAssistant assistant) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => BrowserScreen(assistant: assistant),
      ),
    );
  }
}
