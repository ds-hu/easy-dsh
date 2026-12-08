# Platforms

What each build can do, why, and what it needs installed.

There are three ways to reach a Harness and they are independent of the
platform: the tailcat tunnel (plugin mode), a plain HTTP(S) origin (direct
mode), and a Linux environment on the device (local mode). This page covers
what each build supports for those three, and the native details behind them.

## Android

- `minSdk` 24; no upper bound beyond Flutter's.
- The Harness UI opens in an in-app WebView (`flutter_inappwebview`). The
  page is drawn edge to edge, and the app reserves the system navigation
  bar's reported height below the page (`BrowserSafeArea`): the bar would
  otherwise cover the Harness's bottom row — the chat composer on a phone.
  The reserved strip is the app's background, adapts to the device (three
  buttons, gesture bar, landscape side bar) and collapses while the keyboard,
  which covers the bar, is open. A file downloaded from the page lands in the
  shared Downloads folder on Android 10+; see "Files downloaded from the
  Harness page".
- **Swipe sidebars in the in-app WebView.** One injected user script makes a
  right swipe anywhere on the page open the Harness's left sidebar and a left
  swipe open its right sidebar; the same swipe closes an open one, and a
  sidebar that covers the page (the phone-width left drawer, or a fullscreen
  right sidebar) takes either direction as its close. The script clicks the
  Harness's own controls, so DSH is not changed. Android's own back gesture
  owns swipes that start at the very edge when gesture navigation is on, and
  Easy DSH does not opt out of the system convention; see "In-app WebView
  gestures" below.
- **Optional background running.** The user can keep the whole app running
  after it is backgrounded (off by default): a remote connection and its
  Harness page, and a local `dsh web` if one is running. The app holds a
  foreground service with an ongoing notification and, only while a local
  server runs, a partial wake lock; the notification permission is asked when
  the user opts in, and the battery-optimisation exemption is offered as a
  hint. The switch starts no DSH. The live local server's port is remembered
  on disk, so reopening the app after the task was swiped away reattaches to
  the still-running server instead of starting a second one. See "Optional
  background running" below.
- Camera scanning uses `mobile_scanner`; the `CAMERA` permission is requested
  at scan time, and a denied permission is explained rather than crashing.
- **Cleartext HTTP is permitted app-wide** by
  `res/xml/network_security_config.xml`. The tunnel and the local environment
  serve the UI on loopback, and a direct connection may point at a LAN or
  public `dsh web` whose default URL is plain HTTP; Android 9+ would otherwise
  fail with `net::ERR_CLEARTEXT_NOT_PERMITTED`. The app only loads origins the
  user added, and the direct form recommends TLS for anything beyond a trusted
  network.
- Release APKs are split per ABI (`arm64`, `armv7`, `x86_64`). `arm64` is for
  phones, `x86_64` for emulators, `armv7` for old devices.
- **In-app updates.** The launch check looks up
  `api.github.com/repos/ds-hu/easy-dsh/releases/latest`; when it finds a newer
  release it opens a dialog with Update now, Open the release page, Skip this
  version and Later. Skip is stored (`update.json` in app support) and only
  suppresses the dialog for that tag, never the Settings page. Settings → App
  updates shows the same state machine inline at any time. On Android the APK
  matching this device's `Build.SUPPORTED_ABIS` is downloaded into the app
  cache and handed to the system package installer (the native side checks the
  signature first; unknown-source permission is explained instead of failing
  silently). Every release also publishes `SHA256SUMS.txt`. The one network
  call the app makes by itself is this check, once per launch; a failure only
  shows up in the Settings page.
- Release APKs are signed with one fixed key checked in at
  `android/app/easy-dsh-release.p12` (PKCS#12, alias `easy-dsh`; the passwords
  are in `android/app/build.gradle.kts`). Sideloading needs a stable
  certificate: a per-run debug key makes every release a different signer, so
  Android rejects the update with `INSTALL_FAILED_UPDATE_INCOMPATIBLE`. The key
  is public on purpose; if this app ever ships through an app store, replace it
  with a private key and move the passwords into CI secrets. The 0.2.x
  releases were debug-signed, so moving to the 0.3.x line still needs one
  uninstall; updates after that install in place.
