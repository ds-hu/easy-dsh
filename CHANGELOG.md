# Changelog

## 0.4.6

- **Word and PowerPoint files preview in a local DSH.** DSH renders `.doc`,
  `.docx`, `.ppt` and `.pptx` in its sidebar by converting them through
  `@deepseek-ai/libreoffice-kit-wasm`, a package that is not a dependency of
  DSH itself, so a local deployment never had it and the page answered a
  preview with "文档预览不可用". The deploy form now offers it as a switch —
  **文档处理工具**, captioned 处理word pdf ppt 等等的用户可以勾选 — off by
  default because the engine is about 146 MB of WebAssembly that nothing else
  in the app uses.
- **An existing deployment can add it without being deployed again.** The
  local assistant screen says whether the document tools are installed and
  installs them into a running deployment, with the same step list and the
  same log as a deployment. Updating DSH leaves them alone; on Android, where
  the npm tree is a project that npm rebuilds from its manifest, an update
  puts back the package it pruned.

## 0.4.5

- **Android WebView microphone capture now actually starts.** The app declared
  and requested `RECORD_AUDIO`, but Android's WebView audio manager also needs
  the normal, install-time `MODIFY_AUDIO_SETTINGS` before it opens a capture
  device. Without it, the official voice-input plugin's `getUserMedia` failed
  with `NotReadableError: Could not start audio source` even after the
  recording permission was allowed, which read as "no microphone permission".
  The manifest now declares both; the runtime request and the page's
  own-origin check are unchanged.

## 0.4.4

- **The in-app Harness can use the microphone.** A page or plugin that calls
  `getUserMedia` now receives audio when the request comes from the Harness's
  own origin and asks only for the microphone. Android asks for `RECORD_AUDIO`
  at that moment and grants the page after the system dialog; iOS and macOS
  use WebKit's prompt with the bundle's usage description, macOS adds the
  audio-input sandbox entitlement, and Windows lets WebView2 prompt. Camera
  requests (including camera-and-microphone) stay denied, and a third-party
  frame's request is denied too.

## 0.4.3

- **Background running is an app-wide permission, not a local-DSH feature.**
  Turning it on in **Settings** already asked Android for the battery
  exemption, but the switch read as if it started a local DSH and the keep-alive
  only ran while one was up. It now holds the whole app: a remote connection,
  the Harness page and a local DSH all keep running, the switch starts no DSH,
  and the ongoing notification and copy say Easy DSH rather than a local server.
  The partial wake lock is still taken only while a local `dsh web` needs the
  CPU, so an idle remote session does not keep the device awake.
- **The Android battery button opens the page with the actual switch.** The
  "battery settings" hint now opens the app's own exemption page — on vivo the
  "后台耗电" screen — instead of the list of optimised apps, and the hint says
  that vivo and some other phones call the option "允许后台耗电" / "Allow
  background power". Android still requires the user to pick it; the app keeps
  the hint until the system reports the exemption, and never claims a vendor
  setting it cannot read.

## 0.4.2

- **Files the Harness page downloads now land in Downloads.** Long-pressing a
  file name and choosing **Download**, or exporting a Session, used to end at
  DSH's "download started" message: the page creates a Blob URL and clicks an
  `<a download>`, and a WebView has no browser download manager to take it
  from there. A second injected script now takes over both shapes of that
  click — the Blob anchor and a same-origin link, including DSH's detached
  Session-export anchor — reads the bytes with the page's own credentials, and
  streams them to the app in chunks. The app writes a temporary file and only
  hands a finished file to the platform: the shared Downloads folder on
  Android 10+, the app's own `Download/` folder on Android 9 and older (where
  the shared folder would need a storage permission this app does not ask
  for), the Files app's **Easy DSH** folder on iOS, and the user's Downloads
  folder on macOS and Windows. A toast names the file and where it went; a
  failed transfer says so instead of leaving the user with a file that does not
  exist.

## 0.4.1

