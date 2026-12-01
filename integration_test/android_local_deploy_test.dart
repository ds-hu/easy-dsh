// Copyright (c) 2026 the Easy DSH authors.
// SPDX-License-Identifier: AGPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:easy_dsh/src/local/proot_runtime.dart';
import 'package:easy_dsh/src/local/runtime.dart' show LocalStartStage;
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

    await runtime.install(
      distroId: choice.id,
      onEvent: (event) {
        final detail = event.detail == null ? '' : ' · ${event.detail}';
        debugPrint('[e2e] ${event.step.name}/${event.state.name}$detail');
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

    // The sandbox file manager is part of a working deployment.
    final files = await runtime.files();
    await files.writeText('/root/e2e-check.txt', 'easy-dsh e2e');
    expect(await files.readText('/root/e2e-check.txt'), 'easy-dsh e2e');

    // The whole chain: start the real Harness and open the URL it prints.
    // The stages are what the UI renders instead of a bare "Starting"; a
    // runtime that forgets to report them would leave that copy lying, so the
    // device test pins that the boot stage actually arrives.
    final stages = <LocalStartStage>[];
    final startWatch = Stopwatch()..start();
    final server = await runtime.start(
      port: 0,
      environment: const <String, String>{},
      onLog: (line) => debugPrint('[dsh] $line'),
      onStage: (stage) {
        stages.add(stage);
        debugPrint(
          '[e2e] start stage ${stage.name} at '
          '${startWatch.elapsedMilliseconds}ms',
        );
      },
    );
    debugPrint(
      '[e2e] dsh web printed its URL after '
      '${startWatch.elapsedMilliseconds}ms on port ${server.port}',
    );
    expect(stages, contains(LocalStartStage.booting));
    expect(server.port, greaterThan(0));

    // What the in-app WebView does: open the exact URL `dsh web` printed, with
    // the launch token. The clean origin refuses a stranger (this is the "dsh
    // web authentication required" page the app used to show), the token visit
    // mints the auth cookie and redirects, and that cookie opens the Harness.
    // DSH resolves its first default workspace with `xdg-user-dir DOCUMENTS`,
    // which needs the XDG Documents environment the runtime writes on start.
    // The guest is a plain directory on the host, so the sandbox file manager
    // is the honest view of what a real `dsh web` will read.
    final guestFiles = await runtime.files();
    debugPrint(
      '[e2e] user-dirs: '
      '${await guestFiles.readText('/root/.config/user-dirs.dirs')}',
    );
    expect(
      await guestFiles.readText('/root/.config/user-dirs.dirs'),
      'XDG_DOCUMENTS_DIR="\$HOME/Documents"\n',
      reason: 'the XDG Documents file must be what xdg-user-dir reads',
    );
    final home = await guestFiles.list('/root');
    debugPrint(
      '[e2e] sandbox home: ${home.map((entry) => entry.name).toList()}',
    );
    expect(
      home.any((entry) => entry.name == 'Documents' && entry.isDirectory),
      isTrue,
      reason: 'xdg-user-dir must answer a real Documents directory',
    );

    final token = server.launchToken;
    expect(token, isNotNull, reason: 'dsh web always prints a launch token');
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final refused = await (await client.getUrl(server.uri)).close();
    final refusedBody = await refused.transform(utf8.decoder).join();
    debugPrint('[e2e] tokenless request answered ${refused.statusCode}');
    expect(refused.statusCode, HttpStatus.unauthorized);
    expect(refusedBody, contains('dsh web authentication required'));

    final launchUri = Uri(
      scheme: server.uri.scheme,
      host: server.uri.host,
      port: server.uri.port,
      path: '/',
      queryParameters: <String, String>{'token': token!},
    );
    final exchangeRequest = await client.getUrl(launchUri);
    exchangeRequest.followRedirects = false;
    final exchange = await exchangeRequest.close();
    final cookie = exchange.cookies
        .where((cookie) => cookie.name.startsWith('dsh-auth-'))
        .map((cookie) => '${cookie.name}=${cookie.value}')
        .join('; ');
    debugPrint(
      '[e2e] token visit answered ${exchange.statusCode}, '
      'minted cookie: ${cookie.isNotEmpty}',
    );
    expect(
      exchange.statusCode,
      anyOf(HttpStatus.found, HttpStatus.seeOther),
      reason: 'the token visit must redirect to the authenticated origin',
    );
    expect(
      cookie,
      isNotEmpty,
      reason: 'the token visit must mint the dsh-auth cookie',
    );
    await exchange.drain<void>();

    final authenticatedRequest = await client.getUrl(server.uri);
    authenticatedRequest.headers.set(HttpHeaders.cookieHeader, cookie);
    final authenticated = await authenticatedRequest.close();
    final authenticatedBody = await authenticated
        .transform(utf8.decoder)
        .join();
    debugPrint(
      '[e2e] authenticated request answered ${authenticated.statusCode}',
    );
    expect(authenticated.statusCode, HttpStatus.ok);
    expect(authenticatedBody, isNotEmpty);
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
