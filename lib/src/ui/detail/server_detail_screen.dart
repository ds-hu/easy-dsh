// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: MIT

import 'package:easy_dsh_core/easy_dsh_core.dart';
import 'package:flutter/material.dart';

import 'server_detail_view.dart';

/// The detail view as its own route, for phones and small windows. Wide
/// windows embed the same view in the two-pane layout instead.
final class ServerDetailScreen extends StatelessWidget {
  /// Creates the route.
  const ServerDetailScreen({super.key, required this.server});

  /// The server to show.
  final SavedServer server;

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: ServerDetailView(server: server));
}