- **The tunnel library follows the cuplivo fork's 0.8.0.** Easy DSH now pins
  `cuplivo/libtailcat` 0.8.0, which wraps Tailcat v0.8.0 (`b9491c13c639`) and
  keeps the fixes from the fork's earlier 1.1.0 pin: zero-capacity UDP reads
  now consume a datagram, the UDP idle-timeout overflow and the connection
  addresses after a half close are fixed, a server stays up when a client
  resets first, TIME_WAIT is shortened to 5 seconds, a DERP map with null
  entries no longer crashes, and netcheck cleans up its sockets. The Dart API
  is unchanged; Settings reports `libtailcat 0.8.0`. The prebuilt libraries
  still come through the build hook's download-and-verify path, now from that
  fork's releases.
- **Background running is an app setting now.** The Android and iOS opt-in
  that keeps a local `dsh web` alive after the app leaves the foreground moved
  from one deployment's **Advanced settings** to the app's **Settings** page.
  It is the same device preference and the same foreground service or silent
  audio keep-alive: the section still shows the live state, the notification
  and battery hints, and the one switch, but it is reachable without opening
  a local assistant. Desktop builds have no such switch and no longer show
  the section at all.

## 0.4.0

- **The local setup and management screens now speak to people who have never
  heard of Linux, PRoot, Node or npm.** First install is one honest paragraph
  plus one button; the Ubuntu release, the automatic port and the Node facts
  live under **Advanced settings** and **Details**. Management leads with the
  status, Open/Start/Stop, the installed DSH version and the file manager;
  environment variables, the Ubuntu release, reinstall and removal are under
  **Advanced settings**, while versions, paths, disk space and the server log
  are under **Details**. The same rule folds the technical rows of the
  assistant detail, About and the direct-address help away, and the unsupported
  platform state is a short "Unavailable" with an explanation instead of a
  sentence squeezed into a status row.
- **A local deployment that fails to start no longer looks uninstalled.** The
  controller reports the environment from its probe, not from the phase, so a
  stopped or crashed `dsh web` shows its real state and offers Start again (or
  the update path that actually applies) rather than proposing a reinstall.
  Distro discovery failures no longer turn a working deployment red, a later
  discovery clears only its own error, and changing an environment variable now
  restarts a running server just like changing its port.
- **Connections can be cancelled and servers stopped while they boot.** A
  connect that is still starting can be disconnected or deleted without being
  resurrected by its own late callback; the local Stop action waits for an
  in-flight start instead of no-oping, and install/update wait for a boot
  before replacing the rootfs. A tunnel that is stopped during its first probe
  now stays stopped. A local server adopted after an engine restart is stopped
  through its recorded process id.
- **The book, preferences and extraction paths are harder to corrupt.** Every
  assistant mutation is serialized through one read-modify-write queue, so two
  quick saves cannot lose one another; private files use a unique temporary
  name and are restricted before their secrets are written; an unreadable book
  reaches the reset screen instead of crashing the launch. Direct origins and
  launch URLs are rebuilt from decoded path segments, so a percent-encoded path
  prefix keeps one encoding. Tar hard links resolve relative to their own
  folder instead of the archive root, uploads refuse to write through an
  existing symlink, and a malformed wrapped invite is rejected before it
  reaches the tunnel.
- **Smaller fixes.** A failed start keeps the app's background notification
  text intact and waits for the first localized text before starting the
  keep-alive; the directory picker's close button is explicit and the add sheet
  can no longer be dismissed by a stray tap in the middle of saving a key;
  empty renames explain the problem; a failed file-manager read keeps its
  breadcrumb so the user can go back; a guest hostname alias is added when the
  image already has a loopback line; and host architecture/native-info probes
  no longer cache an incomplete answer for the rest of the session.

## 0.3.7

- **Swipe-to-close works on the whole covering sidebar.** The phone-width left
  drawer is a modal dialog in DSH's DOM, so the injected gesture script used to
  treat every touch on the drawer's own surface as the page's, and only the
  narrow strip beside it could close the drawer. The script now excludes that
  one dialog: a horizontal swipe anywhere on the open drawer closes it, while
  text fields, page dialogs (including one opened above the drawer) and
  horizontally scrolling regions still keep their touches. And a swipe that
  starts on the right sidebar now closes it instead of opening the left sidebar
  underneath: any direction closes a fullscreen right panel — the default below
  768 px wide, so a phone in portrait — and a rightward swipe on a docked
  panel closes
  that panel too, while a swipe beside it still follows the direction rule.
  The macOS WebView e2e now serves a drawer with its real dialog role, a
  fullscreen right panel and a docked one, and replays swipes starting inside
  all of them.
