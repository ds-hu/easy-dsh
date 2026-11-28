# Changelog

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