- The Android Gradle Plugin is pinned to 8.13 (settings.gradle.kts) because
  `flutter_inappwebview_android` 1.1.x still calls a default ProGuard file that
  AGP 9 removed. Flutter 3.47 supports AGP back to 8.11.1, so the pin is
  within range; lift it when the plugin ships a fix.

### Local deployment (PRoot)

- **64-bit only** (`arm64-v8a`, `x86_64`). Node.js stopped publishing 32-bit
  ARM Linux builds at v24 and DSH needs Node ≥ 24.9, so `armv7` devices offer
  plugin and direct modes only; the UI reports the local runtime as
  unsupported with reason `unsupported_arch`.
- Architecture: Termux PRoot 5.1.107.92 over an Ubuntu base root filesystem.
  The PRoot/libandroid-shmem/libtalloc binaries are prebuilt third-party code
  shipped in the APK; `tool/fetch_proot.sh` restores and verifies them from the
  pinned archive in `dependencies/termux/` before the Gradle build, and the
  `.so` files themselves are gitignored build artifacts. They are executed as
  **separate processes** from the app's native library directory (no native
  plugin links them). `packaging { jniLibs { useLegacyPackaging = true } }` is
  required so AGP leaves them uncompressed and executable; see
  `android/app/src/main/jniLibs/NOTICE` for licences and per-file checksums.
- Flow: pick an Ubuntu LTS series (26.04 / 24.04 / 22.04; the newest point
  release with a published `SHA256SUMS` digest is discovered live) → the
  Ubuntu base image (~30 MB) and a Node.js LTS tarball (~60 MB) are downloaded,
  checksum-verified and extracted → `apt` installs `ca-certificates`,
  `libstdc++6`, `libatomic1` and `xdg-user-dirs` → Node and
  `@deepseek-ai/dsh@latest` are installed inside the rootfs as a local npm
  project under `/opt/dsh/lib` → `dsh web` starts on loopback. `libatomic1` is not optional: the official Node.js Linux
  binaries link `libatomic.so.1` and `ubuntu-base` does not ship it, so without
  the package `node --version` aborts in the loader (exit 127, empty stdout)
  and the deploy stops at the Node step. The base step re-checks the library on
  every install, so a rootfs written by 0.3.0 is repaired in place.
- **The installed npm tree is slimmed once, and the start is timed.** A global
  npm install nests every exact-pinned dependency under its dependent (the
  0.2.2 tree built for this app carries dozens of copies of zod), and DSH's
  loader probes those paths thousands of times at boot while PRoot turns each
  lookup into a ptrace round trip. The runtime now installs DSH as a local npm
  project under `/opt/dsh/lib`; a project install hoists what it can, and a
  second install with the remaining duplicated versions as direct
  dependencies lets npm keep one copy. Source maps and type declarations that
  nothing under `dsh web` reads are deleted afterwards. The pass is best
  effort — a tree that cannot be slimmed still boots — and it pins only the
  version that was just installed; it does not patch DSH or PRoot. The old
  global tree is rebuilt on a fresh install or a DSH update, so a deployment
  made by an older app version gets the slim tree when DSH is next updated.
  The start log reports the cold-start time split into stop, spawn and boot,
  so a slow device can be measured without a debugger.
- The published `ubuntu-base` image is prepared for a phone before the guest
  starts. Its `/etc/resolv.conf` is an **empty file**, which is why apt could
  not resolve anything: it is rewritten with the phone's resolvers (read from
  `getprop net.dns1/2`) followed by AliDNS, DNSPod, 114DNS and the global
  resolvers; apt sources are switched to the fastest mirror that answers over
  plain HTTP (official archive, Tsinghua, USTC, Aliyun, Tencent, Huawei) because
  the first `apt-get update` runs before `ca-certificates` exists; Android's
  network GIDs (3003, 9997) are added to `/etc/group`, and hosts, hostname and
  apt timeouts/retries are fixed. The Ubuntu base archive, the Node.js tarball
  and the npm registry are likewise fetched from the first reachable mirror
  (official, Tsinghua, USTC, Huawei, Tencent, npmmirror). A retry repairs an
  existing rootfs instead of downloading it again, so a deployment that failed
  in 0.2.x succeeds after updating the app.
