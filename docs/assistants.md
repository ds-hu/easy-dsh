# Assistants: three ways to a DeepSeek Harness

Easy DSH used to know one thing: a tailcat address and the tunnel behind it.
It now opens a Harness in three ways, all stored in one book of **assistants**:

| Mode | Where the Harness runs | How the app reaches it |
| --- | --- | --- |
| `plugin` | Anywhere, behind the Tailcat remote-access plugin | The existing tunnel, relayed or direct |
| `direct` | A machine on the LAN or the public internet, running `dsh web` | Plain HTTP(S) to the URL the server printed, no plugin and no tunnel |
| `local` | This device | A Linux environment on the device, `dsh web` on loopback |

A local assistant is the same assistant model as the other two: it appears in
the book, has a name, can be the selected one and can auto-open at launch.
Only one local deployment exists per device in this version (`LocalEnvironment`),
because the device has one Linux environment and one sandbox. Remote
assistants remain unlimited.

## Book version 2

`servers.json` becomes `assistants.json`. Version 1 documents are migrated on
read: every saved server becomes a `plugin` assistant with the same id, label,
keys, ports and timestamps. The old file is left untouched on disk until the
first write of the new one.

```
AssistantBook
  assistants: [DshAssistant]
  selectedId: String?
  local: LocalEnvironmentConfig?     # one at most, version 2+

DshAssistant
  id, label, kind (plugin | direct | local)
  createdAt, lastOpenedAt, autoOpen   # autoOpen is exclusive: one assistant
  plugin: PluginLink?                 # address, keys, tunnel/forwarded ports
  direct: DirectLink?                 # baseUrl, launchToken
  local: LocalLink?                   # marker only; the sandbox details are below

LocalEnvironmentConfig
  runtime: LocalRuntimeKind (host | proot | ish)
  distroId: String                    # e.g. ubuntu-26.04.1, alpine-3.24
  port: int                           # 0 = automatic (3080 first, else free)
  env: [EnvVar]                       # KEY=VALUE pairs passed to dsh web
```

Secrets — tailcat private keys, the direct `launchToken` and env values — live
in the same private file as before. They are never logged; env values are shown
shortened in the list and are editable in full.

## Direct connection

`dsh web` prints `http://<host>:<port>/?token=<launch token>`. The token is a
process credential: the first request exchanges it for a `dsh-auth-…` cookie
scoped to the printed authority. Easy DSH stores the origin plus the token, so
the in-app WebView can exchange it on the first open; the token is shown masked
and can be replaced by pasting the printed URL again. The running session keeps
the printed launch URL beside the tokenless origin: the in-app WebView and
**Open in browser** both load the launch URL first, so DSH exchanges the token
for its `dsh-auth-…` cookie. The tokenless origin alone is what answers
`401 dsh web authentication required`.

A `dsh web` host normally needs that token to authenticate, so the direct form
expects the printed URL. A token-less origin is still accepted (with a warning)
for a server behind its own authenticating proxy or one started with
authentication disabled; the WebView will then simply meet whatever the server
answers. The form probes the origin before saving:

- any HTTP answer means the port is reachable (the trace's latency is the round
  trip to `/`);
- `401` with `dsh web authentication required` in the body means the server is
  a Harness (the normal answer without a cookie);
- a connection error, timeout or TLS rejection is explained as such.

For a LAN or public host the server must be started so the address the browser
uses is admitted: `dsh web --host <local address> --trusted-host <authority>`
(or a reverse proxy with `--public-url`, see the DSH guide). The app's help
text spells this out; it never changes the server's configuration.

## Local deployment

The app runs `dsh web` inside a Linux environment it owns. The server binds
loopback with a launch token like any `dsh web`; the UI opens the URL it
printed, so the first request mints the auth cookie and the WebView never shows
the 401 page. The token is a process credential and is never displayed.

Startup is on the printed URL alone: `dsh web` prints it once it is listening,
so the app does not poll a health endpoint before opening the WebView. The
server prefers loopback port 3080 first — a stable origin keeps the WebView's
cookies and local storage across app restarts — and falls back to a free port
only when 3080 is already taken. `port: 0` in the stored config means that
automatic choice; an explicit port is used as-is.

| Platform | Environment | Node | Notes |
| --- | --- | --- | --- |
| Linux/macOS | The host itself | Probed; portable Node installed when none meets `>=24.9` | `npm install -g @deepseek-ai/dsh@latest` into the app support directory, no admin rights |
| Windows | The host itself | Same | Portable `.zip` Node |
| Android 8+ | PRoot + Ubuntu base (downloaded on demand, latest LTS by default) | Official Linux arm64/amd64 tarball inside the rootfs | PRoot runtime is pinned third-party GPLv2 binaries executed as a separate process |
| iOS 15+ | iSH (aarch64 Linux, GPLv3, built at build time) + Alpine | Alpine's `nodejs` (24.x) | iSH runs in-process; the iOS build links GPLv3 components |

