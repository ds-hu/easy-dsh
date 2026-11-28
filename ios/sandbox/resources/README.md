# Sandbox resources (generated)

This directory holds the build artefacts the in-app iSH environment needs:

- `alpine-rootfs.zip` — the fakefs image of Alpine 3.24.4 (aarch64) with
  Node.js and DSH's prerequisites, produced by `prepare_alpine_rootfs.sh`.
  This is the one file the app reads at runtime.
- `libvdso.so.elf` — the aarch64 guest VDSO linked into `libish.a` (the kernel
  `incbin`s it at build time), produced by `build_ish.sh`. The app does not
  read it; the copy keeps the cached artifact set self-describing and lets
  `ensure_artifacts.sh` prove the cross toolchain produced a real ELF rather
  than a stub. It is bundled through the folder reference and costs a few
  kilobytes.

Both are gitignored and rebuilt from `build_ish.sh` /
`prepare_alpine_rootfs.sh` at build time. They are bundled through the folder
reference to this directory in `ios/Runner.xcodeproj`, so the Xcode project
needs the directory to exist when the project is planned even on a clean
checkout; this file exists only for that reason and is never used at runtime.

`VERSION`, `alpine-rootfs.version` and `.stamp` are adjacent bookkeeping files
that let the scripts skip work; they are bundled too but the app ignores them.
