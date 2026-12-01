// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../platform/capabilities.dart';
import '../../state/app_model.dart';
import '../../theme/tokens.dart';
import '../format.dart';
import '../widgets/controls.dart';
import '../widgets/inputs.dart';
import '../widgets/surface.dart';
import 'qr_image.dart';
import 'scan_screen.dart';
import 'sheet_parts.dart';

/// What the add sheet hands back to the book screen.
sealed class AddAssistantOutcome {
  const AddAssistantOutcome();
}

/// The user picked the local deployment; the caller pushes its setup screen,
/// which owns creating the assistant.
final class AddLocalRequested extends AddAssistantOutcome {
  /// Creates the request.
  const AddLocalRequested();
}

/// The user picked the direct mode; the caller opens the direct form.
final class AddDirectRequested extends AddAssistantOutcome {
  /// Creates the request.
  const AddDirectRequested();
}

/// A plugin assistant was saved, and its key may be shown before connecting.
final class AddedPluginAssistant extends AddAssistantOutcome {
  /// Creates the outcome.
  const AddedPluginAssistant({required this.assistant, required this.connect});

  /// The saved assistant.
  final DshAssistant assistant;

  /// Whether to connect right away.
  final bool connect;
}

/// The three-question add flow: where the Harness runs, how to reach it, then
/// either the local setup screen, the direct form, or the plugin address form
/// with its device key.
final class AddAssistantSheet extends StatefulWidget {
  /// Creates the sheet.
  const AddAssistantSheet({super.key, required this.model});

  /// The app model the assistant is added to.
  final AppModel model;

  @override
  State<AddAssistantSheet> createState() => _AddAssistantSheetState();
}

enum _AddStep { where, how, plugin, key }

