# End-to-end tests

Two hermetic layers (no public relay, no test account) plus one deliberate
non-hermetic check of the Android local deployment.

## What they prove

- `packages/easy_dsh_core/test/e2e/tunnel_e2e_test.dart`: the native client
  dials a server over a locally built DERP relay; the forwarder binds a loopback
  port; a door that behaves like the Harness one mints a cookie, serves a page,
  answers JSON and echoes a WebSocket — all through the real splice.
- `integration_test/tunnel_test.dart`: the same thing driven through the UI
  (paste the address, add, confirm the key, connect), then an `HttpClient`
  fetches the door's page through the port the app bound.
- `integration_test/webview_test.dart` (macOS): the embedded WebView really
  asks the door for the page, which is checked by the door's own request count;
  a page's `window.open()` gets the in-app window instead of replacing the
  Harness; and the injected swipe script drives the DSH-like sidebar
  fixture the door serves — including a swipe that starts inside the open
  drawer, a swipe that closes a fullscreen right panel instead of opening the
  left sidebar, and a docked right panel that closes only for a swipe starting
  on it (the fixture reports each step through the door, so the test sees the
  result without reaching into the WebView); and the injected download
  script saves a blob anchor (the file menu's shape), a detached anchor (the
  Session export's shape) and a really clicked link into the world's temporary
  Downloads folder, which the test reads as files.
- `integration_test/app_test.dart`: the app launches with the real native
  library and refuses a malformed address without crashing.

## The relay

The relay has to speak to the native library that is actually installed, so
`packages/easy_dsh_core/tool/testrelay/build.dart` reads the pin out of the
installed libtailcat (`native/UPSTREAM`), clones that tailcat commit under
`.dart_tool/e2e/`, puts this repository's `main.go` into the clone as
`cmd/libtailcat-testrelay` (upstream has no such command, but its `go.mod`
already depends on the `tailscale.com` version the native library was built
from), and builds it there.

```sh
cd packages/easy_dsh_core
dart pub get
RELAY=$(dart run tool/testrelay/build.dart)   # absolute path; needs go and network
EASY_DSH_TEST_RELAY=$RELAY dart test -t native
```

`EASY_DSH_TEST_RELAY` is how the tests find the binary, and it must be an
absolute path: the desktop app is launched with its own working directory.
On macOS the debug entitlements leave the App Sandbox off for the same reason
(a sandboxed app may not execute a relay that lives outside its bundle); the
release entitlements keep it on.
Without `EASY_DSH_TEST_RELAY` the end-to-end tests skip
with a message and the rest of the suite still runs.

## The app tests

They need a display, so Linux runs under Xvfb and macOS uses its own window
server:

```sh
RELAY=$(cd packages/easy_dsh_core && dart run tool/testrelay/build.dart)
EASY_DSH_TEST_RELAY=$RELAY xvfb-run -a flutter test integration_test -d linux
EASY_DSH_TEST_RELAY=$RELAY flutter test integration_test -d macos
```

CI wiring: `.github/workflows/e2e.yml`. The relay build caches its checkout and
binary under `packages/easy_dsh_core/.dart_tool/e2e/`, so a local rerun is
fast; delete that directory to force a rebuild.

## The Android local deployment

`integration_test/android_local_deploy_test.dart` is not hermetic and never
runs as part of `e2e.yml`: it provisions a complete local Harness on an
Android device — the pinned PRoot runtime from the APK, a real `ubuntu-base`
download, the real Node.js LTS tarball, `apt`, npm's `@deepseek-ai/dsh` and a
real `dsh web` start, then does what the in-app WebView does with the URL
`dsh web` printed: the tokenless origin must answer 401, the token visit
must redirect and mint the `dsh-auth-…` cookie, and that cookie must open the
UI. It also pins the start stages the UI renders (the runtime must report that
`dsh web` is booting) and prints how long the real start took. It answers the
questions unit tests cannot: does the guest environment actually come up on
Android, and does the browser authentication handshake work against the real
server?

`.github/workflows/android-local-e2e.yml` runs it manually on a
hardware-accelerated x86_64 emulator:

```sh
flutter test integration_test/android_local_deploy_test.dart -d emulator-5554
```

It needs network access, a device with about a gigabyte of free guest storage
and 20-40 minutes, which is why it is `workflow_dispatch` only. Run it after
touching `lib/src/local/**`, the direct/local session wiring, the PRoot archive
or the Android packaging. On
failure the workflow uploads the device `logcat` and disk usage from the
emulator.