- A first install needs network and ~600 MB free and takes a few minutes. It
  all lives under the app-private `<app support>/local-dsh/` directory
  (`rootfs/`, `tmp/`, `downloads/`, `staging/`) and is deleted when the app is
  uninstalled. There is no `logs/` directory: the controller keeps the visible
  log in memory.
- PRoot starts the guest as root (`--root-id`), so the one sandbox is the
  guest's home directory `/root` (the host side is `rootfs/root/`); DSH keeps
  its own state in `/root/.dsh`. `dsh web` runs with that as its working
  directory and `HOME`, binds `127.0.0.1` with a launch token, and is only ever
  opened in the in-app WebView. There is no `/workspace` directory.
- DSH's first-use Linux workspace lookup runs `xdg-user-dir DOCUMENTS` and
  refuses a missing answer or `$HOME`, so the runtime also provides the XDG
  Documents environment: `/root/.config/user-dirs.dirs` holds
  `XDG_DOCUMENTS_DIR="$HOME/Documents"` and `/root/Documents` is created from
  the host before every start (DSH creates the nested
  `deepseek-harness/default-workspace` itself). `xdg-user-dirs` is part of the
  base packages, and the installed binary is checked from the host on every
  start (no extra PRoot command); a rootfs installed by an older app version
  gets it from one `apt-get install` on its next start, and a failure there
  only logs and never blocks `dsh web`.
- The app opens the URL the server printed; it does not wait on a health
  endpoint first. The server prefers loopback port 3080 and falls back to a
  free port only when 3080 is taken, so the WebView origin (and DSH's cookies
  and local storage) survive app restarts.
- **The Office preview engine is optional and installed on request.** DSH
  renders `.doc`, `.docx`, `.ppt` and `.pptx` in its sidebar by converting them
  through `@deepseek-ai/libreoffice-kit-wasm`; when that package is missing the
  page answers "文档预览不可用" instead. It is LibreOffice compiled to
  WebAssembly (~146 MB unpacked) and nothing else uses it, so the deploy form
  offers it as a switch ("文档处理工具") and leaves it off by default. Choosing
  it installs the package in the DSH step's own npm project
  (`/opt/dsh/lib`, or the app's npm prefix on desktop), and the local
  management screen reports whether it is present and can install it later
  without touching the rest of the environment. The package is
  architecture-independent — it is WebAssembly, not a native build — so the
  same choice works on every local runtime.
- Updating DSH reinstalls the npm package, reruns the tree diet, and leaves
  sandbox data alone. The document tools survive an update: a project install
  rebuilds the tree from the manifest and prunes anything it did not ask for,
  so the runtime reads whether they were there before reinstalling DSH and
  puts them back when they were (on desktop and iSH the global install is
  additive and nothing is pruned).
  Removing the deployment deletes the rootfs, sandbox files, downloads and the
  assistant record in one confirmed action. Choosing another Ubuntu series
  re-provisions the rootfs; the previous one is swapped out atomically.
- PRoot is user-space syscall tracing, not a VM: expect slower shell work than
  a native process. The first install downloads the image and Node; later
  starts download nothing, but the model still needs a network connection.
- `git` and `ripgrep` are not in the image; DSH's shell tools can `apk add`
  them at runtime if needed (they are not part of the install).

## iOS

- Deployment target 15.0 (Flutter's template default; libtailcat itself needs
  13+).
- In-app WebView, camera scanning. As on Android, the WKWebView is inset
  from the system UI drawn over it (`BrowserSafeArea`), so the home
  indicator does not cover the Harness's bottom row.
- Downloads from the page are saved into the app's Documents folder,
  exposed to the Files app as **Easy DSH**; see "Files downloaded from the
  Harness page".
- `NSLocalNetworkUsageDescription` is set: tailcat tries direct paths on the
  local network before falling back to a relay, and direct mode can reach a
  LAN Harness.
- `NSAppTransportSecurity` allows arbitrary loads **in Web content only**: a
  direct `dsh web` may be plain HTTP, and the WKWebView is the only client
  that loads it. The app's own metadata requests (Node LTS index, npm
  registry, checksum files) stay HTTPS.
- `ios/Runner/PrivacyInfo.xcprivacy` declares the two APIs the tailcat runtime
  touches (file timestamps `C617.1`, boot time `35F9.1`).
