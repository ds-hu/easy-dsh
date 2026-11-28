// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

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

/// What the sheet returns once a server was added.
typedef AddedServer = ({SavedServer server, bool connect});

/// Asks for an address, a name and, once saved, shows the device's public key
/// before the first connection.
final class AddServerSheet extends StatefulWidget {
  /// Creates the sheet.
  const AddServerSheet({super.key, required this.model});

  /// The app model the server is added to.
  final AppModel model;

  @override
  State<AddServerSheet> createState() => _AddServerSheetState();
}

final class _AddServerSheetState extends State<AddServerSheet> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _tunnelPort = TextEditingController(
    text: '$defaultTunnelPort',
  );
  final TextEditingController _localPort = TextEditingController(
    text: '$defaultForwardedPort',
  );

  Timer? _debounce;
  AddressInfo? _recognised;
  SavedServer? _added;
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

  Future<void> _submit() async {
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
      final server = await widget.model.addServer(
        address: invite.address,
        label: invite.label ?? _name.text,
        tunnelPort: tunnelPort,
        forwardedPort: localPort,
      );
      if (mounted) setState(() => _added = server);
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
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            DshSpace.xl,
            DshSpace.xs,
            DshSpace.xl,
            DshSpace.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: DshColors.of(context).hairline,
                    borderRadius: BorderRadius.circular(DshRadius.pill),
                  ),
                ),
              ),
              const SizedBox(height: DshSpace.lg),
              if (_added == null) _buildForm(context) else _buildKey(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final recognised = _recognised;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.addTitle, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: DshSpace.xs),
        Text(l10n.addBody, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: DshSpace.xl),
        LabeledField(
          label: l10n.fieldAddress,
          child: TextField(
            controller: _address,
            autofocus: false,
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
            _SmallButton(
              icon: Icons.content_paste_rounded,
              label: l10n.pasteClipboard,
              onPressed: _paste,
            ),
            if (Capabilities.cameraScanner)
              _SmallButton(
                icon: Icons.qr_code_scanner_rounded,
                label: l10n.scanQr,
                onPressed: _scan,
              ),
            if (Capabilities.desktop)
              _SmallButton(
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
          onPressed: _busy ? null : _submit,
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
    final server = _added!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.keyTitle, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: DshSpace.xs),
        Text(l10n.keyBody, style: Theme.of(context).textTheme.bodySmall),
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
                    server.publicKey,
                    style: DshType.mono(
                      size: 12.5,
                      color: colors.ink,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
              CopyIconButton(
                text: server.publicKey,
                copiedMessage: l10n.copied,
                tooltip: l10n.copyKey,
              ),
            ],
          ),
        ),
        const SizedBox(height: DshSpace.xl),
        FilledButton(
          onPressed: () =>
              Navigator.of(context)
                  .pop<AddedServer>((server: server, connect: true)),
          child: Text(l10n.connectNow),
        ),
        const SizedBox(height: DshSpace.xs),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: server.publicKey),
                  );
                  if (context.mounted) showToast(context, l10n.copied);
                },
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: Text(l10n.copyKeyShort),
              ),
            ),
            const SizedBox(width: DshSpace.xs),
            Expanded(
              child: TextButton(
                onPressed: () =>
                    Navigator.of(context)
                        .pop<AddedServer>((server: server, connect: false)),
                child: Text(l10n.later),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

final class _SmallButton extends StatelessWidget {
  const _SmallButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: DshSpace.sm + 2),
        textStyle: DshType.sans(size: 12.5, weight: FontWeight.w500),
        foregroundColor: colors.inkSecondary,
      ),
    );
  }
}