The desktop installer never asks for a password: when Node is missing it
downloads the current LTS line into the app support directory, verifies the
archive against nodejs.org's `SHASUMS256.txt`, and uses it from there. DSH
itself always comes from npm's `latest` tag, so "install" and "update" are the
same operation against the current release.

Android downloads the Ubuntu rootfs from `cdimage.ubuntu.com` (SHA-256 from the
release's `SHA256SUMS`), extracts it into app support storage, and provisions
Node and DSH inside it. The archive is not shipped in the APK.

The iOS iSH environment is built from source by the Xcode build phase (see
`ios/sandbox/`), and its Alpine rootfs ships as a resource because it has to be
converted into iSH's fakefs format at build time. The runtime boots the kernel
in-process and runs guest commands through a method channel.

### The one sandbox

The environment has exactly one sandbox: the guest's home directory, `/root`
(the `home/` directory under the app support directory for the host runtime).
It is the working directory and `HOME` of `dsh web`, the root of the file
manager, and the only place the user manages files; DSH keeps its own state in
`/root/.dsh` (`DSH_HOME`). There is no `/workspace` directory. Environment
variables configured in the assistant are passed to the `dsh web` process (and
to the setup commands) on top of a small fixed environment (`HOME`, `PATH`,
`LANG`, `DSH_HOME`).

Both guest runtimes also provide DSH's XDG Documents environment, because the
first Linux workspace lookup runs `xdg-user-dir DOCUMENTS` and refuses a
missing answer or `$HOME`: `/root/.config/user-dirs.dirs` contains
`XDG_DOCUMENTS_DIR="$HOME/Documents"`, `/root/Documents` is created, and the
`xdg-user-dirs` package supplies the tool. The file and directory are written
again before every `dsh web` start, and a deployment whose guest was
provisioned by an older app version installs the package once on its next
start; none of it can block the server: a failure only logs. DSH creates the
nested `Documents/deepseek-harness/default-workspace` itself.

### Management

The local assistant screen owns the whole lifecycle, but it shows only the
everyday parts first: the status, open/start/stop, the installed DSH version
with an update button when one exists, the file manager for `/root`, and
auto-open. Everything else is behind one of two disclosures, so a user who has
never heard of Linux, PRoot, Node or npm is not asked to understand them:

- **Advanced settings** — the choices that can be changed and are easy to get
  wrong: the Ubuntu release, the environment variables passed to DSH, restart,
  reinstall/reset and "remove this deployment" (deletes the rootfs and the
  assistant record). Changing the port or an environment variable restarts a
  running server, because `dsh web` reads both only at launch. The mobile-only
  background-running opt-in is not here: it is a device preference and lives
  in the app's **Settings** (see below).
- **Details** — read-only facts: the server address (host:port), installed DSH
  / Node / npm versions against `latest`, the distribution and image, sandbox
  path, free disk and the recent server log.

The first-run deployment screen follows the same rule: it says that the
install needs a network connection and about 600 MB of free space, promises no
administrator rights, and offers one **Install DSH** button. The Ubuntu picker,
the automatic port and the Node version appear under **Advanced settings** and
**Details** only when asked for. The step list still shows the real work in
order (prepare the runtime, download the system image, base packages, Node.js,
DSH, document tools when chosen, check) because it is honest progress, not a
configuration decision.

One option sits on the form itself, as a switch: **文档处理工具**, with the
caption 处理word pdf ppt 等等的用户可以勾选. It installs the Office preview engine
(`@deepseek-ai/libreoffice-kit-wasm`) that DSH needs to render Word, PowerPoint
and PDF documents in its sidebar; without it a preview answers "文档预览不可用".
It is off by default because it is ~146 MB and nothing else uses it. The local
assistant screen reports whether it is installed and offers to install it into
an existing deployment, so a user who skipped the switch is not forced to
deploy again.

While a start is in flight the screen (and the detail screen's instrument)
names the step the device is doing — preparing the environment, then booting
the Linux environment — and shows the newest redacted `dsh web` output line,
so a slow PRoot boot is visibly progressing rather than looking stuck. A
`dsh web` that exits on its own while the app is running moves the screen to a
failed state with "DSH stopped unexpectedly" instead of leaving it claiming a
live server; starting again clears it.

### Background running

A local `dsh web` normally stops when the app leaves the foreground on mobile:
the OS suspends or kills the app, and the server it hosts (an in-process PRoot
or iSH guest, or a child process) goes with it. The app-wide **Settings**
screen offers an opt-in switch that keeps the server alive in the background;
it is a device preference, not a setting of one assistant:

- **Android** uses a foreground service with an ongoing notification and a
  partial wake lock; the notification permission and a battery-optimisation
  exemption are asked for at opt-in time (both optional hints, the exemption
  with a button to the system page).
- **iOS** uses the `audio` background mode with a looped silent buffer. The
  screen says so, because there is no permission dialog for it; this build is
  distributed outside the App Store, whose review guidelines reject background
  audio played only to keep an app alive.

Android destroys the activity's Flutter engine when the task is swiped away
(the foreground service keeps the process and the Dart-spawned PRoot child
alive), so reopening the app would otherwise start a second `dsh web` on a new
port and orphan the first. The controller remembers the live server's port in
`local_server.json`, and the next launch adopts that server only when its
tokenless origin still answers exactly like a Harness (`401` with
`dsh web authentication required`); a record that fails the check is dropped
and the launch starts a fresh server.

The switch is stored per device (`background_run.json`, the safe answer for a
missing or damaged file is off). It follows the server's phase, not the app's
foreground state: the keep-alive starts when the local server starts — including
during the boot, because that is the part a backgrounded app cannot afford to
lose — and stops when the server stops, the deployment is removed or the user
turns it off. The OS may still kill the app (and the server) under memory
pressure, on a manual task swipe or after a crash; the next launch starts the
environment from its own state. Desktop builds have no such switch: a desktop
app is not suspended the way a phone app is, and there is no OS mechanism to
opt into. See [platforms.md](platforms.md) for the native details.

## Auto-open

The in-app WebView keeps its page alive while the app runs: closing the
Harness screen detaches the native view, and opening the same Harness origin
again reattaches that page, so the user returns to the page and scroll position
they left instead of the root URL. The page is released when the session goes
offline or the assistant's origin changes (a restarted local server binds a new
port); platforms without an in-app WebView have no such cache.

A page that opens a window (`window.open()` or `target="_blank"`, as DSH's
account sign-in does) gets an in-app window layered over the Harness instead of
having its first document replace the page; closing that window returns to the
page exactly as it was, with any sign-in dialog still waiting.

On a touch device the same WebView also answers swipes from anywhere on the
page: a right swipe opens the Harness's left sidebar and a left swipe opens the
right sidebar (a sidebar that covers the page closes on either direction, and a
swipe that starts on the right sidebar closes it), by clicking the Harness's
own controls through an injected user script. DSH is not modified; see
[platforms.md](platforms.md#in-app-webview-gestures) for thresholds, the touches
the page keeps for itself and the platform limits.

Every assistant has one switch: **Open this DSH when the app starts**. Turning
it on for one assistant turns it off everywhere else, because the app shows one
Harness at a time. At launch the assistant is selected and opened: a remote
assistant connects and the WebUI opens; a local one starts its environment and
server first, and lands on the management screen with the install prompt when
the environment is not ready yet. Whether the environment is ready is read
before the first frame with a probe (no guest command), so an installed
deployment is never mistaken for a missing one. A selected local assistant
also warms its `dsh web` right after the first frame, and again whenever the
app returns from the background, so opening it usually finds a server that is
already booted (or booting) rather than starting a cold one.

## Module layout

```
packages/easy_dsh_core/lib/src/
  model.dart          assistant book, links, local config, migration (pure)
  direct.dart         direct URL parsing, probing rules, classification (pure)
  release.dart        semver, release selection, update decisions (pure)
  deployment.dart     runtime kinds, distro catalog, env vars, paths (pure)
  documents.dart      the guest XDG Documents environment DSH's workspace needs
lib/src/local/
  runtime.dart        the platform runtime contract (this file's interface)
  download.dart       HTTP downloads, SHA-256, tar.gz extraction
  local_controller.dart  app-side state machine (install/update/start/stop)
  host_runtime.dart   desktop: host processes
  proot_runtime.dart  Android: PRoot + Ubuntu
  ish_runtime.dart    iOS: iSH + Alpine
  runtime_factory.dart  picks the runtime for this build
  server_record.dart  remembers a live server's port across an engine restart
lib/src/background/
  background_run.dart           app-side opt-in state machine
  background_run_platform.dart  the method-channel contract (Android/iOS)
  background_run_store.dart     the remembered choice (background_run.json)
lib/src/ui/local/     the deployment sheet, management screen, files, env, logs
lib/src/ui/browser/browser_gestures.dart  the injected swipe user script
```

Pure domain logic stays in `easy_dsh_core` so `dart test` covers it on every
desktop; platform code is behind `LocalEnvironmentRuntime` and can be faked in
widget tests.

## Verification

No local analysis, test or build runs happen on the machine that edits this
repository (see `AGENTS.md`). Every change is pushed and checked by
`.github/workflows/ci.yml`; the Android and iOS native builds are checked by
dispatching `build.yml`. The iOS sandbox build is artifact-cached per SDK in
CI, like the reference project's.

## Licensing

The Android PRoot binaries are third-party GPLv2 binaries executed as a
separate process; their notice and source are recorded in
`android/app/src/main/jniLibs/NOTICE`. The iOS iSH sandbox links GPLv3 code
(iSH, with its App Store exception), so an iOS build that includes the sandbox
is a GPLv3 combined work; the notice and the build-time source pin live in
`ios/sandbox/NOTICE`. All of Easy DSH's own code is AGPL-3.0.
