# Changelog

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
