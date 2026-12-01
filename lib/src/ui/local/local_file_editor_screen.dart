// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/runtime.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../widgets/controls.dart';
import '../widgets/empty_state.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';
import 'local_setup_screen.dart';
import 'local_widgets.dart';

/// One text file in the sandbox, edited in place with a monospaced field.
final class LocalFileEditorScreen extends StatefulWidget {
  /// Creates the editor.
  const LocalFileEditorScreen({
    super.key,
    required this.assistant,
    required this.path,
    required this.name,
  });

  /// The local assistant whose sandbox this file lives in.
  final DshAssistant assistant;

  /// The absolute sandbox path, inside the sandbox home.
  final String path;

  /// The basename, used as the title.
  final String name;

  @override
  State<LocalFileEditorScreen> createState() => _LocalFileEditorScreenState();
}

enum _EditorProblem { unsupported, notInstalled, tooLarge, unreadable }

final class _LocalFileEditorScreenState extends State<LocalFileEditorScreen> {
  final TextEditingController _text = TextEditingController();
  LocalFileSystem? _files;
  String? _original;
  _EditorProblem? _problem;
  String? _problemDetail;
  bool _loading = true;
  bool _dirty = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onTextChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _text
      ..removeListener(_onTextChanged)
      ..dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final original = _original;
    if (original == null) return;
    final dirty = _text.text != original;
    if (dirty != _dirty) setState(() => _dirty = dirty);
  }

  Future<void> _load() async {
    final controller = AppScope.read(context).local;
    if (controller == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = _EditorProblem.unsupported;
      });
      return;
    }
    if (controller.phase == LocalPhase.unsupported) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = _EditorProblem.unsupported;
      });
      return;
    }
    try {
      _files ??= await controller.files();
      final main = await _files!.readText(widget.path);
      if (!mounted) return;
      setState(() {
        _text.text = main;
        _original = main;
        _dirty = false;
        _problem = null;
        _problemDetail = null;
        _loading = false;
      });
    } on LocalRuntimeException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = error.code == 'environment_not_ready'
            ? _EditorProblem.notInstalled
            : _EditorProblem.unreadable;
        _problemDetail = error.detail ?? error.code;
      });
    } on LocalFileException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = switch (error.problem) {
          LocalFileProblem.tooLarge => _EditorProblem.tooLarge,
          LocalFileProblem.notText => _EditorProblem.unreadable,
        };
        _problemDetail = error.path;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = _EditorProblem.unreadable;
        _problemDetail = error.toString();
      });
    }
  }

  Future<void> _save() async {
    final files = _files;
    if (files == null || _saving || !_dirty) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _saving = true);
    try {
      await files.writeText(widget.path, _text.text);
      if (!mounted) return;
      setState(() {
        _original = _text.text;
        _dirty = false;
        _saving = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(context, l10n.fileSaveFailed);
    }
  }

  Future<void> _confirmLeave() async {
    final l10n = AppLocalizations.of(context);
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.unsavedChanges),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.keepEditing),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: DshColors.of(context).danger,
            ),
            child: Text(l10n.discardChanges),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        unawaited(_confirmLeave());
      },
      child: Scaffold(
        body: Column(
          children: [
            TopBar(
              leading: const LocalBackButton(),
              title: widget.name,
              subtitle: widget.path,
              showBorder: true,
              actions: [
                TextButton(
                  onPressed: _dirty && !_saving ? _save : null,
                  child: Text(l10n.fileSave),
                ),
              ],
            ),
            if (_saving)
              const SizedBox(
                height: 1.5,
                child: LinearProgressIndicator(minHeight: 1.5),
              ),
            Expanded(child: _body(context, l10n)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AppLocalizations l10n) {
    final problem = _problem;
    if (problem != null) {
      final (title, body) = switch (problem) {
        _EditorProblem.unsupported => (
          l10n.localUnsupportedTitle,
          l10n.localUnsupported,
        ),
        _EditorProblem.notInstalled => (
          l10n.localNotInstalledNote,
          l10n.localBody,
        ),
        _EditorProblem.tooLarge => (l10n.fileTooLarge, widget.path),
        _EditorProblem.unreadable => (
          l10n.fileReadFailed,
          _problemDetail ?? widget.path,
        ),
      };
      return EmptyState(
        title: title,
        body: body,
        action: switch (problem) {
          _EditorProblem.unsupported || _EditorProblem.notInstalled =>
            FilledButton(onPressed: _openSetup, child: Text(l10n.localSetup)),
          _EditorProblem.tooLarge => null,
          _EditorProblem.unreadable => FilledButton(
            onPressed: () {
              setState(() => _loading = true);
              unawaited(_load());
            },
            child: Text(l10n.retry),
          ),
        },
      );
    }
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(DshSpace.md),
      child: Panel(
        padding: const EdgeInsets.symmetric(
          horizontal: DshSpace.md,
          vertical: DshSpace.sm,
        ),
        borderRadius: DshRadius.control,
        child: TextField(
          controller: _text,
          maxLines: null,
          expands: true,
          textAlignVertical: TextAlignVertical.top,
          keyboardType: TextInputType.multiline,
          autocorrect: false,
          enableSuggestions: false,
          style: DshType.mono(size: 13, color: colors.ink, height: 1.5),
          cursorColor: colors.accent,
          decoration: const InputDecoration(
            border: InputBorder.none,
            filled: false,
            contentPadding: EdgeInsets.zero,
            isCollapsed: true,
          ),
        ),
      ),
    );
  }

  void _openSetup() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => LocalSetupScreen(assistant: widget.assistant),
      ),
    );
  }
}
