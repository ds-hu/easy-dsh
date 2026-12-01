// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:easy_dsh_core/easy_dsh_core.dart' hide formatBytes;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/runtime.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../widgets/controls.dart';
import '../widgets/empty_state.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';
import 'local_file_editor_screen.dart';
import 'local_format.dart';
import 'local_setup_screen.dart';
import 'local_widgets.dart';

/// The sandbox as a plain file manager: folders first, sizes and times quiet,
/// and the four actions (open, rename, delete, upload) behind the rows and the
/// bar. It starts in the sandbox home: `/root` for the guest runtimes, the
/// deployment's home directory on the desktop.
final class SandboxFilesScreen extends StatefulWidget {
  /// Creates the screen.
  const SandboxFilesScreen({super.key, required this.assistant});

  /// The local assistant whose sandbox is shown.
  final DshAssistant assistant;

  @override
  State<SandboxFilesScreen> createState() => _SandboxFilesScreenState();
}

enum _FilesProblem { unsupported, notInstalled, readFailed }

final class _SandboxFilesScreenState extends State<SandboxFilesScreen> {
  String _path = SandboxPaths.home;
  String? _root;
  LocalFileSystem? _files;
  List<LocalFileEntry>? _entries;
  _FilesProblem? _problem;
  String? _problemDetail;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  Future<void> _load() async {
    final model = AppScope.read(context);
    final controller = model.local;
    if (controller == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = _FilesProblem.unsupported;
      });
      return;
    }
    if (controller.phase == LocalPhase.unsupported) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = _FilesProblem.unsupported;
      });
      return;
    }
    try {
      // The runtime names its own sandbox root; `/root` is only the guest
      // default (the desktop runtime's home is an absolute host path).
      _root ??= controller.probe?.sandboxPath ?? SandboxPaths.home;
      if (_path == SandboxPaths.home && _root != SandboxPaths.home) {
        _path = _root!;
      }
      _files ??= await controller.files();
      final entries = await _files!.list(_path);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _problem = null;
        _problemDetail = null;
        _loading = false;
      });
    } on LocalRuntimeException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = error.code == 'environment_not_ready'
            ? _FilesProblem.notInstalled
            : _FilesProblem.readFailed;
        _problemDetail = error.detail ?? error.code;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = _FilesProblem.readFailed;
        _problemDetail = error.toString();
      });
    }
  }

  Future<void> _go(String path) async {
    if (path == _path) return;
    setState(() {
      _path = path;
      _entries = null;
      _loading = true;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: Column(
        children: [
          TopBar(
            leading: const LocalBackButton(),
            title: l10n.filesTitle,
            showBorder: true,
            actions: [
              if (_files != null && _problem == null)
                MoreMenu(
                  items: [
                    menuItem(
                      context,
                      value: 'folder',
                      icon: Icons.create_new_folder_outlined,
                      label: l10n.fileNewFolder,
                    ),
                    menuItem(
                      context,
                      value: 'upload',
                      icon: Icons.upload_file_outlined,
                      label: l10n.fileUpload,
                    ),
                  ],
                  onSelected: (value) {
                    switch (value) {
                      case 'folder':
                        unawaited(_newFolder());
                      case 'upload':
                        unawaited(_upload());
                    }
                  },
                ),
            ],
          ),
          Expanded(child: _body(context, l10n)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, AppLocalizations l10n) {
    final problem = _problem;
    if (problem != null) {
      final (title, body) = switch (problem) {
        _FilesProblem.unsupported => (
          l10n.localUnsupportedTitle,
          l10n.localUnsupported,
        ),
        _FilesProblem.notInstalled => (
          l10n.localNotInstalledNote,
          l10n.localNotInstalledBody,
        ),
        _FilesProblem.readFailed => (
          l10n.fileReadFailed,
          _problemDetail ?? l10n.localBody,
        ),
      };
      final state = EmptyState(
        title: title,
        body: body,
        action: switch (problem) {
          _FilesProblem.unsupported || _FilesProblem.notInstalled =>
            FilledButton(onPressed: _openSetup, child: Text(l10n.localSetup)),
          _FilesProblem.readFailed => FilledButton(
            onPressed: () {
              setState(() => _loading = true);
              unawaited(_load());
            },
            child: Text(l10n.retry),
          ),
        },
      );
      final root = _root ?? SandboxPaths.home;
      // A failed folder read must not strand the user with no way back to its
      // parent; keep the breadcrumb above the error.
      if (problem == _FilesProblem.readFailed && _path != root) {
        return Column(
          children: [
            _Breadcrumb(
              path: _path,
              root: root,
              onOpen: (path) => unawaited(_go(path)),
            ),
            Expanded(child: state),
          ],
        );
      }
      return state;
    }
    final entries = _entries;
    if (entries == null) {
      return const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return Column(
      children: [
        _Breadcrumb(
          path: _path,
          root: _root ?? SandboxPaths.home,
          onOpen: (path) => unawaited(_go(path)),
        ),
        if (_loading)
          const SizedBox(
            height: 1.5,
            child: LinearProgressIndicator(minHeight: 1.5),
          ),
        Expanded(
          child: entries.isEmpty
              ? EmptyState(title: l10n.filesTitle, body: l10n.filesEmpty)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                      DshSpace.xs,
                      DshSpace.xs,
                      DshSpace.xs,
                      DshSpace.xxl,
                    ),
                    itemCount: entries.length,
                    separatorBuilder: (context, index) => const Padding(
                      padding: EdgeInsets.symmetric(horizontal: DshSpace.md),
                      child: Hairline(),
                    ),
                    itemBuilder: (context, index) => _FileRow(
                      entry: entries[index],
                      onOpen: () => unawaited(_open(entries[index])),
                      onRename: () => unawaited(_rename(entries[index])),
                      onDelete: () => unawaited(_delete(entries[index])),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  void _openSetup() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => LocalSetupScreen(assistant: widget.assistant),
      ),
    );
  }

  Future<void> _open(LocalFileEntry entry) async {
    if (entry.isDirectory) {
      await _go(entry.path);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => LocalFileEditorScreen(
          assistant: widget.assistant,
          path: entry.path,
          name: entry.name,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _newFolder() async {
    final l10n = AppLocalizations.of(context);
    final files = _files;
    if (files == null) return;
    final name = await showDialog<String>(
      context: context,
      builder: (context) =>
          _NameDialog(title: l10n.fileNewFolder, label: l10n.fileFolderName),
    );
    if (name == null || !mounted) return;
    try {
      await files.createDirectory(SandboxPaths.join(_path, name));
      if (!mounted) return;
      showToast(context, l10n.fileFolderCreated);
      await _load();
    } on Object {
      if (mounted) showToast(context, l10n.fileSaveFailed);
    }
  }

  Future<void> _upload() async {
    final l10n = AppLocalizations.of(context);
    final files = _files;
    if (files == null) return;
    final String? source;
    try {
      source = (await openFile())?.path;
    } on Object {
      if (mounted) showToast(context, l10n.fileSaveFailed);
      return;
    }
    if (source == null || source.isEmpty || !mounted) return;
    try {
      await files.importFile(File(source), _path);
      if (!mounted) return;
      showToast(context, l10n.fileUploaded);
      await _load();
    } on Object {
      if (mounted) showToast(context, l10n.fileSaveFailed);
    }
  }

  Future<void> _rename(LocalFileEntry entry) async {
    final l10n = AppLocalizations.of(context);
    final files = _files;
    if (files == null) return;
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _NameDialog(
        title: l10n.fileRename,
        label: entry.isDirectory ? l10n.fileFolderName : l10n.fileName,
        initial: entry.name,
      ),
    );
    if (name == null || name == entry.name || !mounted) return;
    try {
      await files.rename(entry.path, SandboxPaths.join(_path, name));
      await _load();
    } on Object {
      if (mounted) showToast(context, l10n.fileSaveFailed);
    }
  }

  Future<void> _delete(LocalFileEntry entry) async {
    final l10n = AppLocalizations.of(context);
    final files = _files;
    if (files == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.fileDeleteTitle),
        content: Text(l10n.fileDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: DshColors.of(context).danger,
            ),
            child: Text(l10n.fileDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await files.delete(entry.path);
      await _load();
    } on Object {
      if (mounted) showToast(context, l10n.fileSaveFailed);
    }
  }
}

final class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({
    required this.path,
    required this.root,
    required this.onOpen,
  });

  final String path;
  final String root;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final segments = sandboxSegments(path, root: root);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        DshSpace.lg,
        DshSpace.xs,
        DshSpace.lg,
        DshSpace.xs,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.hairline)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _crumb(
              context,
              root,
              active: segments.isEmpty,
              onTap: () => onOpen(root),
            ),
            for (var index = 0; index < segments.length; index++) ...[
              Text(
                '/',
                style: DshType.mono(size: 11.5, color: colors.inkMuted),
              ),
              _crumb(
                context,
                segments[index],
                active: index == segments.length - 1,
                onTap: () =>
                    onOpen(sandboxPathOf(segments, index + 1, root: root)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _crumb(
    BuildContext context,
    String label, {
    required bool active,
    required VoidCallback onTap,
  }) {
    final colors = DshColors.of(context);
    return InkWell(
      onTap: active ? null : onTap,
      borderRadius: BorderRadius.circular(DshRadius.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DshSpace.xxs,
          vertical: 2,
        ),
        child: Text(
          label,
          style: DshType.mono(
            size: 11.5,
            color: active ? colors.ink : colors.inkSecondary,
          ),
        ),
      ),
    );
  }
}

final class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.entry,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  final LocalFileEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final meta = entry.isDirectory
        ? formatTime(entry.modified)
        : '${formatBytes(entry.size)} · ${formatTime(entry.modified)}';
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(DshRadius.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DshSpace.md,
          vertical: DshSpace.sm,
        ),
        child: Row(
          children: [
            Icon(
              entry.isDirectory
                  ? Icons.folder_outlined
                  : Icons.description_outlined,
              size: 18,
              color: entry.isDirectory ? colors.inkSecondary : colors.inkMuted,
            ),
            const SizedBox(width: DshSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 1),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DshType.mono(size: 11, color: colors.inkMuted),
                  ),
                ],
              ),
            ),
            MoreMenu(
              items: [
                menuItem(
                  context,
                  value: 'open',
                  icon: entry.isDirectory
                      ? Icons.folder_open_outlined
                      : Icons.open_in_new_rounded,
                  label: l10n.fileOpen,
                ),
                menuItem(
                  context,
                  value: 'rename',
                  icon: Icons.edit_outlined,
                  label: l10n.fileRename,
                ),
                menuItem(
                  context,
                  value: 'delete',
                  icon: Icons.delete_outline_rounded,
                  label: l10n.fileDelete,
                  destructive: true,
                ),
              ],
              onSelected: (value) {
                switch (value) {
                  case 'open':
                    onOpen();
                  case 'rename':
                    onRename();
                  case 'delete':
                    onDelete();
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

final class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.label, this.initial});

  final String title;
  final String label;
  final String? initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

final class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _name => _controller.text.trim();

  bool get _valid {
    final name = _name;
    if (name.isEmpty || name == '.' || name == '..') return false;
    return !name.contains('/') && !name.contains('\u0000');
  }

  void _submit() {
    if (!_valid) return;
    Navigator.of(context).pop(_name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        autocorrect: false,
        enableSuggestions: false,
        style: DshType.sans(size: 15),
        decoration: InputDecoration(labelText: widget.label),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(onPressed: _valid ? _submit : null, child: Text(l10n.save)),
      ],
    );
  }
}
