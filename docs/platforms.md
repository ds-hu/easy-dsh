# Platforms

What each build can do, why, and what it needs installed.

## Android

- `minSdk` 24; no upper bound beyond Flutter's.
- The harness opens in an in-app WebView (`flutter_inappwebview`).
- Camera scanning uses `mobile_scanner`; the `CAMERA` permission is requested
  at scan time, and a denied permission is explained rather than crashing.
- The harness page is plain HTTP on the device's loopback, which Android
  blocks by default since 9. `res/xml/network_security_config.xml` re-permits
  cleartext for `127.0.0.1` and `localhost` only; the manifest points at it.
  Without it WebView fails with `net::ERR_CLEARTEXT_NOT_PERMITTED`.
- Release APKs are split per ABI (`arm64`, `armv7`, `x86_64`), because the
  native tunnel library is large and every ABI would otherwise carry all
  copies. Use `arm64` for phones, `x86_64` for emulators.
- Release builds in CI are signed with the debug key. A store build needs its
  own signing config in `android/app/build.gradle.kts`.
- The Android Gradle Plugin is pinned to 8.13 (settings.gradle.kts) because
  `flutter_inappwebview_android` 1.1.x still calls a default ProGuard file that
  AGP 9 removed. Flutter 3.47 supports AGP back to 8.11.1, so the pin is
  within range; lift it when the plugin ships a fix.

## iOS

- Deployment target 15.0 (Flutter's template default; libtailcat itself needs
  13+).
- In-app WebView, camera scanning.
- `NSLocalNetworkUsageDescription` is set: tailcat tries direct paths on the
  local network before falling back to a relay.
- `ios/Runner/PrivacyInfo.xcprivacy` declares the two APIs the tailcat runtime
  touches (file timestamps `C617.1`, boot time `35F9.1`).
- CI builds with `--no-codesign`. Signing needs an Apple developer team.

## macOS

- Deployment target 13.0.
- In-app WebView, camera scanning, image import.
- Entitlements (`DebugProfile.entitlements`, `Release.entitlements`): network
  client and server (the loopback forwarder), camera, user-selected files
  (read-only).
- Unsigned by CI; Gatekeeper will want a right-click → Open the first time.

## Windows

- WebView2 opens the harness inside the app. Windows 10 with the Evergreen
  WebView2 runtime, which ships with current Windows and with Edge.
- No camera scanner: `mobile_scanner` has no Windows implementation. Pasting
  the address or importing a QR image both work.
- CI builds unsigned; there is no installer, the zip is the portable app.

## Linux

- The tunnel runs in the app exactly as elsewhere, but the harness opens in the
  default browser: the Flutter ecosystem has no embeddable WebView for Linux
  that the client could rely on.
- The same is true for camera scanning; pasting and image import work.
- Needs the usual desktop build dependencies: `clang`, `cmake`, `ninja-build`,
  `pkg-config`, `libgtk-3-dev`, `libblkid-dev`, `liblzma-dev`.
- `linux/packaging/` holds a `.desktop` entry and icons for anyone building a
  package.

## Shared

- Ports: the harness door listens on the server's virtual port 13080 (the far
  side of the panel's forward), and the app binds loopback port 18080 by
  default. Both are per-server settings; a local port of 0 asks the system for
  a free one.
- One live tunnel at a time. Switching servers disconnects the previous one.
- The book of servers lives in the app support directory (`servers.json`),
  written atomically and restricted to the owner on desktop. It contains client
  private keys and tailcat addresses: treat it like a password file.
