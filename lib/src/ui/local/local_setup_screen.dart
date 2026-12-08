// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/local_controller.dart';
import '../../local/runtime.dart';
import '../../state/app_model.dart';
import '../../state/scope.dart';
import '../../theme/tokens.dart';
import '../widgets/disclosure.dart';
import '../widgets/empty_state.dart';
import '../widgets/surface.dart';
import '../widgets/top_bar.dart';
import 'local_format.dart';
import 'local_widgets.dart';

/// The deployment sheet: what a local DSH is, which environment it gets, the
/// step list while it is created, and a way back into the app when it is done.
final class LocalSetupScreen extends StatefulWidget {
  /// Creates the screen.
  const LocalSetupScreen({super.key, this.assistant});

  /// The local assistant this setup belongs to, when one already exists.
  final DshAssistant? assistant;

  @override
  State<LocalSetupScreen> createState() => _LocalSetupScreenState();
}

final class _LocalSetupScreenState extends State<LocalSetupScreen> {
  String? _chosenDistroId;
  bool _withOffice = false;
  List<LocalDistroOption> _distros = const [];
  Future<void>? _distroLoad;
  bool _loadingDistros = false;
  bool _deploying = false;
  bool _unsupported = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_prime());
    });
  }

  Future<void> _prime() async {
    final model = AppScope.read(context);
    final controller = model.local;
    if (controller == null) {
      await _loadDistros();
      return;
    }
    if (!controller.busy &&
        controller.phase != LocalPhase.installing &&
        controller.phase != LocalPhase.starting) {
      await controller.refresh();
    }
    if (!mounted) return;
    final current = AppScope.read(context).local;
    if (current == null) return;
    if (current.phase == LocalPhase.unsupported) {
      setState(() => _unsupported = true);
      return;
    }
    // A retry after a failed deployment, or a reinstall, starts from what the
    // user chose last time.
    if (current.config.withOffice && !_withOffice) {
      setState(() => _withOffice = true);
    }
    await _loadDistros();
  }

  /// Loads the versions the user may deploy, before or after the record exists.
  ///
  /// With no local record yet the options come from the platform runtime
  /// directly, because choosing a version is part of the pre-deployment form.
  /// Discovery is cached by the model and the controller, so this is cheap to
  /// call twice; concurrent callers share the one in-flight read.
  Future<void> _loadDistros() {
    final inFlight = _distroLoad;
    if (inFlight != null) return inFlight;
    final future = _readDistros().whenComplete(() => _distroLoad = null);
    _distroLoad = future;
    return future;
  }

  Future<void> _readDistros() async {
    final model = AppScope.read(context);
    final controller = model.local;
    if (controller != null && controller.distrosLoaded) {
      final options = controller.distros;
      setState(() {
        _distros = options;
        _chooseDefault(options, controller, model.defaultLocalDistroId);
      });
      return;
    }
    if (controller == null && _distros.isNotEmpty) return;
    setState(() => _loadingDistros = true);
    var options = _distros;
    try {
      if (controller != null) {
        await controller.loadDistros();
        options = controller.distros;
      } else {
        options = await model.availableLocalDistros();
      }
    } on Object {
      // A failed discovery keeps the Deploy button usable with the default
      // version; the runtime reports the real failure during installation.
      options = _distros;
    }
    if (!mounted) return;
    final defaultId = AppScope.read(context).defaultLocalDistroId;
    setState(() {
      _loadingDistros = false;
      _distros = options;
      _chooseDefault(options, controller, defaultId);
    });
  }

  /// Preselects the stored version when it is still offered, else the runtime's
  /// newest one, so the Deploy button always has a valid target.
  void _chooseDefault(
    List<LocalDistroOption> options,
    LocalController? controller,
    String? defaultId,
  ) {
    if (options.isEmpty) return;
    final stored = controller?.config.distroId;
    final preferred = stored == null ? null : _matchOption(stored, options);
    if (preferred != null) {
      _chosenDistroId = preferred;
      return;
    }
    if (_chosenDistroId != null &&
        options.any((option) => option.id == _chosenDistroId)) {
      return;
    }
    _chosenDistroId = defaultId ?? options.first.id;
  }

  static String? _matchOption(String id, List<LocalDistroOption> options) {
    for (final option in options) {
      if (option.id == id) return option.id;
    }
    // A fresh Android config may store a series id such as `ubuntu-26.04`
    // while the discovered options are point releases (`ubuntu-26.04.1`).
    for (final option in options) {
      if (option.id.startsWith('$id.')) return option.id;
    }
    return null;
  }

  String? _fallbackDistro(LocalController? controller, AppModel model) {
    if (_chosenDistroId != null) return _chosenDistroId;
    if (controller != null) {
      final matched = _matchOption(
        controller.config.distroId,
        controller.distros,
      );
      if (matched != null) return matched;
      if (controller.distros.isNotEmpty) return controller.distros.first.id;
    }
    if (_distros.isNotEmpty) return _distros.first.id;
    return model.defaultLocalDistroId;
  }

  Future<void> _deploy() async {
    if (_deploying) return;
    final l10n = AppLocalizations.of(context);
    final model = AppScope.read(context);
    setState(() => _deploying = true);
    try {
      if (model.book.localAssistant == null) {
        // A failed discovery is retried here so the Deploy button never sends
        // the user into a deployment with no version choice.
        if (_distros.isEmpty) {
          await _loadDistros();
          if (!mounted) return;
        }
        await model.addLocalAssistant(
          label: l10n.localDefaultName,
          distroId: _chosenDistroId ?? model.defaultLocalDistroId,
        );
        if (!mounted) return;
      }
      final controller = AppScope.read(context).local;
      if (controller == null) {
        if (mounted) setState(() => _unsupported = true);
        return;
      }
      await model.installLocal(
        distroId: _fallbackDistro(controller, model),
        withOffice: _withOffice,
      );
    } on UnsupportedError {
      if (mounted) setState(() => _unsupported = true);
    } finally {
      if (mounted) setState(() => _deploying = false);
    }
  }

  /// Reinstalls the environment, asking first when the user picked another
  /// Ubuntu release: that swaps the whole root filesystem, so the sandbox
  /// files go with it. Reinstalling the same release repairs the environment
  /// in place and keeps them.
  Future<void> _reinstall(LocalController controller) async {
    final l10n = AppLocalizations.of(context);
    final installed = _matchOption(controller.config.distroId, _distros);
    final chosen = _chosenDistroId;
    if (chosen != null && installed != null && chosen != installed) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.reinstallVersionTitle),
          content: Text(l10n.reinstallVersionBody),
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
              child: Text(l10n.reinstall),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _deploy();
  }

  Future<void> _start() async {
    final controller = AppScope.read(context).local;
    if (controller == null) return;
    try {
      await controller.start();
    } on Object {
      // The failed phase carries the sentence; the build shows it.
    }
  }

  void _done() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final model = AppScope.of(context);
    final controller = model.local;
    return Scaffold(
      body: Column(
        children: [
          TopBar(
            leading: const LocalBackButton(),
            title: l10n.localTitle,
            showBorder: true,
          ),
          Expanded(child: _body(context, l10n, controller)),
        ],
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppLocalizations l10n,
    LocalController? controller,
  ) {
    if (_unsupported ||
        (controller != null && controller.phase == LocalPhase.unsupported)) {
      return EmptyState(
        title: l10n.localUnsupportedTitle,
        body: l10n.localUnsupported,
      );
    }
    if (controller != null && controller.phase == LocalPhase.installing) {
      return _installing(context, l10n, controller);
    }
    if (controller != null && controller.installed) {
      return _doneState(context, l10n, controller);
    }
    return _form(context, l10n, controller);
  }

  Widget _installing(
    BuildContext context,
    AppLocalizations l10n,
    LocalController controller,
  ) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.lg,
        DshSpace.xs,
        DshSpace.lg,
        DshSpace.xxl,
      ),
      children: [
        Text(
          l10n.localDeploying,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: DshSpace.xxs),
        Text(l10n.localBody, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: DshSpace.lg),
        Panel(
          child: LocalStepList(
            steps: controller.steps,
            progress: controller.progress,
          ),
        ),
      ],
    );
  }

  Widget _doneState(
    BuildContext context,
    AppLocalizations l10n,
    LocalController controller,
  ) {
    final colors = DshColors.of(context);
    final starting = controller.phase == LocalPhase.starting;
    final distros = _distros.isNotEmpty
        ? _distros
        : (controller.distros.isNotEmpty
              ? controller.distros
              : const <LocalDistroOption>[]);
    final chosen =
        _chosenDistroId ?? _matchOption(controller.config.distroId, distros);
    final caption = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: colors.inkMuted);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.lg,
        DshSpace.xs,
        DshSpace.lg,
        DshSpace.xxl,
      ),
      children: [
        Text(l10n.localBody, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: DshSpace.lg),
        Row(
          children: [
            LocalStatusDot(live: controller.running),
            const SizedBox(width: DshSpace.xxs),
            Text(
              starting
                  ? localStartStageWord(l10n, controller.startStage)
                  : phaseLabel(l10n, controller.phase),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: phaseColor(colors, controller.phase)),
            ),
          ],
        ),
        if (starting) ...[
          const SizedBox(height: DshSpace.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(DshRadius.pill),
            child: const LinearProgressIndicator(minHeight: 2),
          ),
        ],
        if (controller.phase == LocalPhase.failed) ...[
          const SizedBox(height: DshSpace.sm),
          LocalNotice(
            message: localErrorSentence(l10n, controller.errorCode),
            detail: controller.errorDetail,
          ),
        ],
        const SizedBox(height: DshSpace.sm),
        Text(
          l10n.localAlreadyExists,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: colors.inkMuted),
        ),
        const SizedBox(height: DshSpace.lg),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: _done,
                child: Text(l10n.localDone),
              ),
            ),
            if (!controller.running && !starting && !controller.busy) ...[
              const SizedBox(width: DshSpace.xs),
              OutlinedButton(
                onPressed: () => unawaited(_start()),
                child: Text(l10n.localStart),
              ),
            ],
          ],
        ),
        Disclosure(
          key: const ValueKey('local-setup-done-advanced'),
          title: l10n.advanced,
          caption: _environmentValue(l10n, controller, distros, chosen),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (distros.length > 1) ...[
                Panel(
                  padding: const EdgeInsets.symmetric(
                    horizontal: DshSpace.md,
                    vertical: DshSpace.xxs,
                  ),
                  borderRadius: DshRadius.control,
                  child: Column(
                    children: [
                      for (var index = 0; index < distros.length; index++) ...[
                        if (index > 0) const Hairline(),
                        _DistroRow(
                          option: distros[index],
                          selected: distros[index].id == chosen,
                          onTap: () => setState(
                            () => _chosenDistroId = distros[index].id,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: DshSpace.sm),
                Text(l10n.localDistroChangeHelp, style: caption),
                const SizedBox(height: DshSpace.md),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: controller.busy || starting
                      ? null
                      : () => unawaited(_reinstall(controller)),
                  child: Text(l10n.reinstall),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _form(
    BuildContext context,
    AppLocalizations l10n,
    LocalController? controller,
  ) {
    final colors = DshColors.of(context);
    final model = AppScope.read(context);
    final busy = _deploying || (controller?.busy ?? false);
    final failed = controller?.phase == LocalPhase.failed;
    final distros = _distros.isNotEmpty
        ? _distros
        : (controller?.distros ?? const <LocalDistroOption>[]);
    final chosen =
        _chosenDistroId ??
        (controller == null
            ? model.defaultLocalDistroId
            : _matchOption(controller.config.distroId, distros));
    final probe = controller?.probe;
    final node = probe?.nodeVersion;
    final nodeTarget = probe?.nodeTarget;
    final caption = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: colors.inkMuted);
    final environment = _environmentValue(l10n, controller, distros, chosen);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.lg,
        DshSpace.xs,
        DshSpace.lg,
        DshSpace.xxl,
      ),
      children: [
        Text(l10n.localBody, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: DshSpace.xs),
        Text(l10n.localNeedsNetwork, style: caption),
        const SizedBox(height: DshSpace.xxs),
        Text(l10n.localNoAdmin, style: caption),
        if (failed) ...[
          const SizedBox(height: DshSpace.md),
          LocalNotice(
            message: localErrorSentence(l10n, controller?.errorCode),
            detail: controller?.errorDetail,
            action: FilledButton(
              onPressed: busy ? null : () => unawaited(_deploy()),
              child: Text(l10n.localRetry),
            ),
          ),
        ],
        const SizedBox(height: DshSpace.md),
        Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: DshSpace.md,
            vertical: DshSpace.sm,
          ),
          borderRadius: DshRadius.control,
          child: SettingSwitchRow(
            title: l10n.localDocTools,
            caption: l10n.localDocToolsHelp,
            value: _withOffice,
            onChanged: busy
                ? null
                : (value) => setState(() => _withOffice = value),
          ),
        ),
        if (distros.length > 1)
          Disclosure(
            key: const ValueKey('local-setup-advanced'),
            title: l10n.advanced,
            caption: l10n.localDistro,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Panel(
                  padding: const EdgeInsets.symmetric(
                    horizontal: DshSpace.md,
                    vertical: DshSpace.xxs,
                  ),
                  borderRadius: DshRadius.control,
                  child: Column(
                    children: [
                      for (var index = 0; index < distros.length; index++) ...[
                        if (index > 0) const Hairline(),
                        _DistroRow(
                          option: distros[index],
                          selected: distros[index].id == chosen,
                          onTap: () => setState(
                            () => _chosenDistroId = distros[index].id,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: DshSpace.sm),
                Text(l10n.localDistroHelp, style: caption),
              ],
            ),
          ),
        Disclosure(
          key: const ValueKey('local-setup-details'),
          title: l10n.details,
          caption: '$environment · ${_portValue(l10n, controller)}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Panel(
                padding: const EdgeInsets.symmetric(
                  horizontal: DshSpace.md,
                  vertical: DshSpace.xxs,
                ),
                borderRadius: DshRadius.control,
                child: DetailRows(
                  rows: [
                    DetailRow(label: l10n.localEnvironment, value: environment),
                    DetailRow(
                      label: l10n.localPort,
                      value: _portValue(l10n, controller),
                      mono: controller != null && controller.config.port != 0,
                    ),
                    DetailRow(
                      label: l10n.fieldNode,
                      value: node ?? nodeTarget ?? l10n.notAvailable,
                      mono: node != null,
                    ),
                  ],
                ),
              ),
              if (node != null) ...[
                const SizedBox(height: DshSpace.sm),
                Text(l10n.localNodeFound(node), style: caption),
              ] else if (nodeTarget != null) ...[
                const SizedBox(height: DshSpace.sm),
                Text(l10n.localNodeDownload(nodeTarget), style: caption),
              ],
              if (_loadingDistros) ...[
                const SizedBox(height: DshSpace.sm),
                ClipRRect(
                  borderRadius: BorderRadius.circular(DshRadius.pill),
                  child: const LinearProgressIndicator(minHeight: 1.5),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: DshSpace.xl),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: busy ? null : () => unawaited(_deploy()),
            child: busy
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.inkMuted,
                        ),
                      ),
                      const SizedBox(width: DshSpace.sm),
                      Text(l10n.localDeploying),
                    ],
                  )
                : Text(l10n.localDeploy),
          ),
        ),
      ],
    );
  }

  static String _environmentValue(
    AppLocalizations l10n,
    LocalController? controller,
    List<LocalDistroOption> options,
    String? chosen,
  ) {
    if (controller == null) {
      if (options.isEmpty) return l10n.notAvailable;
      for (final option in options) {
        if (option.id == chosen) return option.label;
      }
      return options.first.label;
    }
    final platform = controller.platformLabel;
    final stored = controller.config.distroId;
    final distro =
        controller.probe?.distroLabel ??
        (stored.isEmpty || stored == 'host' ? null : stored);
    if (distro == null || distro == platform) return platform;
    return '$platform · $distro';
  }

  static String _portValue(AppLocalizations l10n, LocalController? controller) {
    if (controller == null) return l10n.localPortAutomatic;
    final port = controller.config.port;
    return port == 0 ? l10n.localPortAutomatic : '$port';
  }
}

final class _DistroRow extends StatelessWidget {
  const _DistroRow({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final LocalDistroOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return InkWell(
      onTap: selected ? null : onTap,
      borderRadius: BorderRadius.circular(DshRadius.chip),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DshSpace.sm),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 18,
              color: selected ? colors.ink : colors.inkMuted,
            ),
            const SizedBox(width: DshSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    option.label,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: selected ? colors.ink : colors.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    option.detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DshType.mono(size: 11, color: colors.inkMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
