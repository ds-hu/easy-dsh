# iSH patches

`ios/sandbox/build_ish.sh` fetches `OpenMinis/ish-arm64` at the pinned commit
`19c690c3b979c3addef38318231b93a2dcdbe990`, then applies every `*.patch` in
this directory before configuring meson. Applying is idempotent: a patch that
is already present (verified with `git apply --reverse --check`) is skipped,
and one that neither applies nor is present aborts the build with the patch
name, because that means the upstream commit moved under us.

These are GPLv3-derived modifications of the iSH source; `ios/sandbox/NOTICE`
records them as part of the combined work's corresponding source. Each patch
exists for a reason the app depends on; none is a general upstream fix that
should be sent upstream without discussion.

## 0001-kernel-exit-status.patch

`kernel/exit.c`. iSH's host CLI halts with `_exit(0)` after init dies, so the
`ish` binary always reports success. `prepare_alpine_rootfs.sh` provisions the
image by running `apk add` inside the guest through that CLI; without this
patch a failed apk transaction (bad mirror, missing package, full disk) would
silently produce a rootfs without Node and only fail on the user's device.
The patch passes init's wait status to `halt_system()` and exits with the
guest's code. This is an accepted upstream direction; we carry the minimal
version because the pinned commit predates it.

## 0002-kernel-uname-hostname-bounds.patch

`kernel/uname.c`. `do_uname()` copies the host's `nodename` into Linux's
65-byte `utsname.hostname` with `strcpy`. A macOS runner or a user device with a
long host name overflows the guest struct and aborts the host iSH CLI during
rootfs provisioning. Bound the copy with `snprintf`. No behaviour change for
normal names.

## 0003-fs-poll-host-managed-lifetime.patch

`fs/poll.c`. The pinned fork has a safety valve that force-exits a process
group after 60 seconds without progress when it has no controlling TTY and no
live children. That valve exists to reap hung V8/libuv exit paths, but it also
matches a healthy idle server: `dsh web`'s event loop can legitimately receive
no events for longer than 60 seconds while it waits for a browser, and would be
killed. The bridge stamps every command it starts with a non-zero, opaque
`group->fs_context` (iSH assigns no meaning to the field; it is already used by
the fork for per-group path routing). The patch adds `fs_context == 0` to the
valve condition, so host-managed commands are exempt while guest-spawned
processes keep the safety valve. This is the same shape as the host-managed
lifetime fix carried by sibling projects, expressed against the field that
exists in this commit instead of adding a new one.

## 0004-kernel-exec-optional-ld-preload.patch

`kernel/exec.c`. The fork force-injects `LD_PRELOAD=/lib/zero_free.so` into
every Node.js exec. That library is an OpenMinis production artifact (it zeros
large allocations to avoid stale V8 Zone pointers) and is not part of this
repository or the pinned fork; musl's dynamic loader would print a
missing-library warning on every Node start. The patch probes the file with the
same `generic_open`/`IS_ERR` pattern the fork already uses for its optional
`--require=` shims, and injects the preload only when the file is actually
present. Easy DSH therefore ships without the zeroing allocator and documents
that risk; the alternative (silently shipping a fake empty library or a
prebuilt binary of unknown provenance) is worse.

## Not patched, deliberately

* **jitless / WASM / fetch shims** — already implemented in the pinned fork:
  `kernel/exec.c` injects `--jitless`, `--no-lazy`, `--predictable`,
  `--max-old-space-size=512` and friends for Node, and conditionally
  `--require`s `/lib/wasm-polyfill.js` and `/lib/fetch-polyfill.js`.
  `prepare_alpine_rootfs.sh` copies those two GPLv3 JS files into the image, so
  no patch is needed.
* **Memory governor** — the fork exposes `ish_set_fork_guard()` (called from
  `sys_clone` before a task is created) and `ish_set_timer_tick_hook()`. The
  bridge's `ISHMemoryGovernor` samples the app's physical footprint and feeds
  the fork guard; no kernel change.
* **fakefs bind-mount stat device** — sibling projects patch this so `cp`
  across a static bind mount works. Easy DSH bind-mounts one *file*
  (`/etc/resolv.conf`) and exposes the workspace through the bridge's fakefs
  operations, not a bind mount, so the bug is not on our path. `importFile`
  copies bytes through a guest fd instead of mounting a host directory, which
  also keeps the workspace inside the fakefs and the app sandbox.
