# Pinned Android PRoot runtime

`proot-5.1.107.92.tar.xz` holds the 12 runtime libraries for ARMv7, ARM64 and
x86_64 that the Android local deployment executes inside the app's native
library directory. It is the pinned Termux artifact:

- PRoot 5.1.107.92 (`libproot_exec.so`, `libproot_loader.so`)
- libtalloc 2.4.3 (`libtalloc.so`)
- libandroid-shmem 0.7 (`libandroid-shmem.so`)

Archive SHA-256 (checked by `tool/fetch_proot.sh` before extraction):

    cc1c95d5638b7d1633a8af70b74845de9b2779dfcd81027b0bd214530e4efcd1

The archive is kept in git because Termux's rolling package pool removes old
versions, so a build must not depend on the pool still serving this pin. The
Android build restores the libraries with `tool/fetch_proot.sh`, which verifies
the archive and every extracted file against `tool/proot_checksums.txt` before
installing anything into `android/app/src/main/jniLibs/<abi>/`; those `.so`
files are gitignored and rebuilt on demand.

These are third-party binaries with their own licenses (PRoot
GPL-2.0-or-later, libtalloc LGPL-3.0-or-later, libandroid-shmem BSD-3-Clause),
not part of Easy DSH's AGPL-3.0-licensed source. They are executed as separate
processes, never linked into the app. The full notice, upstream sources and
per-file SHA-256s are in
[`android/app/src/main/jniLibs/NOTICE`](../../android/app/src/main/jniLibs/NOTICE).

## Updating the pin

1. Fetch the new `proot`, `libtalloc` and `libandroid-shmem` `.deb` files from
   the Termux package pool (`https://packages.termux.dev/apt/termux-main/`) for
   `arm`, `aarch64` and `x86_64`, and unpack
   `data/data/com.termux/files/usr/bin/proot` /
   `libexec/proot/loader` and the two libraries from each.
2. Repack them as `<abi>/libproot_exec.so`, `<abi>/libproot_loader.so`,
   `<abi>/libtalloc.so` and `<abi>/libandroid-shmem.so` (the regular-file
   layout this archive uses; `tar -cJf proot-<version>.tar.xz <abi>/...`).
3. Replace this archive, update the archive SHA-256 above and in
   `tool/fetch_proot.sh`.
4. Update `tool/proot_checksums.txt`, `android/app/src/main/jniLibs/NOTICE`,
   and the package versions here together.
5. Rebuild Android in CI; `tool/fetch_proot.sh` fails the build on any
   checksum mismatch or missing library.