- **A local DSH starts from a slimmer npm tree, and the start reports its
  cost.** A global `npm install -g` nests every exact-pinned dependency under
  its dependent (the current tree carries dozens of copies of zod), and DSH's
  loader probes that read-only tree thousands of times while PRoot translates
  every path lookup. The Android local runtime now installs DSH as a local npm
  project under `/opt/dsh/lib`: the project install hoists what it can, a second
  install with the remaining duplicated versions as direct dependencies lets
  npm keep one copy, and source maps and type declarations that `dsh web`
  never reads are removed. It changes neither DSH nor PRoot, pins only the
  version that was just installed, and is best effort: a tree that cannot be
  slimmed still boots. A deployment made by an older app version is rebuilt on
  its next DSH update. The local start log also reports the cold-start time
  split into stop, spawn and boot, so the gain is visible on a real phone.

## 0.3.6

- **The local deployment starts visibly, and the screen stops lying about it.**
  Starting a local Harness now names the step the device is doing — preparing
  the environment, then starting the Linux environment — and shows the newest
  `dsh web` output line under it, so a slow PRoot boot is visibly progressing
  instead of looking like a stuck spinner. If `dsh web` exits on its own the
  screen moves to a failed state ("DSH stopped unexpectedly. Start it again.")
  instead of continuing to claim a server that is gone. The home screen also
  reads whether the environment is installed before the first frame, with a
  probe that runs no guest command, so a working deployment is no longer
  mistaken for a missing one — the launch auto-open used to send it back to
  the setup screen. A selected local assistant now warms its `dsh web` right
  after the first frame and again when the app returns from the background,
  so the Harness usually opens on a server that is already booted. Nothing in
  DSH, PRoot or iSH was changed; the cold start of `dsh web` itself is the same.
- **Full-screen swipe sidebars in the in-app Harness.** A right swipe anywhere
  on the page opens the Harness's left sidebar and a left swipe anywhere opens
  its right sidebar (the same swipe closes an open one); no edge start is
  required, and while the phone-width left drawer is open any horizontal swipe
  closes it. The app injects one small user script into the page which clicks
  the Harness's own sidebar controls, so DSH itself is untouched; a page
  without those controls simply ignores the swipe. A wide layout never closes
  its docked left sidebar with a gesture, and the page keeps the touches it
  owns: taps, mostly-vertical scrolls, text fields, modal dialogs, horizontally
  scrolling regions and text selections stay untouched. Works on touch screens
  (Android, iOS, Windows touch); Android with gesture navigation still reserves
  swipes that start at the very edge for the system back gesture, and macOS
  trackpads produce no page touch events.
- **Optional background running for the local Harness (Android and iOS).** A
  switch in the local management screen keeps a local `dsh web` running after
  the app is backgrounded. Android holds a foreground service with an ongoing
  notification and a partial wake lock (the notification permission is asked
  when opting in; a battery-optimisation exemption is offered as a hint). iOS
  uses the `audio` background mode with a looped silent buffer, which the
  screen explains — this is a sideloading feature, since App Store guidelines
  reject background audio played only to keep an app alive. The keep-alive
  follows the server: it starts when the server starts (including during boot,
  so backgrounding halfway through a start cannot kill it) and stops when the
  server stops or the user turns the switch off. When Android swipes the task
  away it destroys the Flutter engine while the foreground service keeps the
  process (and `dsh web`) alive; the app remembers the live server's port and,
  on the next launch, reattaches to that server when its port still answers
  like a tokenless Harness instead of starting a second one and orphaning the
  first. It costs battery, it is off by default, and the OS may still end the
  app (and the server) under memory pressure or a task swipe; the next launch
  starts the environment again. Desktop builds have no such switch.