- CI builds with `--no-codesign`. Signing needs an Apple developer team.
- App updates: Settings checks GitHub Releases and offers the release page;
  the in-app APK installer exists on Android only.

### Local deployment (iSH)

- **arm64 devices only.** The iSH aarch64 kernel is an in-process threaded-code
  interpreter (no JIT entitlement); there is no usable x86_64 simulator slice
  on Intel Macs.
- iSH is GPLv3 with an additional App Store exception and is linked into the
  app, so an iOS build with local deployment is a **GPLv3 combined work**. The
  pinned iSH commit (`OpenMinis/ish-arm64`), the four patches applied to it,
  the build scripts, the bundled Alpine root filesystem and the full licence
  texts are in `ios/sandbox/` (`NOTICE`, `LICENSE-GPL-3.0`,
  `LICENSE-IOS-EXCEPTION`); see the root `NOTICE`.
- The Xcode project has a "Build iSH Sandbox" phase that runs
  `ios/sandbox/ensure_artifacts.sh` before Sources. It builds the static
  libraries with meson/ninja/llvm-lld and prepares the Alpine 3.24.4 rootfs
  (bash, coreutils, ca-certificates, xdg-user-dirs, nodejs 24.22.3,
  npm 11.12.1) as an iSH fakefs. `build.yml` caches `ios/sandbox/build` and
  `ios/sandbox/resources` by script/patch hash, so a cold CI run takes roughly
  half an hour and a warm one a few minutes.
- First run installs `@deepseek-ai/dsh@latest` inside the guest from npm
  (minutes under the emulator); later runs start the provisioned
  `dsh web --port N --no-open` on loopback and open the URL it prints.
- One environment, sandbox `/root` (the guest runs as root),
  `DSH_HOME=/root/.dsh`. The guest kernel boots in-process and cannot be
  "unbooted", so removing a booted
  environment writes a relaunch marker and finishes on the next app launch;
  the UI asks the user to restart.
- DSH's first-use Linux workspace lookup runs `xdg-user-dir DOCUMENTS` and
  refuses a missing answer or `$HOME`, so the runtime writes
  `/root/.config/user-dirs.dirs` (`XDG_DOCUMENTS_DIR="$HOME/Documents"`) and
  creates `/root/Documents` through the guest shell before every start; DSH
  creates the nested `deepseek-harness/default-workspace` itself. The bundled
  image ships `xdg-user-dirs`, and an environment extracted from an older
  image installs it with one `apk add` on its first start, best effort.
- **Swipe sidebars in the in-app WebView**, like Android: the injected script
  clicks the Harness's own controls, so DSH itself is unchanged. WKWebView
  delivers touches to the page, so both gestures work; a mouse in the Simulator
  does not produce touches.
- **Optional background running.** iOS suspends a backgrounded app, so a local
  `dsh web` (or a remote Harness page) normally pauses when the app leaves the
  foreground. The opt-in in **Settings** keeps the whole app running with the
  `audio` background mode and a looped silent buffer (see
  `ios/Runner/BackgroundKeepAlive.swift`); it starts no DSH. The app then
  survives backgrounding, subject to the system terminating it under memory
  pressure or the user swiping the app away. This is a sideloading feature:
  App Store Review Guideline 2.5.4 rejects background audio played only to
  keep an app alive. Use a remote assistant for a Harness that must be
  always on regardless of the device.

## macOS

- Deployment target 13.0.
- In-app WebView, camera scanning, image import.
- The in-app WebView's swipe sidebars need touch events; a trackpad does not
  deliver them, so on a Mac the Harness is reached through its own controls
  (and the injected script is present but stays dormant).
- Entitlements (`DebugProfile.entitlements`, `Release.entitlements`): network
  client and server (the loopback forwarder), camera, user-selected files
  (read-only), and the user's Downloads folder (read-write, for the files the
  Harness page downloads).
- Unsigned by CI; Gatekeeper will want a right-click → Open the first time.

### Local deployment

- Uses the host's Node when it is ≥ 24.9 **and** has a working npm; otherwise
  downloads the current LTS from nodejs.org into
  `<app support>/local-dsh/node/<version>/`, verifies the archive against
  nodejs.org's `SHASUMS256.txt`, and uses it from there. No admin rights, no
  system-wide changes.
