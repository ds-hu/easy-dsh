# Changelog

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
