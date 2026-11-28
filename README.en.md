# Easy DSH

A Flutter client for DeepSeek Harness. Put your Harness on your phone, tablet and desktop: scan the code or paste the address, tap connect, and tailcat's tunnel does the rest.

Easy DSH is an **unofficial** client, not affiliated with or endorsed by DeepSeek. It talks to a machine running the [Tailcat remote-access plugin](https://github.com/ds-hu/dsh-tailcat-remote) on DeepSeek Harness.

[中文](README.md)

![Desktop: the server list and the live wire](docs/screenshots/home-dark.png)

## What it does

- **Scan and go.** Point the camera at the QR code in the Harness panel; on desktop, paste the address or import a screenshot of the code.
- **See the path.** Latency is probed live. A direct path is a solid line; a relayed one is dashed with the relay region named. The connection reads at a glance.
- **Show your key.** Every server gets its own client identity. The app shows your public key as soon as the server is added, so it is easy to put on the server's allowlist.
- **Keep several servers.** Each Harness keeps its address, identity and ports; rename, reorder and delete from the list.
- **Built-in browser.** Android, iOS, macOS and Windows open the Harness inside the app, with HTTP, WebSocket and SSE passing straight through.

![Phone: a relayed path and its probe history](docs/screenshots/detail-relayed.png)

## Using it

1. Open the Tailcat remote-access panel on the Harness machine and copy its `tc…` address or QR code.
2. In Easy DSH, tap **Add server** and scan, paste or import the code.
3. If the server has an allowlist, copy this device's public key into it first.
4. Connect. When the latency figure settles, open the Harness.

![Adding a server: the device key](docs/screenshots/add-server.png)

The theme follows the system; here is the empty book in light mode:

![Light theme: the empty book](docs/screenshots/empty-light.png)

## Platforms

| Platform | Harness UI | Camera scan | QR image import |
| --- | --- | --- | --- |
| Android 8+ | in app | camera | yes |
| iOS 15+ | in app | camera | yes |
| macOS 13+ | in app | camera | yes |
| Windows 10+ | in app (WebView2) | — | yes |
| Linux | system browser (tunnel in app) | — | yes |

Android ships one APK per ABI: `arm64` for almost every phone, `armv7` for
older devices, `x86_64` for emulators.

Linux has no embeddable WebView in the Flutter ecosystem, so the tunnel stays in the app and the page opens in the default browser. Details and build requirements are in [docs/platforms.md](docs/platforms.md).

## From source

```sh
flutter pub get
flutter gen-l10n
flutter run -d <device>
```

Artifacts come from GitHub Actions: `build.yml` builds all five platforms, and `release.yml` publishes the same set on a `v*` tag. End-to-end tests run in `e2e.yml` against a local DERP relay and a fake Harness door, through the real tunnel; see [docs/e2e.md](docs/e2e.md).

## Licence

MIT. The whale mark and app icon come from DeepSeek Harness (MIT); the tunnel is [libtailcat](https://github.com/cuplivo/libtailcat) and [Tailcat](https://github.com/tailscale/tailcat) (BSD 3-Clause); the type is IBM Plex (OFL 1.1). See [NOTICE](NOTICE).