- `@deepseek-ai/dsh@latest` is installed with `npm install -g --prefix
  <app support>/local-dsh/npm-global`; the server runs `dsh web --port N
  --no-open --host 127.0.0.1` with `HOME` (the `local-dsh/home/` sandbox) and
  `DSH_HOME` under the app support directory, and its output is appended to
  `local-dsh/logs/dsh-web.log`.
- The Release build keeps the App Sandbox enabled, so spawning the downloaded
  Node and npm from the app's own container is the one path a store-signed
  build must confirm on a real Mac; the CI macOS build is unsigned and does not
  exercise a local install.

## Windows

- WebView2 opens the Harness inside the app. Windows 10 with the Evergreen
  WebView2 runtime, which ships with current Windows and with Edge.
- No camera scanner: `mobile_scanner` has no Windows implementation. Pasting
  the address or importing a QR image both work.
- The in-app WebView's swipe sidebars work on a touch screen; a mouse does not
  produce page touch events.
- CI builds unsigned; there is no installer, the zip is the portable app.
- Downloads from the page are saved into the user's Downloads folder; see
  "Files downloaded from the Harness page".

### Local deployment

- Same scheme as macOS, with a portable Node `.zip` instead of a tarball
  (extracted with the archive package) when the system Node is missing or too
  old. npm and dsh are launched through their `.cmd` shims; child processes are
  killed as a tree (`taskkill /T /F`) when the server stops.
- The child inherits `USERPROFILE`/`APPDATA` (only `HOME` is redirected), so a
  system npm may read the user's `.npmrc`; acceptable, but not as isolated as
  the POSIX and guest runtimes.

## Linux

- The tunnel runs in the app exactly as elsewhere, but the harness opens in the
  default browser: the Flutter ecosystem has no embeddable WebView for Linux
  that the client could rely on.
- The same is true for camera scanning; pasting and image import work.
- Needs the usual desktop build dependencies: `clang`, `cmake`, `ninja-build`,
  `pkg-config`, `libgtk-3-dev`, `libblkid-dev`, `liblzma-dev`.
- `linux/packaging/` holds a `.desktop` entry and icons for anyone building a
  package.

### Local deployment

- Same host scheme as macOS: system Node if it meets ≥ 24.9 with npm,
  otherwise a portable LTS downloaded and checksum-verified into the app
  support directory; `dsh web` runs on loopback and the UI opens in the system
  browser.

## Shared

