// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:io';

import 'package:easy_dsh/src/local/proot_runtime.dart';
import 'package:easy_dsh_core/easy_dsh_core.dart' show nodeVersionIsUsable;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The one test that runs the real Android deployment: real PRoot, real
/// `ubuntu-base`, real Node.js tarball, real npm and the real `dsh web`.
///
/// It intentionally avoids the app's widgets: the controller state machine is
/// covered by fakes, while this test answers a narrower question that no fake
/// can — does the guest actually provision and start on a device?
///
/// Run it on an Android emulator:
///
/// ```sh
/// flutter test integration_test/android_local_deploy_test.dart -d emulator-5554
/// ```
///
/// `.github/workflows/android-local-e2e.yml` does exactly that on a KVM-backed
/// emulator. The test deletes its environment afterwards, and because it
/// downloads a few hundred megabytes it is not part of every CI run.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('provisions Ubuntu, Node.js and DSH, then starts dsh web', (
    tester,
  ) async {
    expect(
      Platform.isAndroid,
      isTrue,
      reason: 'this test only makes sense on an Android device or emulator',
    );

    final support = await getApplicationSupportDirectory();
    final root = Directory(p.join(support.path, 'local-dsh-e2e'));
    await _deleteQuietly(root);
    await root.create(recursive: true);
    final runtime = ProotRuntime(supportDirectory: root);
    addTearDown(() async {
      await runtime.stop();
      await runtime.dispose();
      await _deleteQuietly(root);
    });

    final probe = await runtime.probe();
    debugPrint('[e2e] probe: supported=${probe.supported} arch=${probe.arch}');
    expect(probe.supported, isTrue, reason: probe.unsupportedReason);

    // The picker's path: discover the published point releases and install
    // the newest one, exactly as the deployment sheet does.
    final options = await runtime.distros();
    expect(options, isNotEmpty);
    for (final option in options) {
      debugPrint('[e2e] option: ${option.id} (${option.label})');
    }
    final choice = options.first;

    final steps = <String>[];
    await runtime.install(
      distroId: choice.id,
      onEvent: (event) {
        final detail = event.detail == null ? '' : ' · ${event.detail}';
        if (event.state != LocalStepState.running ||
            event.detail == null ||
            detail.length < 200) {
          final line = '[e2e] ${event.step.name}/${event.state.name}$detail';
          steps.add(line);
          debugPrint(line);
        }
      },
    );

    final installed = await runtime.probe();
    expect(installed.rootfsReady, isTrue);
    expect(installed.distroLabel, isNotNull);

    final versions = await runtime.versions();
    debugPrint(
      '[e2e] versions: node=${versions.node} npm=${versions.npm} '
      'dsh=${versions.dsh} rootfs=${versions.rootfs}',
    );
    expect(versions.node, isNotNull);
    expect(
      nodeVersionIsUsable(versions.node!),
      isTrue,
      reason: 'Node ${versions.node} must be new enough for DSH',
    );
    expect(versions.dsh, isNotNull);

    // The workspace file manager is part of a working deployment.
    final files = await runtime.files();
    await files.writeText('/workspace/e2e-check.txt', 'easy-dsh e2e');
    expect(await files.readText('/workspace/e2e-check.txt'), 'easy-dsh e2e');

    // The whole chain: start the real Harness and wait for its health check.
    final server = await runtime.start(
      port: 0,
      environment: const <String, String>{},
      onLog: (line) => debugPrint('[dsh] $line'),
    );
    debugPrint('[e2e] dsh web answered on port ${server.port}');
    expect(server.port, greaterThan(0));
    await runtime.stop();
  }, timeout: const Timeout(Duration(minutes: 45)));
}

Future<void> _deleteQuietly(Directory directory) async {
  if (!await directory.exists()) return;
  try {
    await directory.delete(recursive: true);
  } on FileSystemException {
    // Leftover files on a device are not a test failure.
  }
}
