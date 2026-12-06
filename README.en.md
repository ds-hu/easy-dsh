# Easy DSH

A DeepSeek Harness client for phones, tablets and desktops. Three ways to reach a Harness: through the Tailcat plugin's tunnel, directly over HTTP(S) to a `dsh web` on your LAN or the internet, or by running a local DSH on this very device.

Easy DSH is an **unofficial** client, not affiliated with or endorsed by DeepSeek.

[中文](README.md)

![Desktop: three assistants and one live wire](docs/screenshots/home-dark.png)

## What it does

- **Three ways in, one list.** Adding an assistant asks whether it runs locally or remotely, and a remote one asks whether to use the plugin or a direct connection.
- **Plugin connection (recommended).** Scan or paste a `tc…` address and tailcat's tunnel handles traversal and relaying. Live latency is drawn on the wire: solid for a direct path, amber dashed when relayed.
- **Direct connection.** Paste the URL `dsh web` printed (launch token included), no plugin needed. The form probes the port, confirms it is a DSH, and measures one round trip before saving.
- **Local deployment.** Install a DSH that belongs to this device. No admin rights, no second machine.
- **Appearance follows the system.** Light or dark by default follows the system, and each can be pinned in **Settings**.
- **Local management, without the jargon up front.** Open, start, stop and update DSH, and browse its files. Anything technical or risky is folded away: the Ubuntu version, environment variables, reinstall and removal live under **Advanced settings**, while ports, Node, the log and sandbox paths live under **Details**. First-time setup only asks whether to install.
- **Fast local startup.** The selected local assistant prewarms its server right after the app starts and again whenever the app comes back, so opening it usually finds a warm server; the start path opens the interface as soon as `dsh web` prints its URL. While it starts, the screen names the real step (preparing the environment / starting the Linux environment) and the newest server line, and a `dsh web` that exits on its own reads as a failure instead of pretending to run. It prefers port 3080 and falls back to a free port when that is taken, so the login and page survive a restart.
- **Optional background running (Android and iOS).** After turning it on in **Settings**, the whole Easy DSH app keeps running when it leaves the foreground — even when the task is swiped away — with an ongoing notification on Android explaining it is running. It starts no local DSH and is not tied to one; Android asks for the notification permission and points you at unrestricted battery use (on vivo and some other phones, “Allow background power”). Desktop apps are not suspended the way a phone app is, so they have no such switch.
- **Full-screen swipe sidebars.** In the in-app Harness, swipe right anywhere on the page to open the left sidebar and left to open the right one (the same swipe closes it again); no need to start at a screen edge. Any horizontal swipe closes a sidebar that covers the page — the phone-width left drawer (on its whole surface, not only its edge) and a fullscreen right sidebar (the default on a phone in portrait) — instead of opening the other one underneath; a swipe that starts on a docked right sidebar closes that panel too. The app clicks DSH's own sidebar controls; DSH itself is not modified, and touches inside text fields, page dialogs and horizontally scrolling regions stay with the page.
- **A Harness page can use the microphone.** When a page or plugin asks through `getUserMedia`, Android requests the system recording permission first and then allows only that Harness page; iOS, macOS and Windows use the system/WebView's own capture prompt. Camera requests are not handed to the page.
- **Downloads from the Harness actually land somewhere.** Long-press a file name and choose Download, or export a Session: the file is saved into the system Downloads folder (on iOS, the Files app's Easy DSH folder; on Android 9 and older, the app's own Download folder) and a toast names the file and where it went.
- **In-app updates.** A launch check opens a dialog when a newer release exists: update now, open the release page, skip that version, or ask later. The gear in the top-right corner opens **Settings**, whose **App updates** group checks GitHub Releases at any time: on Android the APK for this device's ABI is downloaded and handed to the system installer; other platforms get the release page.
- **Back where you left off.** Close the Harness screen and open it again and it is still the page you left: the page stays alive for the app run instead of reloading. An app restart, or a local server that binds a new port, loads the UI again.
- **Open at launch.** Every assistant has an *Open this DSH when the app starts* switch, and only one can be the automatic one.

![Adding an assistant: where it runs comes first](docs/screenshots/add-choose.png)

## Using it

**Plugin connection (recommended):** open the Tailcat panel on the Harness machine and copy its `tc…` address or QR code; choose **Remote connection** → **Plugin connection (recommended)** and scan or paste it; if the server has an allowlist, add this device's public key first; connect, wait for the latency to settle, open the Harness.

**Direct connection:** start `dsh web` on the Harness machine; choose **Remote connection** → **Direct connection** and paste the full printed URL; once the probe answers, **Add and connect**. To reach it from another device, start it with `--host` and `--trusted-host`; prefer TLS for anything public.

**Local deployment:** choose **Local deployment**, then **Install DSH**; expand **Advanced settings** only when you want another Ubuntu release. The runtime, Linux image, Node.js and DSH are prepared in order, and the Harness opens when they are ready. The deployment runs as root and its sandbox is the root home directory `/root`; there is no separate `/workspace`, and **Files** browses that directory.

**Updating Easy DSH:** follow the launch dialog when it offers a newer release, or open the gear in the top-right corner → **Settings** → **App updates** and check by hand. Android picks the APK this device can run; upgrading a 0.2.x build to 0.3.0 needs one uninstall first (the old release signatures were not kept). That uninstall deletes the app's data, including a local environment and its sandbox files, so back those up first and then install 0.3.0 from the release page; every later release installs in place.

![Plugin connection: the device key](docs/screenshots/add-server.png)

![Phone: a relayed path and its probe history](docs/screenshots/detail-relayed.png)

## Platforms

| Platform | Harness UI | Camera scan | Local deployment |
| --- | --- | --- | --- |
| Android 8+ | in app | camera | yes (64-bit) |
| iOS 15+ | in app | camera | yes (arm64 devices) |
| macOS 13+ | in app | camera | yes |
| Windows 10+ | in app | — | yes |
| Linux | system browser | — | yes |

A local environment lives in the app's private storage and is removed with the app. How each platform does it, plus build requirements and limits, is in [docs/platforms.md](docs/platforms.md).

The theme follows the system; here is the empty state in light mode:

![Light theme: no assistants yet](docs/screenshots/empty-light.png)

## From source

```sh
flutter pub get
flutter gen-l10n
flutter run -d <device>
```

Artifacts come from GitHub Actions: `build.yml` builds all five platforms and `release.yml` publishes them plus `SHA256SUMS.txt` on a `v*` tag; end-to-end tests run the real tunnel in `e2e.yml`, see [docs/e2e.md](docs/e2e.md).

## Licence

Easy DSH's own code is [AGPL-3.0](LICENSE). The whale mark and icon come from DeepSeek Harness (MIT); the tunnel is [libtailcat](https://github.com/cuplivo/libtailcat) and [Tailcat](https://github.com/tailscale/tailcat) (BSD 3-Clause); the type is IBM Plex (OFL 1.1).

The local sandbox provisioning and the update flow are adapted from [Cuplivo](https://github.com/cuplivo/cuplivo) and its upstream [Kelivo](https://github.com/Chevey339/kelivo) (both AGPL-3.0); their authors retain the copyright.

Local deployment adds third-party runtimes: Android's Termux PRoot runs as separate processes (GPL-2.0-or-later and others); iOS links iSH under GPLv3 with its App Store exception, so **an iOS build with local deployment is a GPLv3 combined work**. Those parts stay under their own licences. See [NOTICE](NOTICE) for the full statement.