final class _AddAssistantSheetState extends State<AddAssistantSheet> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _tunnelPort = TextEditingController(
    text: '$defaultTunnelPort',
  );
  final TextEditingController _localPort = TextEditingController(
    text: '$defaultForwardedPort',
  );

  _AddStep _step = _AddStep.where;
  Timer? _debounce;
  AddressInfo? _recognised;
  DshAssistant? _added;
  String? _error;
  bool _advanced = false;
  bool _busy = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _address.dispose();
    _name.dispose();
    _tunnelPort.dispose();
    _localPort.dispose();
    super.dispose();
  }

  void _goTo(_AddStep step) => setState(() => _step = step);

  void _onAddressChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _recognise);
  }

  void _recognise() {
    if (!mounted) return;
    final text = _address.text.trim();
    if (text.length < 16) {
      if (_recognised != null) setState(() => _recognised = null);
      return;
    }
    try {
      final info = widget.model.inspect(text);
      setState(() => _recognised = info);
    } on Object {
      setState(() => _recognised = null);
    }
  }

  Future<void> _paste() async {
    final l10n = AppLocalizations.of(context);
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      if (mounted) showToast(context, l10n.clipboardEmpty);
      return;
    }
    _address.text = text;
    _recognise();
  }

  Future<void> _scan() async {
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (context) => const ScanScreen()),
    );
    if (value == null || !mounted) return;
    _address.text = value;
    _recognise();
  }

  Future<void> _importImage() async {
    final l10n = AppLocalizations.of(context);
    try {
      final value = await pickAndDecodeQr();
      if (value == null || !mounted) return;
      _address.text = value;
      _recognise();
    } on QrImageException catch (error) {
      if (!mounted) return;
      showToast(
        context,
        error.problem == QrImageProblem.unreadable
            ? l10n.imageUnreadable
            : l10n.imageNoAddress,
      );
    }
  }

  Future<void> _submitPlugin() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final tunnelPort = _parsePort(_tunnelPort, allowZero: false);
    final localPort = _parsePort(_localPort, allowZero: true);
    if (tunnelPort == null || localPort == null) {
      setState(() => _error = l10n.invalidPort);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final invite = Invite.parse(_address.text);
      widget.model.inspect(invite.address);
      final assistant = await widget.model.addPluginAssistant(
        address: invite.address,
        label: invite.label ?? _name.text,
        tunnelPort: tunnelPort,
        forwardedPort: localPort,
      );
      if (mounted) {
        setState(() {
          _added = assistant;
          _step = _AddStep.key;
        });
      }
    } on InviteException catch (error) {
      if (mounted) setState(() => _error = _inviteMessage(l10n, error.problem));
    } on TunnelOpenException catch (error) {
      if (mounted) {
        setState(() => _error = failureSentence(l10n, error.failure));
      }
    } on Object {
      if (mounted) setState(() => _error = l10n.saveFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static int? _parsePort(
    TextEditingController controller, {
    required bool allowZero,
  }) {
    final value = int.tryParse(controller.text.trim());
    if (value == null) return null;
    final minimum = allowZero ? 0 : 1;
    if (value < minimum || value > 65535) return null;
    return value;
  }

  static String _inviteMessage(AppLocalizations l10n, InviteProblem problem) =>
      switch (problem) {
        InviteProblem.empty => l10n.inviteEmpty,
        InviteProblem.noAddress => l10n.inviteNoAddress,
        InviteProblem.malformed => l10n.inviteMalformed,
      };

  @override
  Widget build(BuildContext context) {
    return SheetBody(
      onClose: _busy ? null : () => Navigator.of(context).pop(),
      child: switch (_step) {
        _AddStep.where => _buildWhere(context),
        _AddStep.how => _buildHow(context),
        _AddStep.plugin => _buildPluginForm(context),
        _AddStep.key => _buildKey(context),
      },
    );
  }

  Widget _buildWhere(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(title: l10n.addTitle, body: l10n.addBody),
        const SizedBox(height: DshSpace.xl),
        _ChoiceTile(
          icon: Icons.terminal_rounded,
          title: l10n.addLocal,
          body: l10n.addLocalBody,
          onTap: () => Navigator.of(context).pop(const AddLocalRequested()),
        ),
        const SizedBox(height: DshSpace.xs),
        _ChoiceTile(
          icon: Icons.cloud_outlined,
          title: l10n.addRemote,
          body: l10n.addRemoteBody,
          onTap: () => _goTo(_AddStep.how),
        ),
      ],
    );
  }

  Widget _buildHow(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _BackRow(onPressed: () => _goTo(_AddStep.where)),
        const SizedBox(height: DshSpace.sm),
        _Heading(title: l10n.addTitle, body: l10n.addRemoteBody),
        const SizedBox(height: DshSpace.xl),
        _ChoiceTile(
          icon: Icons.hub_outlined,
          title: l10n.addViaPlugin,
          body: l10n.addViaPluginBody,
          onTap: () => _goTo(_AddStep.plugin),
        ),
        const SizedBox(height: DshSpace.xs),
        _ChoiceTile(
          icon: Icons.link_rounded,
          title: l10n.addDirect,
          body: l10n.addDirectBody,
          onTap: () => Navigator.of(context).pop(const AddDirectRequested()),
        ),
      ],
    );
  }

  Widget _buildPluginForm(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final recognised = _recognised;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _BackRow(onPressed: () => _goTo(_AddStep.how)),
        const SizedBox(height: DshSpace.sm),
        _Heading(title: l10n.addTitle, body: l10n.addBody),
        const SizedBox(height: DshSpace.xl),
        LabeledField(
          label: l10n.fieldAddress,
          child: TextField(
            controller: _address,
            minLines: 1,
            maxLines: 3,
            keyboardType: TextInputType.visiblePassword,
            style: DshType.mono(size: 13, color: colors.ink),
            onChanged: _onAddressChanged,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: l10n.addHint),
          ),
        ),
        if (recognised != null)
          Padding(
            padding: const EdgeInsets.only(top: DshSpace.xs),
            child: Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  size: 14,
                  color: colors.accent,
                ),
                const SizedBox(width: DshSpace.xxs + 2),
                Expanded(
                  child: Text(
                    l10n.serverKeyRecognised(shortKey(recognised.publicKey)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DshType.sans(size: 12, color: colors.accent),
                  ),
                ),
              ],
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: DshSpace.sm),
            child: Text(
              _error!,
              style: DshType.sans(size: 12.5, color: colors.danger),
            ),
          ),
        const SizedBox(height: DshSpace.sm),
        Wrap(
          spacing: DshSpace.xs,
          runSpacing: DshSpace.xs,
          children: [
            SheetActionButton(
              icon: Icons.content_paste_rounded,
              label: l10n.pasteClipboard,
              onPressed: _paste,
            ),
            if (Capabilities.cameraScanner)
              SheetActionButton(
                icon: Icons.qr_code_scanner_rounded,
                label: l10n.scanQr,
                onPressed: _scan,
              ),
            if (Capabilities.desktop)
              SheetActionButton(
                icon: Icons.image_outlined,
                label: l10n.importImage,
                onPressed: _importImage,
              ),
          ],
        ),
        const SizedBox(height: DshSpace.xl),
        LabeledField(
          label: l10n.fieldName,
          child: TextField(
            controller: _name,
            textInputAction: TextInputAction.done,
            style: DshType.sans(size: 15, color: colors.ink),
            decoration: InputDecoration(hintText: l10n.nameHint),
          ),
        ),
        const SizedBox(height: DshSpace.lg),
        InkWell(
          onTap: () => setState(() => _advanced = !_advanced),
          borderRadius: BorderRadius.circular(DshRadius.chip),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: DshSpace.xs),
            child: Row(
              children: [
                Text(
                  l10n.advanced,
                  style: DshType.sans(
                    size: 12.5,
                    weight: FontWeight.w500,
                    color: colors.inkSecondary,
                  ),
                ),
                const SizedBox(width: DshSpace.xxs),
                Icon(
                  _advanced
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                  color: colors.inkSecondary,
                ),
              ],
            ),
          ),
        ),
        if (_advanced) ...[
          const SizedBox(height: DshSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: LabeledField(
                  label: l10n.fieldTunnelPort,
                  child: TextField(
                    controller: _tunnelPort,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: DshType.mono(size: 14, color: colors.ink),
                  ),
                ),
              ),
              const SizedBox(width: DshSpace.sm),
              Expanded(
                child: LabeledField(
                  label: l10n.fieldLocalPort,
                  hint: l10n.notePorts,
                  child: TextField(
                    controller: _localPort,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: DshType.mono(size: 14, color: colors.ink),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: DshSpace.xl),
        FilledButton(
          onPressed: _busy ? null : _submitPlugin,
          child: _busy
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.inkMuted,
                      ),
                    ),
                    const SizedBox(width: DshSpace.sm),
                    Text(l10n.validating),
                  ],
                )
              : Text(l10n.addAndConnect),
        ),
      ],
    );
  }

  Widget _buildKey(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final assistant = _added!;
    final publicKey = assistant.plugin!.publicKey;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(title: l10n.keyTitle, body: l10n.keyBody),
        const SizedBox(height: DshSpace.lg),
        Panel(
          padding: const EdgeInsets.fromLTRB(
            DshSpace.md,
            DshSpace.xs,
            DshSpace.xxs,
            DshSpace.md,
          ),
          borderRadius: DshRadius.control,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: DshSpace.sm),
                  child: SelectableText(
                    publicKey,
                    style: DshType.mono(
                      size: 12.5,
                      color: colors.ink,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
              CopyIconButton(
                text: publicKey,
                copiedMessage: l10n.copied,
                tooltip: l10n.copyKey,
              ),
            ],
          ),
        ),
        const SizedBox(height: DshSpace.xl),
        FilledButton(
          onPressed: () => Navigator.of(context)
              .pop(AddedPluginAssistant(assistant: assistant, connect: true)),
          child: Text(l10n.connectNow),
        ),
        const SizedBox(height: DshSpace.xs),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: publicKey));
                  if (context.mounted) showToast(context, l10n.copied);
                },
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: Text(l10n.copyKeyShort),
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            Expanded(
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(
                  AddedPluginAssistant(assistant: assistant, connect: false),
                ),
                child: Text(l10n.later),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The title and one-line explanation at the top of a step.
final class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: DshSpace.xs),
        Text(body, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// A quiet back affordance above a step that has a parent.
final class _BackRow extends StatelessWidget {
  const _BackRow({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.arrow_back_rounded, size: 18),
        label: Text(l10n.back),
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: DshSpace.xs),
          foregroundColor: DshColors.of(context).inkSecondary,
        ),
      ),
    );
  }
}

/// One destination in the chooser: an icon, a name and what it means.
final class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DshRadius.control),
      child: Panel(
        padding: const EdgeInsets.all(DshSpace.md),
        borderRadius: DshRadius.control,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.raised,
                borderRadius: BorderRadius.circular(DshRadius.chip),
                border: Border.all(color: colors.hairline),
              ),
              child: Icon(icon, size: 20, color: colors.inkSecondary),
            ),
            const SizedBox(width: DshSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(body, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            Icon(Icons.chevron_right_rounded, size: 18, color: colors.inkMuted),
          ],
        ),
      ),
    );
  }
}
