# Working on Easy DSH

An unofficial Flutter client for DeepSeek Harness: scan or paste a `tc…`
address, open a tailcat tunnel, show the live path, and render the Harness UI.
Read [README.md](README.md) for the product view and
[docs/platforms.md](docs/platforms.md) for per-platform facts.

## Layout

- `lib/` — the app: `src/state` (the one model), `src/ui` (screens and
  widgets; `src/ui/local` is the local-deployment surface,
  `src/ui/browser/browser_gestures.dart` is the injected WebView gesture
  script, `src/ui/browser/harness_download_script.dart` the injected download
  script, and `src/ui/browser/microphone.dart` the WebView microphone policy),
  `src/theme` (tokens and themes), `src/platform`
  (capability switches and the link opener), `src/storage` (the book and
  appearance files), `src/connect` (the direct session and its HTTP probe),
  `src/downloads` (saving a file the Harness page downloads, with the
  platform sinks and the one app-wide controller), `src/local` (the local
  environment contract, the controller, downloads, and one runtime per
  platform), `src/background` (the app-wide opt-in keep-alive, with its
  method-channel contract and stored preference), and `src/update` (the
  GitHub release check, the APK download and the installer hand-off).
- `packages/easy_dsh_core/` — pure Dart, no Flutter: the assistant book,
  direct-address parsing and probe rules, release/update selection, the local
  deployment config and sandbox paths, the tunnel session, the loopback
  forwarder, invite parsing, error classification, plus `lib/testing.dart`
  (local relay and fake door).
- `dependencies/termux/` — the pinned Termux PRoot archive the Android local
  runtime is restored from by `tool/fetch_proot.sh`; `ios/sandbox/` holds the
  iSH build scripts, patches and licence notices. Neither directory is app
  code.
- `test/` — app unit and widget tests, with fakes in `test/support/`.
- `integration_test/` — real tunnel and real WebView tests (need a local relay,
  see [docs/e2e.md](docs/e2e.md)).
- `tool/` — icon generation, the README screenshots, and (under
  `packages/easy_dsh_core/tool`) the relay builder.

## Rules for this repository

- All analysis, tests, builds, e2e runs and screenshots happen in GitHub
  Actions. Push and read the workflow result; do not run `flutter analyze`,
  `flutter test`, `flutter build`, `dart analyze` or `dart test` locally.
- Scaffolding is allowed locally: `flutter pub get`, `flutter gen-l10n`,
  `dart format`, and asset/icon generation.
- Keep generated localizations out of git (`lib/l10n/generated/`); CI generates
  them before analyzing and testing.
- Format before pushing: `dart format lib test integration_test tool
  packages/easy_dsh_core`.
- Never log a `tc…` address or a client private key. Addresses are
  capabilities; the UI shows them shortened and copies them, it does not print
  them.
- `docs/assistants.md` is the contract for the three connection modes
  (plugin, direct, local) and the one local environment; keep it true to the
  code.
- `docs/screenshots/` is generated, not drawn by hand: dispatch `screenshots`
  and copy the artifact over the committed files. `screenshots.yml` runs
  `tool/screenshots/screens_test.dart --update-goldens` against fakes and a
  made-up book, so the images never show a real address or a live tunnel.

## Localization

`lib/l10n/app_en.arb` is the template; `app_zh.arb` mirrors it. Add a key to
both, run `flutter gen-l10n`, and use `AppLocalizations.of(context)`. Keys are
compared by `test/l10n_test.dart`, including placeholders. No user-facing
string is written inline in a widget.

## Fonts and icons

- IBM Plex Sans/Mono live in `assets/fonts/` with their OFL licences, and are
  registered in `pubspec.yaml` as `PlexSans` and `PlexMono`. Text goes through
  `DshType.sans`/`DshType.mono` so figures stay tabular and CJK falls back to a
  platform face.
- App icons are generated, never hand-edited: `python3 tool/generate_icons.py`
  reads `tool/icons/icon-master.png` (the DeepSeek Harness mark, MIT, see
  NOTICE) and writes every platform icon.

## Design

Dark first: a graphite desk (`#0B110F`), one teal accent spent only on what is
live (`#3ED3B8`), amber for a relayed path, red for a broken one. Hairlines
instead of shadows, nested radii, 4-pixel spacing. The signature element is the
wire in `src/ui/trace/signal_trace.dart`: solid when direct, dashed with an
amber relay when relayed, and the latency written on it. Keep motion to state
transitions and one entrance; the only forever-running animations are the live
dot and the relay probe marching, both of which mean something.

## Testing notes

- Live states animate forever on purpose, so `pumpAndSettle` never returns once
  a session is online. Use `settle(tester)` from `test/support/harness.dart`
  (a few explicit pumps) or `pumpUntil` from `integration_test/support/e2e.dart`.
- The native tunnel is never exercised in unit tests: `FakeSession` drives the
  model, and only the e2e tests load the native library.
- `e2e.yml` runs one `flutter test` invocation per integration file; a second
  desktop launch from the same invocation loses the debug connection on Linux.
  macOS debug builds drop the App Sandbox (see `DebugProfile.entitlements`)
  because the tests start the relay as a child process.
- `integration_test/android_local_deploy_test.dart` is the one real-device
  deployment check (real PRoot, Ubuntu, Node, npm, `dsh web`). It is manual,
  through `android-local-e2e.yml`, because it is slow and downloads hundreds of
  megabytes; see [docs/e2e.md](docs/e2e.md).
