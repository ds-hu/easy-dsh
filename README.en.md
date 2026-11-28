# Easy DSH

A Flutter client for DeepSeek Harness. It reaches a Harness in three ways: through the [Tailcat remote-access plugin](https://github.com/ds-hu/dsh-tailcat-remote)'s tunnel, directly over HTTP(S) to a `dsh web` on your LAN or the internet, or by running a local DSH on this very device.

Easy DSH is an **unofficial** client, not affiliated with or endorsed by DeepSeek. Plugin mode talks to a machine running the Tailcat remote-access plugin; direct and local modes need no plugin.

[中文](README.md)

![Desktop: the assistant rail and the live wire](docs/screenshots/home-dark.png)

## What it does

- **Three ways in, one list.** Adding an assistant asks where it runs — locally on this device, or remotely — and then how to reach it. All three modes live in the same book.
- **Plugin connection (recommended).** Scan or paste a `tc…` address and tailcat's tunnel does the rest: NAT traversal, a relay when it has to. The live latency is drawn on the wire — solid for a direct path, dashed with a named relay when relayed.
- **Direct connection.** Paste the URL `dsh web` printed (launch token included). No plugin, no tunnel. The form probes first: whether the port answers, whether it really is dsh web, and the round trip.
- **Local deployment.** Install a DSH that belongs to this device: PRoot + Ubuntu on Android (the version is picked at deploy time and the image is downloaded on demand, never shipped in the APK), iSH + Alpine on iOS, and the host's own Node on desktop — or a portable Node downloaded into the app's folder when the system lacks one. No admin rights at any point.
- **Local management.** The local DSH gets its own screen: start/stop, open the UI, check and update the DSH package, browse and edit the sandbox workspace, manage the environment variables passed to DSH, read the server log, and remove the whole environment.
- **Open at launch.** Every assistant has an *Open this DSH when the app starts* switch; only one assistant can be the automatic one.
- **Show your key.** In plugin mode every server gets its own client identity, shown right after adding so it is easy to put on the server's allowlist.
- **Built-in browser.** Android, iOS, macOS and Windows open the Harness inside the app with HTTP, WebSocket and SSE passing straight through; Linux uses the system browser.

![Phone: a relayed path and its probe history](docs/screenshots/detail-relayed.png)

## Using it

Tap **Add a DSH assistant**, then choose where it runs.

**Plugin connection (recommended)**

1. Open the Tailcat remote-access panel on the Harness machine and copy its `tc…` address or QR code.
2. **Remote connection** → **Plugin connection (recommended)**: scan, paste or import the code.
3. If the server has an allowlist, copy this device's public key into it first.
4. Connect. When the latency figure settles, open the Harness.

**Direct connection**

1. Start `dsh web` on the Harness machine (it prints `http://127.0.0.1:3080/?token=…`). To reach it from another device, start it with `--host <address> --trusted-host <the address you browse>`, or put a reverse proxy in front of it.
2. **Remote connection** → **Direct connection**, then paste the full printed URL (with its token). LAN or public, HTTP or HTTPS; for anything beyond a trusted network, prefer `--tls-cert` or a reverse proxy.
3. The form probes the origin; once it answers, **Add and connect**.

**Local deployment**

1. **Local deployment**. On Android, pick an Ubuntu LTS release (newest by default).
2. **Deploy**. The app prepares the runtime, the Linux image, base packages, Node.js and DSH in order, with a step list and a log.
3. Open the Harness when it is done; afterwards the assistant's detail or management screen starts, stops, updates and manages it.

![Adding an assistant: choosing the connection](docs/screenshots/add-server.png)

The theme follows the system; here is the empty book in light mode:

![Light theme: no assistants yet](docs/screenshots/empty-light.png)

## Platforms

| Platform | Harness UI | Camera scan | Local deployment | Local environment |
| --- | --- | --- | --- | --- |
| Android 8+ | in app | camera | yes (64-bit) | PRoot 5.1 + Ubuntu LTS |
| iOS 15+ | in app | camera | yes (arm64 devices) | iSH + Alpine |
| macOS 13+ | in app | camera | yes | system Node, or portable |
| Windows 10+ | in app (WebView2) | — | yes | system Node, or portable |
| Linux | system browser | — | yes | system Node, or portable |

Android ships one APK per ABI: `arm64` for almost every phone, `armv7` for older devices, `x86_64` for emulators. Local deployment needs 64-bit: Node.js no longer publishes 32-bit ARM Linux builds, so `armv7` supports plugin and direct connections only.

A local environment lives entirely in the app's private storage — image, Node, DSH and workspace — and uninstalling the app removes it. Details and build requirements are in [docs/platforms.md](docs/platforms.md).

## From source

```sh
flutter pub get
flutter gen-l10n
flutter run -d <device>
```

Artifacts come from GitHub Actions: `build.yml` builds all five platforms, and `release.yml` publishes the same set on a `v*` tag. End-to-end tests run in `e2e.yml` against a local DERP relay and a fake Harness door, through the real tunnel; see [docs/e2e.md](docs/e2e.md).

## Licence

Easy DSH's own code is MIT. The whale mark and app icon come from DeepSeek Harness (MIT); the tunnel is [libtailcat](https://github.com/cuplivo/libtailcat) and [Tailcat](https://github.com/tailscale/tailcat) (BSD 3-Clause); the type is IBM Plex (OFL 1.1).

Local deployment adds two third-party runtimes. Android's Termux PRoot binaries run as separate processes (GPL-2.0-or-later and others; see `android/app/src/main/jniLibs/NOTICE`). iOS links iSH under GPLv3 with its App Store exception, so **an iOS build that includes local deployment is a GPLv3 combined work** (pin, patches and source in `ios/sandbox/NOTICE`). See [NOTICE](NOTICE) for the full statement.
