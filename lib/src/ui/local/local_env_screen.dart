// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/local_controller.dart';
import '../../local/runtime.dart';
import '../../state/app_model.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../widgets/controls.dart';
import '../widgets/empty_state.dart';
import '../widgets/inputs.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';
import 'local_format.dart';
import 'local_setup_screen.dart';
import 'local_widgets.dart';

/// The `KEY=VALUE` pairs passed to `dsh web` on top of the runtime's own
/// environment. The list is edited here and saved through the model, so the
/// controller and the book always carry the same configuration.
final class LocalEnvScreen extends StatelessWidget {
  /// Creates the screen.
  const LocalEnvScreen({super.key, required this.assistant});

  /// The local assistant whose environment is edited.
  final DshAssistant assistant;

  @override
  Widget build(BuildContext context) {
    final model = AppScope.of(context);
    final l10n = AppLocalizations.of(context);
    final controller = model.local;
    return Scaffold(
      body: Column(
        children: [
          TopBar(
            leading: const LocalBackButton(),
            title: l10n.envTitle,
            showBorder: true,
          ),
          Expanded(child: _body(context, model, l10n, controller)),
        ],
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppModel model,
    AppLocalizations l10n,
    LocalController? controller,
  ) {
    if (controller == null) {
      return EmptyState(
        title: l10n.localUnsupportedTitle,
        body: l10n.localUnsupported,
        action: FilledButton(
          onPressed: () => _openSetup(context),
          child: Text(l10n.localSetup),
        ),
      );
    }
    if (controller.phase == LocalPhase.unsupported) {
      return EmptyState(
        title: l10n.localUnsupportedTitle,
        body: l10n.localUnsupported,
      );
    }
    final variables = controller.config.env;
    final editable = !controller.busy;
    if (variables.isEmpty) {
      return EmptyState(
        title: l10n.envTitle,
        body: l10n.envEmpty,
        action: FilledButton.icon(
          onPressed: editable ? () => _add(context, model, controller) : null,
          icon: const Icon(Icons.add_rounded, size: 20),
          label: Text(l10n.envAdd),
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              DshSpace.lg,
              0,
              DshSpace.lg,
              DshSpace.md,
            ),
            children: [
              SectionLabel(l10n.envTitle),
              Panel(
                padding: const EdgeInsets.symmetric(
                  horizontal: DshSpace.md,
                  vertical: DshSpace.xxs,
                ),
                borderRadius: DshRadius.control,
                child: Column(
                  children: [
                    for (var index = 0; index < variables.length; index++) ...[
                      if (index > 0) const Hairline(),
                      _EnvRow(
                        variable: variables[index],
                        enabled: editable,
                        onEdit: () => _edit(context, model, controller, index),
                        onDelete: () =>
                            _delete(context, model, controller, index),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: DshSpace.sm),
              Text(
                l10n.envSecretHint,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: DshColors.of(context).inkMuted),
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              DshSpace.lg,
              DshSpace.xs,
              DshSpace.lg,
              DshSpace.md,
            ),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: editable
                    ? () => _add(context, model, controller)
                    : null,
                icon: const Icon(Icons.add_rounded, size: 20),
                label: Text(l10n.envAdd),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _openSetup(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => LocalSetupScreen(assistant: assistant),
      ),
    );
  }

  Future<void> _add(
    BuildContext context,
    AppModel model,
    LocalController controller,
  ) async {
    final l10n = AppLocalizations.of(context);
    final names = {for (final variable in controller.config.env) variable.name};
    final variable = await showDialog<EnvVar>(
      context: context,
      builder: (context) => _EnvDialog(title: l10n.envAdd, names: names),
    );
    if (variable == null || !context.mounted) return;
    await _save(model, controller, [...controller.config.env, variable]);
  }

  Future<void> _edit(
    BuildContext context,
    AppModel model,
    LocalController controller,
    int index,
  ) async {
    final l10n = AppLocalizations.of(context);
    final variables = controller.config.env;
    final names = {
      for (var other = 0; other < variables.length; other++)
        if (other != index) variables[other].name,
    };
    final variable = await showDialog<EnvVar>(
      context: context,
      builder: (context) => _EnvDialog(
        title: l10n.envEdit,
        initial: variables[index],
        names: names,
      ),
    );
    if (variable == null || !context.mounted) return;
    final next = [...variables];
    next[index] = variable;
    await _save(model, controller, next);
  }

  Future<void> _delete(
    BuildContext context,
    AppModel model,
    LocalController controller,
    int index,
  ) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.envDeleteTitle),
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
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final next = [...controller.config.env]..removeAt(index);
    await _save(model, controller, next);
  }

  Future<void> _save(
    AppModel model,
    LocalController controller,
    List<EnvVar> env,
  ) => model.saveLocalConfig(controller.config.copyWith(env: env));
}

/// The variables the environment owns; the app never passes a user value for
/// these. `EnvVar.validateName` knows the first three; the rest are listed
/// here so the form can say so before a value is written.
const Set<String> _reservedNames = {
  'PATH',
  'HOME',
  'DSH_HOME',
  'TMPDIR',
  'LANG',
  'TERM',
};

bool _isReserved(String name) =>
    _reservedNames.contains(name) || name.startsWith('PROOT_');

final class _EnvRow extends StatelessWidget {
  const _EnvRow({
    required this.variable,
    required this.enabled,
    required this.onEdit,
    required this.onDelete,
  });

  final EnvVar variable;
  final bool enabled;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = DshColors.of(context);
    final reserved = _isReserved(variable.name);
    final interactive = enabled && !reserved;
    return InkWell(
      onTap: interactive ? onEdit : null,
      borderRadius: BorderRadius.circular(DshRadius.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DshSpace.sm + 2),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    variable.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DshType.mono(
                      size: 13,
                      weight: FontWeight.w500,
                      color: reserved ? colors.inkMuted : colors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    reserved
                        ? l10n.envReserved
                        : shortenMiddle(variable.value, max: 44),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DshType.mono(
                      size: 11.5,
                      color: reserved ? colors.inkMuted : colors.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (interactive)
              MoreMenu(
                items: [
                  menuItem(
                    context,
                    value: 'delete',
                    icon: Icons.delete_outline_rounded,
                    label: l10n.delete,
                    destructive: true,
                  ),
                ],
                onSelected: (value) {
                  if (value == 'delete') onDelete();
                },
              ),
          ],
        ),
      ),
    );
  }
}

final class _EnvDialog extends StatefulWidget {
  const _EnvDialog({required this.title, this.initial, required this.names});

  final String title;
  final EnvVar? initial;
  final Set<String> names;

  @override
  State<_EnvDialog> createState() => _EnvDialogState();
}

final class _EnvDialogState extends State<_EnvDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late final TextEditingController _value = TextEditingController(
    text: widget.initial?.value ?? '',
  );
  late final FocusNode _valueFocus = FocusNode();
  bool _nameTouched = false;
  bool _valueTouched = false;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    _valueFocus.dispose();
    super.dispose();
  }

  String get _trimmedName => _name.text.trim();

  bool get _valid {
    final name = _trimmedName;
    if (name.isEmpty || _isReserved(name)) return false;
    if (EnvVar.validateName(name) != null) return false;
    if (widget.names.contains(name)) return false;
    return EnvVar.validateValue(_value.text) == null;
  }

  String? _nameError(AppLocalizations l10n) {
    if (!_nameTouched && _trimmedName.isEmpty) return null;
    final name = _trimmedName;
    if (name.isEmpty) return l10n.envInvalidName;
    if (_isReserved(name)) return l10n.envReserved;
    if (EnvVar.validateName(name) != null) return l10n.envInvalidName;
    if (widget.names.contains(name)) return l10n.envDuplicate;
    return null;
  }

  String? _valueError(AppLocalizations l10n) {
    if (!_valueTouched) return null;
    if (EnvVar.validateValue(_value.text) != null) return l10n.envInvalidValue;
    return null;
  }

  void _submit() {
    if (!_valid) return;
    Navigator.of(context).pop(EnvVar(name: _trimmedName, value: _value.text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LabeledField(
              label: l10n.envName,
              child: TextField(
                controller: _name,
                autofocus: true,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                style: DshType.mono(size: 14),
                decoration: InputDecoration(errorText: _nameError(l10n)),
                onChanged: (_) => setState(() => _nameTouched = true),
                onSubmitted: (_) => _valueFocus.requestFocus(),
              ),
            ),
            const SizedBox(height: DshSpace.md),
            LabeledField(
              label: l10n.envValue,
              hint: l10n.envSecretHint,
              child: TextField(
                controller: _value,
                focusNode: _valueFocus,
                autocorrect: false,
                enableSuggestions: false,
                style: DshType.mono(size: 14),
                decoration: InputDecoration(errorText: _valueError(l10n)),
                onChanged: (_) => setState(() => _valueTouched = true),
                onSubmitted: (_) => _submit(),
              ),
            ),
          ],
        ),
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