## 0.3.5

- **The local environment creates DSH's default workspace on the first
  open.** DSH resolves that workspace on Linux with `xdg-user-dir DOCUMENTS`
  and refuses a missing answer or `$HOME`; neither guest image (Ubuntu under
  PRoot, Alpine under iSH) shipped the tool, so the first open could not
  create the workspace and asked the user to pick a folder manually. Both
  environments now install `xdg-user-dirs`, map the XDG Documents directory to
  `/root/Documents` and create it before `dsh web` starts, so DSH creates
  `Documents/deepseek-harness/default-workspace` itself. A deployment made by
  0.3.4 installs the package once on its next start (one-time network use);
  nothing is deleted, and a Harness that already has a workspace is untouched.
- **Release notes are rendered as Markdown.** The launch update prompt and
  Settings → App updates showed GitHub's release body as truncated plain
  text, so headings, lists and links arrived raw. Both now render the whole
  note with the app's type and colours — headings, lists, quotes, tables,
  inline and fenced code, and links that open in the browser. The old
  six-line summary is gone.
- **The Harness page clears the system navigation bar.** The WebView is drawn
  edge to edge, so on a phone the navigation bar (or the home indicator)
  covered the Harness's bottom row. The page is now inset by the height the
  device reports — three-button bar, gesture bar, or a landscape side bar —
  and while the keyboard is open that inset collapses instead of stacking
  another gap on top of it.

## 0.3.4

- **Fix: signing in to the Harness account no longer whites out the page.**
  DSH starts its authorization in a new browser tab opened with
  `window.open()`; the embedded WebView was not told to open windows, so the
  new tab's first document replaced the Harness page with a blank one. The
  page's script, DSH's "waiting for sign in" dialog and the authorization tab
  were all lost, and refreshing only reloaded the blank document. The WebView
  now opens windows in an in-app window drawn over the Harness: the page stays
  alive behind it, the authorization page loads in the window, and closing the
  window returns to the page that opened it. This fixes the account sign-in on
  remote and local assistants, and `target="_blank"` links use the same window.
- **A blanked page repairs itself.** If a foreign document still replaces the
  Harness page, the page recovers its origin once instead of staying white, and
  Refresh reloads the Harness rather than the blank document.

## 0.3.3

- **The local deployment runs as root, without a `/workspace` directory.**
  The environment used to create `/workspace` and run `dsh web` there. It now
  uses the guest's own home, `/root`, as the working directory and `HOME`, and
  the file manager — renamed **Sandbox files** — opens that root. Deployments
  made by 0.3.2 have their `/workspace` files moved into the new home on first
  use (existing names win, nothing is deleted), so files stay reachable.
- **The local interface opens as soon as `dsh web` prints its URL.** The old
  start path waited for a separate HTTP health check after the URL, which cost
  a round trip on every launch; the printed URL is the readiness signal, and
  the app opens it directly. The same change applies to the desktop, PRoot and
  iSH runtimes.
- **A stable port: 3080 first.** An automatic local server (port `0`) now binds
  loopback 3080 when it is free and only falls back to another free port when
  3080 is taken. A stable origin keeps the WebView's cookies and local storage
  — and therefore the Harness login — across app restarts. An explicitly
  configured port is still used as-is.
- **The server warms before the screen opens.** Tapping a local assistant in
  the list starts the server in the background while the detail screen is
  pushed, and the connect tap reuses that start instead of launching a second
  `dsh web`. Concurrent start/refresh calls share one probe and one launch.
- **Version facts are cached in the ready marker.** Install and update record
  Node, npm and DSH versions in `.easy-dsh-ready`; the management screen reads
  them from disk instead of booting the guest three times. A deployment
  installed by an older version gets one combined guest probe, then the cache
  is written.
- **Removed dead paths and duplicated helpers** across the app and
  `easy_dsh_core`: the unused release-selection APIs, the iSH version
  comparator, write-only bookkeeping fields and unused test seams. The
  process-output helpers used by the runtimes are now shared instead of copied.

## 0.3.2

