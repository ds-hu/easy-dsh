// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../platform/link_opener.dart';
import '../../theme/tokens.dart';

/// Renders GitHub release notes (the release `body`) as Markdown.
///
/// Release notes are remote data, so this widget is defensive: malformed
/// Markdown degrades to plain text instead of failing a page, images are not
/// fetched, and a link only opens when it is an absolute `http`, `https` or
/// `mailto` URL. Links open in the system browser through [LinkOpener]; tests
/// inject a recorder so no browser is launched.
///
/// The widget is deliberately not a scroll view: notes can be long, so the host
/// has to place it inside a scrollable region (the launch dialog's content and
/// the Settings page both already are). Blank notes render a zero-size box.
final class ReleaseNotes extends StatelessWidget {
  /// Creates a notes view for [markdown].
  const ReleaseNotes({super.key, required this.markdown, this.openLink});

  /// The raw Markdown GitHub returns as the release `body`.
  final String markdown;

  /// Opens a tapped link. Defaults to [openInSystemBrowser].
  final LinkOpener? openLink;

  @override
  Widget build(BuildContext context) {
    if (markdown.trim().isEmpty) return const SizedBox.shrink();
    final colors = DshColors.of(context);
    return MarkdownBody(
      data: markdown,
      // The notes are a block inside someone else's column: fill its width so
      // code blocks and rules line up with the surrounding text.
      fitContent: false,
      styleSheet: _styleSheet(Theme.of(context), colors),
      imageBuilder: (uri, title, alt) => const SizedBox.shrink(),
      onTapLink: (text, href, title) => _open(href),
    );
  }

  /// The notes' visual language: body text is compact and muted, headings are
  /// scaled down to panels rather than pages, and code stays monospaced.
  MarkdownStyleSheet _styleSheet(ThemeData theme, DshColors colors) {
    final body = DshType.sans(
      size: 13,
      color: colors.inkSecondary,
      height: 1.45,
    );
    final heading = DshType.sans(
      size: 13,
      weight: FontWeight.w600,
      color: colors.ink,
      height: 1.3,
    );
    final code = DshType.mono(
      size: 11.5,
      color: colors.ink,
      height: 1.35,
    ).copyWith(backgroundColor: colors.raised);
    return MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: body,
      pPadding: EdgeInsets.zero,
      h1: heading.copyWith(fontSize: 16),
      h2: heading.copyWith(fontSize: 15),
      h3: heading.copyWith(fontSize: 14),
      h4: heading.copyWith(fontSize: 13.5),
      h5: heading,
      h6: heading.copyWith(color: colors.inkMuted),
      h1Padding: _headingPadding,
      h2Padding: _headingPadding,
      h3Padding: _headingPadding,
      h4Padding: _headingPadding,
      h5Padding: _headingPadding,
      h6Padding: _headingPadding,
      code: code,
      strong: TextStyle(fontWeight: FontWeight.w600, color: colors.ink),
      em: const TextStyle(fontStyle: FontStyle.italic),
      a: TextStyle(
        color: colors.accent,
        decoration: TextDecoration.underline,
        decorationColor: colors.accent.withValues(alpha: 0.5),
      ),
      blockSpacing: DshSpace.xs,
      listIndent: DshSpace.md,
      listBullet: body.copyWith(color: colors.inkMuted),
      listBulletPadding: const EdgeInsets.only(right: DshSpace.xs),
      blockquote: body.copyWith(color: colors.inkMuted),
      blockquotePadding: const EdgeInsets.only(
        left: DshSpace.sm,
        top: DshSpace.xxs,
        bottom: DshSpace.xxs,
      ),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(color: colors.hairline, width: 2)),
      ),
      codeblockPadding: const EdgeInsets.all(DshSpace.sm),
      codeblockDecoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(DshRadius.chip),
        border: Border.all(color: colors.hairline),
      ),
      tableHead: DshType.sans(
        size: 12,
        weight: FontWeight.w600,
        color: colors.ink,
        height: 1.35,
      ),
      tableBody: DshType.sans(
        size: 12,
        color: colors.inkSecondary,
        height: 1.35,
      ),
      tableBorder: TableBorder.all(color: colors.hairline, width: 0.5),
      tableCellsPadding: const EdgeInsets.symmetric(
        horizontal: DshSpace.sm,
        vertical: DshSpace.xxs,
      ),
      tableCellsDecoration: const BoxDecoration(),
      checkbox: TextStyle(color: colors.accent, fontSize: 14),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.hairline)),
      ),
    );
  }

  /// Opens [href] when it is a web or mail link; relative links (anchors, issue
  /// references) have no page to open here and are ignored.
  void _open(String? href) {
    final uri = _absoluteUri(href);
    if (uri == null) return;
    unawaited(_launch(uri));
  }

  Future<void> _launch(Uri uri) async {
    try {
      await (openLink ?? openInSystemBrowser)(uri);
    } on Object {
      // A browser that refuses the link must not break the notes.
    }
  }

  static Uri? _absoluteUri(String? href) {
    final raw = href?.trim() ?? '';
    if (raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null) return null;
    return switch (uri.scheme) {
      'http' || 'https' || 'mailto' => uri,
      _ => null,
    };
  }
}

/// Headings sit tight against the text they label; block spacing does the rest.
const EdgeInsets _headingPadding = EdgeInsets.only(bottom: DshSpace.xxs);
