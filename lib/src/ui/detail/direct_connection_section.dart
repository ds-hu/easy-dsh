// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../widgets/inputs.dart';
import '../widgets/surface.dart';

/// The direct assistant's connection facts: the origin and the launch token,
/// both stored beside the assistant and both replaceable by pasting the URL
/// `dsh web` printed again. The token is only ever shown shortened.
final class DirectConnectionSection extends StatelessWidget {
  /// Creates the section.
  const DirectConnectionSection({super.key, required this.assistant});

  /// The direct assistant; [assistant.direct] must be set.
  final DshAssistant assistant;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final link = assistant.direct!;
    final token = link.token;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          l10n.sectionConnection,
          trailing: IconButton(
            onPressed: () => _editAddress(context, link),
            tooltip: l10n.directEditOrigin,
            iconSize: 18,
            icon: const Icon(Icons.edit_outlined),
          ),
        ),
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.xxs,
          ),
          borderRadius: DshRadius.control,
          child: DetailRows(
            rows: [
              DetailRow(
                label: l10n.directEditOrigin,
                value: link.authority,
                mono: true,
              ),
              DetailRow(
                label: l10n.directEditToken,
                value: token == null ? l10n.valueNone : maskedToken(token),
                mono: token != null,
                valueColor: token == null ? colors.inkMuted : null,
                trailing: token == null
                    ? null
                    : Text(
                        l10n.valueStored,
                        style: DshType.sans(size: 11, color: colors.inkMuted),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editAddress(BuildContext context, DirectLink link) async {
    final model = AppScope.read(context);
    final replacement = await showDialog<DirectAddress>(
      context: context,
      builder: (context) => _DirectAddressDialog(initial: link),
    );
    if (replacement == null) return;
    await model.updateDirect(
      assistant,
      origin: replacement.origin,
      token: replacement.token ?? link.token,
    );
  }
}

final class _DirectAddressDialog extends StatefulWidget {
  const _DirectAddressDialog({required this.initial});

  final DirectLink initial;

  @override
  State<_DirectAddressDialog> createState() => _DirectAddressDialogState();
}

final class _DirectAddressDialogState extends State<_DirectAddressDialog> {
  late final TextEditingController _url = TextEditingController(
    text: widget.initial.origin.toString(),
  );
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _submit() {
    final l10n = AppLocalizations.of(context);
    try {
      final address = parseDirectAddress(_url.text);
      Navigator.of(context).pop(address);
    } on DirectAddressException catch (error) {
      setState(() {
        _error = switch (error.problem) {
          DirectProblem.empty => l10n.inviteEmpty,
          DirectProblem.missingToken => l10n.directTokenMissing,
          DirectProblem.notAnAddress ||
          DirectProblem.unsupportedScheme ||
          DirectProblem.missingHost ||
          DirectProblem.badAddress => l10n.directInvalid,
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    return AlertDialog(
      title: Text(l10n.directEditOrigin),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LabeledField(
            label: l10n.directUrlLabel,
            child: TextField(
              controller: _url,
              autofocus: true,
              minLines: 1,
              maxLines: 2,
              keyboardType: TextInputType.url,
              style: DshType.mono(size: 13, color: colors.ink),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(hintText: l10n.directUrlHint),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: DshSpace.xs),
            Text(
              _error!,
              style: DshType.sans(size: 12.5, color: colors.danger),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(onPressed: _submit, child: Text(l10n.save)),
      ],
    );
  }
}