- **Fix: the local Harness opened on "dsh web authentication required".**
  `dsh web` prints `http://127.0.0.1:<port>/?token=…` and exchanges that token
  for its `dsh-auth-…` cookie; Easy DSH kept the token but opened the WebView on
  the tokenless origin, so every local deployment (and a direct Harness that
  needs a token) landed on DSH's 401 page. The session now carries the printed
  launch URL next to the origin, and the in-app WebView, its cookie-healing
  retry and "Open in browser" all load that URL first. The Android deployment
  e2e now proves the exchange against the real `dsh web`: anonymous request →
  401, token visit → redirect plus cookie, cookie request → the UI.
- **The local Harness no longer shows a latency.** A loopback round trip says
  nothing about the connection; the local instrument, the browser subtitle and
  the assistant tile now name the environment instead of printing a
  millisecond figure, and the probe strip is gone from the local instrument.
- **Updates now ask first.** When the launch check finds a newer release it
  opens a dialog with **Update now**, **Open the release page**, **Skip this
  version** and **Later**; the update progress and installer hand-off happen
  inside it. Skip is remembered (`update.json` in app support) for that tag
  only, and the Settings page still offers the release with a "Skip" note and a
  way to undo it.
- **The Harness screen keeps its page.** Closing the Harness screen and opening
  it again reattaches the same WebView page (the plugin's keep-alive) instead
  of reloading the root URL, so the user returns to the page and scroll
  position they left — like switching back to a browser tab. A session that
  goes offline or a local server that binds a new port releases the page.
- **The top-right corner is now a gear** that opens **Settings** (the former
  About page, which still carries the version, diagnostics and licences). The
  update check, appearance picker and update choices live there.

## 0.3.1

- **Fix: the Node.js step aborted with "node --version reported nothing".**
  The official Node.js Linux tarballs link `libatomic.so.1`, and
  `ubuntu-base` does not contain `libatomic1`. Node therefore died in the
  loader with exit 127 and an empty stdout, which the version probe only
  reported as "nothing" after a nearly finished download. The base step now
  installs `libatomic1`, re-checks the library on every install (so a rootfs
  created by 0.3.0 is repaired in place when the deployment is retried), and a
  failed version probe reports the loader's own message and exit code.

## 0.3.0

Both open fixes are about Android, and both replace a per-build accident with a
deliberate piece of the release process.

- **Fix: Android local deployment could never finish.** The `ubuntu-base`
  image ships an **empty** `/etc/resolv.conf`, and 0.2.x only wrote one when it
  was missing, so apt inside PRoot failed with
  "Temporary failure resolving 'ports.ubuntu.com'" on every device. The rootfs
  is now patched before it is swapped in: the resolver is rewritten with the
  phone's own DNS (when Android exposes it) plus AliDNS, DNSPod, 114DNS and the
  global resolvers; apt sources are rewritten to the fastest reachable mirror
  (official archive, Tsinghua, USTC, Aliyun, Tencent, Huawei) over plain HTTP
  because the first `apt-get update` runs before `ca-certificates` exists;
  Android's network GIDs, hosts, hostname, locale and apt retries/timeouts are
  fixed too. The Ubuntu archive, the Node.js tarball and the npm registry are
  downloaded from the first reachable mirror (npmmirror, Tsinghua, USTC,
  Huawei, Tencent), with the official URL as fallback, and release discovery
  also races the mirror listings. Retrying a deployment — or updating DSH —
  repairs an existing rootfs instead of downloading it again.
- **Fix: installing a new version collided with the old one.** Every 0.2.x
  release was signed by a debug key generated on that CI run, so each release
  had a different certificate and Android answered with
  "与现有软件包冲突". Releases are now signed by one fixed, committed key
  (`android/app/easy-dsh-release.p12`); `build.yml` verifies the certificate
  fingerprint before uploading, so a release can never silently change
  identity. The 0.2.x certificates cannot be recovered: the first 0.3.0 install
  needs one uninstall, and every release after that installs in place. That
  uninstall also deletes the app's data (a local environment and its
  workspace), so back the workspace up first; About explains both the
  uninstall and the data loss if the installer refuses the signature.
