// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/app_model.dart';
import '../../theme/tokens.dart';
import '../format.dart';
import '../widgets/controls.dart';
import '../widgets/disclosure.dart';
import '../widgets/inputs.dart';
import 'sheet_parts.dart';

/// The direct form: paste the URL `dsh web` printed, watch it being probed,
/// then save the origin and its launch token. The token is never rendered in
/// full; the form only says whether one was found, shortened.
final class DirectAddSheet extends StatefulWidget {
  /// Creates the sheet.
  const DirectAddSheet({super.key, required this.model});

  /// The app model the assistant is added to.
  final AppModel model;

  @override
  State<DirectAddSheet> createState() => _DirectAddSheetState();
}

final class _DirectAddSheetState extends State<DirectAddSheet> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _name = TextEditingController();

  Timer? _debounce;
  int _generation = 0;
  DirectAddress? _address;
  DirectProbeResult? _result;
  bool _probing = false;
  String? _fieldError;
  bool _labelEdited = false;
  bool _submitting = false;
  String? _saveError;

  @override
  void dispose() {
    _debounce?.cancel();
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  void _onUrlChanged(String _) {
    _debounce?.cancel();
    final generation = ++_generation;
    setState(() {
      _address = null;
      _result = null;
      _probing = false;
      _fieldError = null;
    });
    if (_url.text.trim().isEmpty) return;
    _debounce = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(_probe(generation)),
    );
  }

  Future<void> _probe(int generation) async {
    final l10n = AppLocalizations.of(context);
    final raw = _url.text.trim();
    final DirectAddress address;
    try {
      address = parseDirectAddress(raw);
    } on DirectAddressException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _fieldError = _problemSentence(l10n, error.problem));
      return;
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _address = address;
      _result = null;
      _probing = true;
      _fieldError = null;
    });
    if (!_labelEdited) _name.text = address.origin.host;
    late final DirectProbeResult result;
    try {
      result = await widget.model.probeDirect(raw);
    } on DirectAddressException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _probing = false;
        _fieldError = _problemSentence(l10n, error.problem);
      });
      return;
    } on Object catch (error) {
      result = DirectProbeResult(
        reachable: false,
        isHarness: false,
        latency: Duration.zero,
        failure: DirectProbeFailure.unknown,
        detail: error.toString(),
      );
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _probing = false;
      _result = result;
    });
  }

  static String _problemSentence(
    AppLocalizations l10n,
    DirectProblem problem,
  ) => switch (problem) {
    DirectProblem.empty => l10n.inviteEmpty,
    DirectProblem.missingToken => l10n.directTokenMissing,
    DirectProblem.notAnAddress ||
    DirectProblem.unsupportedScheme ||
    DirectProblem.missingHost ||
    DirectProblem.badAddress => l10n.directInvalid,
  };

  Future<void> _paste() async {
    final l10n = AppLocalizations.of(context);
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      if (mounted) showToast(context, l10n.clipboardEmpty);
      return;
    }
    _url.text = text;
    _onUrlChanged(text);
  }

  Future<void> _submit() async {
    final address = _address;
    if (address == null || _submitting) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _submitting = true;
      _saveError = null;
    });
    try {
      final typed = _name.text.trim();
      final assistant = await widget.model.addDirectAssistant(
        origin: address.origin,
        label: typed.isEmpty ? address.origin.host : typed,
        token: address.token,
      );
      if (mounted) Navigator.of(context).pop(assistant);
    } on Object {
      if (mounted) {
        setState(() {
          _submitting = false;
          _saveError = l10n.saveFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    return SheetBody(
      onClose: _submitting ? null : () => Navigator.of(context).pop(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.directTitle,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: DshSpace.xs),
          Text(l10n.directBody, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: DshSpace.xl),
          LabeledField(
            label: l10n.directUrlLabel,
            child: TextField(
              controller: _url,
              minLines: 1,
              maxLines: 2,
              keyboardType: TextInputType.url,
              style: DshType.mono(size: 13, color: colors.ink),
              onChanged: _onUrlChanged,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(hintText: l10n.directUrlHint),
            ),
          ),
          const SizedBox(height: DshSpace.xs),
          Wrap(
            spacing: DshSpace.xs,
            runSpacing: DshSpace.xs,
            children: [
              SheetActionButton(
                icon: Icons.content_paste_rounded,
                label: l10n.pasteClipboard,
                onPressed: _paste,
              ),
            ],
          ),
          if (_fieldError != null)
            _StatusLine(
              icon: Icons.error_outline_rounded,
              color: colors.danger,
              text: _fieldError!,
            ),
          if (_probing)
            _StatusLine(
              icon: Icons.radar_rounded,
              color: colors.inkSecondary,
              text: l10n.directProbing,
              busy: true,
            ),
          if (!_probing && _result != null)
            _ProbeLine(result: _result!, address: _address, l10n: l10n),
          const SizedBox(height: DshSpace.lg),
          LabeledField(
            label: l10n.fieldName,
            child: TextField(
              controller: _name,
              textInputAction: TextInputAction.done,
              style: DshType.sans(size: 15, color: colors.ink),
              onChanged: (_) => _labelEdited = true,
              decoration: InputDecoration(hintText: l10n.nameHint),
            ),
          ),
          if (_saveError != null)
            Padding(
              padding: const EdgeInsets.only(top: DshSpace.sm),
              child: Text(
                _saveError!,
                style: DshType.sans(size: 12.5, color: colors.danger),
              ),
            ),
          const SizedBox(height: DshSpace.xl),
          FilledButton(
            onPressed: _address == null || _submitting ? null : _submit,
            child: Text(l10n.directAdd),
          ),
          Disclosure(
            key: const ValueKey('direct-add-details'),
            title: l10n.details,
            child: Text(
              l10n.directServerHelp,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.inkMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// One line of feedback under the URL field: probing, the answer, or the
/// launch-token note.
final class _ProbeLine extends StatelessWidget {
  const _ProbeLine({
    required this.result,
    required this.address,
    required this.l10n,
  });

  final DirectProbeResult result;
  final DirectAddress? address;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final token = address?.token;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (result.reachable && result.isHarness)
          _StatusLine(
            icon: Icons.check_circle_rounded,
            color: colors.accent,
            text: l10n.directFound(formatLatency(result.latency)),
          )
        else if (result.reachable)
          _StatusLine(
            icon: Icons.help_outline_rounded,
            color: colors.relay,
            text: l10n.directFoundUnknown,
          )
        else
          _StatusLine(
            icon: Icons.error_outline_rounded,
            color: colors.danger,
            text: failureSentence(l10n, _failureOf(result.failure)),
          ),
        if (token != null)
          _StatusLine(
            icon: Icons.key_rounded,
            color: colors.inkSecondary,
            text: l10n.directTokenStored,
            trailing: Text(
              maskedToken(token),
              style: DshType.mono(size: 11.5, color: colors.inkMuted),
            ),
          )
        else
          _StatusLine(
            icon: Icons.key_off_rounded,
            color: colors.inkMuted,
            text: l10n.directTokenMissing,
          ),
      ],
    );
  }

  static SessionFailure _failureOf(DirectProbeFailure? failure) =>
      switch (failure) {
        DirectProbeFailure.timeout => SessionFailure.hostTimeout,
        DirectProbeFailure.tlsRejected => SessionFailure.tlsRejected,
        DirectProbeFailure.unreachable ||
        DirectProbeFailure.notHttp ||
        DirectProbeFailure.unknown ||
        null => SessionFailure.hostUnreachable,
      };
}

final class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.icon,
    required this.color,
    required this.text,
    this.busy = false,
    this.trailing,
  });

  final IconData icon;
  final Color color;
  final String text;
  final bool busy;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: DshSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (busy)
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.6, color: color),
            )
          else
            Icon(icon, size: 14, color: color),
          const SizedBox(width: DshSpace.xs - 2),
          Expanded(
            child: Text(
              text,
              style: DshType.sans(size: 12, color: color, height: 1.35),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: DshSpace.xs),
            trailing!,
          ],
        ],
      ),
    );
  }
}