- Ports: a plugin assistant's harness door listens on the server's virtual port
  13080 (the far side of the panel's forward), and the app binds loopback port
  18080 by default. A direct assistant uses the port in its stored origin. A
  local assistant with port 0 uses 3080 when it is free and otherwise a free
  loopback port, decided before `dsh web` starts, so the browser's address is
  always truthful; an explicit port is used as-is.
- One live session at a time. Switching assistants disconnects the previous
  one.
- The book of assistants lives in the app support directory
  (`assistants.json`), written atomically and restricted to the owner on
  desktop. Version 1's `servers.json` is read once when `assistants.json` does
  not exist yet and every saved server becomes a plugin assistant; the old
  file is left untouched. The book contains client private keys, direct launch
  tokens and environment values: treat it like a password file.
- Direct mode stores the origin plus the launch token `dsh web` printed. The
  token is a one-use process credential exchanged for the browser's session
  cookie; it is never rendered in full or logged, and it is only loaded when
  the Harness page opens (the in-app WebView, or the system browser on a
  platform without one), so the server can answer that first request with the
  cookie. A local deployment follows the same handshake.
- Auto-open is exclusive: at most one assistant is opened when the app starts.
  A remote assistant connects and the UI opens; a local one starts its
  environment first, and lands on its management screen when the environment
  is not installed yet. The app reads whether the environment exists before the
  first frame (`LocalController.hydrate`, a probe with no guest command), so a
  working deployment is never mistaken for a missing one.
- A selected local assistant warms its `dsh web` after the first frame and
  again when the app comes back to the foreground. The management screen then
  shows the real start step ("Preparing the environment" / "Starting the Linux
  environment") and the newest server output line instead of a bare spinner;
  a `dsh web` that dies on its own moves the screen to a failed state with
  "DSH stopped unexpectedly" instead of leaving it claiming to run.

## In-app WebView gestures

Where the Harness is drawn inside the app (Android, iOS, macOS, Windows) the
app injects one user script after the page loads. It adds the swipes a touch
user expects without changing DSH. The gesture is not an edge gesture: a
qualifying horizontal swipe may start anywhere on the page.

- a right swipe opens the left sidebar; when that sidebar is open in drawer
  layout any qualifying horizontal swipe closes it, and on a wide layout where
  it is docked open the swipe is ignored rather than collapsing it;
- a left swipe opens the right sidebar (or closes it when it is open);
- while a sidebar covers the page, any qualifying horizontal swipe closes it:
  the phone-width left drawer, and a right sidebar drawn fullscreen (the
  default below 768 px wide, so a phone in portrait). Opening the other
  sidebar underneath a covering one would leave two panels fighting for the
  same screen, so the swipe never does that;
- a right sidebar that is only docked (push) closes when the swipe starts on
  the panel itself, in either direction; a swipe beside it keeps the direction
  rule.

The phone-width left drawer is itself a modal dialog in DSH's DOM: it covers
the page and holds focus. The script excludes that one dialog from the
page-dialog rule, so the close swipe works on the drawer's whole surface,
not only on the strip of page beside it. Any other dialog — including one
opened above the drawer — keeps its touches.

The script never prevents the page's own touch behaviour; it clicks the
Harness's own sidebar controls (the `data-sidebar-*` elements of the installed
DSH web client), so the action is exactly the one the UI button performs. A
page without those controls (a sign-in window, a reloaded error page) ignores
the swipe. Only the main Harness page receives the script; in-app windows
opened by the page do not.

Thresholds: the touch travels at least 56 px horizontally, is at least 1.4
times more horizontal than vertical, ends within 700 ms, and is a single
finger. The page keeps the touches it owns: a touch that starts in a text
field, in a page modal dialog or inside a region that scrolls horizontally (a
code block, a wide table) never becomes a swipe; a swipe that selects text is
dropped; and a swipe that starts on a link keeps the link's own tap while the
sidebar it would open is closed. A tap or a mostly-vertical scroll is left
alone.

Platform limits: Android's back gesture still takes swipes that begin at the
very edge when gesture navigation is selected, because Easy DSH does not
exclude the system back gesture (Android caps such exclusion at 200 dp per edge
and the system convention should keep working) — but the swipe no longer needs
the edge, so starting the finger anywhere else in the page works. macOS
trackpads and mice do not produce page touch events, and Windows needs a touch
screen.

## Files downloaded from the Harness page

The DSH web client saves a file by pointing an `<a download>` at a Blob (the
file tree's **Download** menu) or at a same-origin URL (the Session export),
then clicking it. A browser's download manager would take it from there; a
WebView has none, and DSH's own "download started" message would be the last
thing the user sees. Easy DSH closes that gap with a second injected script:
it takes both shapes of that click, reads the bytes with the page's own
credentials, and posts them to the app in base64 chunks. The app writes them
to a temporary file under its cache and hands only a finished file to the
platform, so a failed transfer never leaves a half file in Downloads. A toast
names the file and where it went; DSH is not modified.

- **Android 10+** saves into the shared Downloads folder through MediaStore,
  so the system Downloads app and any file manager list it, and no storage
  permission is involved. On Android 9 and older that folder would need
  `WRITE_EXTERNAL_STORAGE`, which this app does not ask for; the file goes into
  the app's own external `Download/` folder instead, and the toast says that
  uninstalling the app deletes it.
- **iOS** saves into the app's Documents folder. `UIFileSharingEnabled` and
  `LSSupportsOpeningDocumentsInPlace` expose that folder to the Files app as
  **Easy DSH**, which is the place the toast names.
- **macOS** saves into the user's Downloads folder; the sandboxed Release build
  gets there through `com.apple.security.files.downloads.read-write` in
  `Release.entitlements` (and the debug profile's copy). **Windows** saves into
  the user's Downloads folder too.
- **Linux** has no in-app WebView, so its Harness is a tab in the system
  browser and that browser's own download manager does the work.

Only the main Harness page receives the script; the in-app window DSH opens
for sign-in does not. Blob, `data:` and same-origin URLs are handled. An
`<a download>` pointing at another origin cannot be read with the page's
credentials and is left to the platform — in a WebView, that means it is not
saved; the app does not silently claim otherwise.

## Page permissions in the WebView

The in-app Harness can use the microphone when a Harness page or one of its
plugins calls `getUserMedia` for voice input. The app answers the WebView's
permission request for exactly one thing: the microphone, requested by the
page's own origin. A third-party frame, a popup on another origin, a camera
request, or a camera-and-microphone request is denied; the app does not pass
camera capture to a page.

- **Android** declares `RECORD_AUDIO` and `MODIFY_AUDIO_SETTINGS`, asks for
  `RECORD_AUDIO` at that moment (`MicrophoneChannel`), and grants the WebView
  request only after the system dialog allows it. WebView's audio manager needs
  both permissions before it opens a capture device; with only `RECORD_AUDIO`,
  `getUserMedia` fails with `NotReadableError: Could not start audio source`
  even after the user allows recording. `MODIFY_AUDIO_SETTINGS` is a normal
  install-time permission and adds no prompt. A refusal denies the page
  request; the page can ask again.
- **iOS and macOS** use the WebView's own capture prompt; the app bundle
  carries `NSMicrophoneUsageDescription`, and the macOS builds add the
  `com.apple.security.device.audio-input` entitlement for the sandbox.
- **Windows** lets WebView2 show its default permission prompt; Windows'
  microphone privacy setting still has the final say.
- **Linux** opens the Harness in the system browser, so the browser owns the
  permission.

The page URL and the request origin are compared as origins (scheme, host and
effective port), never by string prefix, so `https://host` and
`https://host:443` match while another port does not. The camera scanner's own
permission is separate and unchanged.

The WebView only exposes audio capture on a secure origin — https (the tunnel)
or localhost (the local deployment and the in-app forwarder) — so a direct
connection to a plain-http LAN address cannot ask for the microphone. That is
the web platform's rule, not the app's; the same page over https or localhost
can.

## Optional background running

Both mobile builds can keep the whole Easy DSH app alive after it is
backgrounded: the tunnel and Harness page of a remote connection, and a local
`dsh web` if one is running. It is off by default and the app-wide **Settings**
page owns the one switch. Turning it on starts no DSH and is not tied to one;
it is an app-level keep-alive and permission, not a per-server feature.

- Android holds a foreground service (`BackgroundRunService`) with an ongoing
  low-importance notification. The service also takes a partial wake lock only
  while a local server is running: the PRoot guest needs the CPU, a remote
  connection does not. The notification permission is asked when the user opts
  in; denying it keeps the option on but hides the receipt, and Settings offers
  the permission again. A battery optimisation exemption is a separate hint
  with a button to the per-app system page — without it the OS may still freeze
  the app on some vendors' builds. On vivo (and some other OEM builds) the
  vendor's own "后台耗电" page is the one that matters; the button opens the
  per-app exemption page and the hint names its wording ("允许后台耗电" /
  "允许后台高耗电"). The app cannot flip an OEM setting itself.
- iOS runs a looped silent buffer through `AVAudioEngine` with the `audio`
  background mode (`BackgroundKeepAlive.swift`), the only background mode a
  non-navigation, non-VoIP app has. There is no permission to ask; Settings
  explains what the audio is for.

The keep-alive is app-wide: it starts when the user turns the switch on and
stops when they turn it off. A local server starting or stopping never starts
or stops it — the only thing that follows the server is the wake lock — and the
switch never starts a server. When the OS kills the app everything inside it
dies; the next launch starts the environment again from its own state. Keeping
the app up costs battery — a local guest is real CPU work, and even an idle
foreground service keeps the process resident — so the option is a deliberate
user choice, not a default.

Android replaces the activity's Flutter engine when the task is swiped away, so
a launch after that has no in-memory server handle. The app therefore saves the
live `dsh web` port and process id in `local_server.json` in the app support
directory and, on the next launch, adopts the server only when that port still
refuses a tokenless request with `dsh web authentication required` — the same
exact answer a Harness gives. Stopping an adopted server signals the recorded
process id, since the new engine has no `Process` handle for it. A stale record (the process died, the environment was removed, or
another program now holds the port) is dropped and the launch starts a fresh
server, so a saved record can never point the UI at a stranger. The state
survives because the Harness auth cookie has a Max-Age and the WebView's cookie
store belongs to the still-alive app process.