- **In-app updates.** About → App updates checks GitHub Releases, compares the
  version, picks the APK matching the device's ABIs, downloads it into the app
  cache, and hands it to the system package installer; desktop, iOS and an
  unknown-source refusal fall back to the release page. Checking and
  downloading degrade to a sentence, never a crash.
- **Release checksums.** Every release now also publishes `SHA256SUMS.txt`.
- **Licence: AGPL-3.0.** The local sandbox provisioning and the update flow are
  adapted from Cuplivo and its upstream Kelivo (both AGPL-3.0); the project is
  relicensed from MIT to AGPL-3.0 with attribution in `NOTICE`. Third-party
  parts (DeepSeek mark MIT, libtailcat/Tailcat BSD-3-Clause, Termux PRoot
  GPL-2.0+, iSH GPLv3 + App Store exception, IBM Plex OFL 1.1) keep their own
  licences.

## 0.2.1

- **Fix: Android deployment started with an error.** The local setup screen
  failed on its first frame with "Cannot modify an unmodifiable list" because
  the Ubuntu release listing was sorted in place. It is copied before sorting
  now, so the series picker loads and deployment starts.
- **Appearance.** The About page lets the app follow the system, or stay light
  or dark. The choice is stored in `appearance.json` and survives restarts; the
  app follows the system until a choice is made.
- Copy: local deployment now says it runs on the phone instead of claiming it
  works offline.

## 0.2.0

Three ways to a Harness, and one of them runs on the device.

- **Assistants replace servers.** Adding a DSH now starts with where it runs:
  local deployment or remote connection, and a remote one is reached through
  the Tailcat plugin (the existing tunnel) or directly over HTTP(S). The old
  `servers.json` is migrated into `assistants.json` on first read.
- **Direct connection.** Paste the URL `dsh web` printed, launch token
  included. The form probes the origin (reachability, whether it is a DSH,
  latency) before saving, and the WebView uses the token once to get its
  session cookie. No plugin, no tunnel.
- **Local deployment.** Install a DSH that belongs to the device: PRoot +
  Ubuntu on Android (64-bit; the LTS point release is picked at deploy time
  and downloaded on demand with SHA-256 verification), iSH + Alpine on iOS,
  and the host's Node or a portable Node LTS on macOS, Windows and Linux. No
  admin rights, nothing system-wide.
- **Local management.** Start, stop and reopen the local DSH; check and update
  the npm package; browse, edit, upload and delete files in the one workspace
  `/workspace`; manage the environment variables passed to DSH; read the
  server log; reinstall or remove the environment.
- **Open at launch.** Every assistant can be marked to open when the app
  starts, exclusively.
- **Clearer networking on mobile.** Android permits cleartext HTTP for
  user-added direct origins (not only loopback), and iOS allows HTTP loads in
  Web content only; the app's own metadata requests stay HTTPS.

## 0.1.2

- The embedded Harness view now closes with an ✕ instead of a back arrow: the
  button leaves the page, it does not go back in the page's history.

## 0.1.1

- Fix: on Android the embedded Harness page was refused with
  `net::ERR_CLEARTEXT_NOT_PERMITTED`, because Android blocks plain HTTP by
  default. The app now allows cleartext for `127.0.0.1` and `localhost` only,
  which is where the tunnel serves the page.
- The Android release is split per ABI (arm64, armv7, x86_64) instead of one
  fat APK carrying every copy of the native tunnel library.

## 0.1.0

The first release: a DeepSeek Harness client for phones, tablets and desktops.

- Add a harness by scanning its QR code, pasting its `tc…` address, or picking
  a QR screenshot; every server keeps its own identity, ports and name.
- Show where the tunnel runs: live latency on the wire, solid for a direct
  path, dashed amber for a relay, with the relay region and round-trip time.
- Show the device's public key before connecting, so it can be added to the
  server's allowlist.
- Render the Harness UI in an embedded WebView on Android, iOS, macOS and
  Windows; on Linux the tunnel stays in the app and the page opens in the
  system browser.
- Follow the system theme; the dark theme is the design's home.
