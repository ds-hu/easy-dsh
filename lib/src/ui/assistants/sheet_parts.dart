// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// The grab handle at the top of a bottom sheet: one quiet hairline pill.
final class SheetHandle extends StatelessWidget {
  /// Creates the handle.
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: DshColors.of(context).hairline,
          borderRadius: BorderRadius.circular(DshRadius.pill),
        ),
      ),
    );
  }
}

/// The body of an add sheet: the handle, then content, padded and lifted
/// above the keyboard.
final class SheetBody extends StatelessWidget {
  /// Creates the body.
  const SheetBody({super.key, required this.child, this.onClose});

  /// The sheet's content, below the handle.
  final Widget child;

  /// Closes the sheet; null hides the button (for example while saving).
  final VoidCallback? onClose;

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
              SizedBox(
                height: 32,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    const SheetHandle(),
                    if (onClose != null)
                      Positioned(
                        right: -DshSpace.sm,
                        child: IconButton(
                          onPressed: onClose,
                          tooltip: MaterialLocalizations.of(context)
                              .closeButtonTooltip,
                          icon: const Icon(Icons.close_rounded, size: 20),
                          color: DshColors.of(context).inkMuted,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: DshSpace.md),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// A compact outlined action inside a sheet: paste, scan, import, back.
final class SheetActionButton extends StatelessWidget {
  /// Creates the button.
  const SheetActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  /// The leading glyph.
  final IconData icon;

  /// The label.
  final String label;

  /// Called when tapped; null disables the button.
  final VoidCallback? onPressed;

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
