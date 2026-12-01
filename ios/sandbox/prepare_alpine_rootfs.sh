#!/bin/bash
# Copyright (c) 2026 the Easy DSH authors.
# SPDX-License-Identifier: AGPL-3.0-only
#
# Build the Alpine aarch64 root filesystem that Easy DSH's iOS sandbox boots.
#
# The app boots an iSH fakefs root. That format is a host directory with
# `data/` (the guest tree, one host file per guest file) and `meta.db` (inode
# metadata: modes, owners, sizes, times). This script:
#
#   1. downloads the pinned Alpine minirootfs and verifies its SHA-256;
#   2. extracts it and lays down the directories iSH needs;
#   3. installs bash, coreutils, ca-certificates, xdg-user-dirs and Node.js +
#      npm *inside* the image with the host iSH CLI, so the guest's apk database
#      is real and runtime `apk add` still works;
#   4. copies iSH's Node compatibility shims (WebAssembly / fetch polyfills)
#      from the pinned iSH source into /lib;
#   5. converts the tree to fakefs with the host fakefsify and zips it to
#      resources/alpine-rootfs.zip, which the app bundles and extracts on
#      first use.
#
# The Alpine revision is pinned because the guest's Node must satisfy
# @deepseek-ai/dsh's `node >=24.9` engine. Alpine 3.24 main ships nodejs
# 24.22.3, which is why this is 3.24 and not an older series.
#
# Node is preinstalled at build time. Doing it at runtime instead would mean a
# ~30 MB apk download over the user's connection and several minutes of iSH
# emulation before the first Harness, for no benefit: the image has to be
# shipped anyway, and an immutable rootfs keeps first-run deterministic.
#
# Requirements: macOS, Xcode command line tools, the host iSH CLI and
# fakefsify built by build_ish.sh (ensure_artifacts.sh builds them first),
# curl, zip, tar, shasum. If `sqlite3` is available the WAL is checkpointed
# before zipping; otherwise the fakefs unmount at CLI exit has already done it
# and a leftover -wal file fails the build loudly.
#
# Output (gitignored):
#   ios/sandbox/resources/alpine-rootfs.zip
#   ios/sandbox/resources/VERSION
#   ios/sandbox/resources/.stamp
#
# Usage:
#   ios/sandbox/prepare_alpine_rootfs.sh
#   ios/sandbox/prepare_alpine_rootfs.sh clean
#   EASY_DSH_ROOTFS_FORCE=1 ios/sandbox/prepare_alpine_rootfs.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ISH_DIR="$SCRIPT_DIR/ish"
BUILD_DIR="$SCRIPT_DIR/build"
HOST_BIN_DIR="$BUILD_DIR/host/bin"
CACHE_DIR="$SCRIPT_DIR/.cache"
RESOURCES_DIR="$SCRIPT_DIR/resources"

# Pinned image. The checksum is the official .sha256 sidecar of the Alpine
# release (dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/).
ALPINE_VERSION="3.24.4"
ALPINE_SERIES="3.24"
ALPINE_ARCH="aarch64"
ALPINE_SHA256="4b14c18f7e90a063b61462ea1462a5732c154bf6adad594974fe6487cd98a8de"
ALPINE_MIRROR="https://dl-cdn.alpinelinux.org/alpine"
ALPINE_TARBALL="alpine-minirootfs-${ALPINE_VERSION}-${ALPINE_ARCH}.tar.gz"
ALPINE_URL="${ALPINE_MIRROR}/v${ALPINE_SERIES}/releases/${ALPINE_ARCH}/${ALPINE_TARBALL}"

# One line in resources/VERSION. Bump when the rootfs content changes in a way
# the app should notice even if the Alpine revision stays the same.
ROOTFS_REVISION="r2"

log()  { printf '\033[0;34m[ish-rootfs]\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[0;32m[ish-rootfs]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[0;31m[ish-rootfs] error:\033[0m %s\n' "$*" >&2; exit 1; }

for candidate in /opt/homebrew /usr/local; do
    if [ -x "$candidate/bin/brew" ]; then
        export PATH="$candidate/bin:$PATH"
        break
    fi
done

rootfs_stamp() {
    local ish_sha
    ish_sha="$(git -C "$ISH_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
    {
        printf 'alpine=%s\n' "$ALPINE_VERSION"
        printf 'alpine_sha256=%s\n' "$ALPINE_SHA256"
        printf 'revision=%s\n' "$ROOTFS_REVISION"
        printf 'ish=%s\n' "$ish_sha"
        printf 'patches='
        shasum -a 256 "$SCRIPT_DIR"/patches/*.patch 2>/dev/null |
            awk '{print $1}' | shasum -a 256 | awk '{print $1}'
        printf 'script='
        shasum -a 256 "$SCRIPT_DIR/prepare_alpine_rootfs.sh" | awk '{print $1}'
        printf 'build='
        shasum -a 256 "$SCRIPT_DIR/build_ish.sh" | awk '{print $1}'
    }
}

stamp_is_fresh() {
    local expected="$1"
    [ -f "$RESOURCES_DIR/.stamp" ] || return 1
    [ -f "$RESOURCES_DIR/alpine-rootfs.zip" ] || return 1
    [ -f "$RESOURCES_DIR/VERSION" ] || return 1
    [ "$(cat "$RESOURCES_DIR/.stamp")" = "$expected" ] || return 1
    return 0
}

require_tools() {
    command -v curl >/dev/null 2>&1 || die "curl is required"
    command -v tar >/dev/null 2>&1 || die "tar is required"
    command -v zip >/dev/null 2>&1 || die "zip is required"
    command -v shasum >/dev/null 2>&1 || die "shasum is required (macOS ships it)"
    if [ ! -x "$HOST_BIN_DIR/ish" ] || [ ! -x "$HOST_BIN_DIR/fakefsify" ]; then
        log "host iSH tools are missing; building them"
        "$SCRIPT_DIR/build_ish.sh" host
    fi
    [ -x "$HOST_BIN_DIR/ish" ] || die "host iSH CLI not found at $HOST_BIN_DIR/ish"
    [ -x "$HOST_BIN_DIR/fakefsify" ] || die "fakefsify not found at $HOST_BIN_DIR/fakefsify"
}

download_alpine() {
    mkdir -p "$CACHE_DIR"
    local tarball="$CACHE_DIR/$ALPINE_TARBALL"
    if [ -f "$tarball" ] && [ "$(shasum -a 256 "$tarball" | awk '{print $1}')" = "$ALPINE_SHA256" ]; then
        log "using cached $ALPINE_TARBALL"
        return
    fi
    rm -f "$tarball"
    log "downloading $ALPINE_URL"
    curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 \
        --progress-bar -o "$tarball" "$ALPINE_URL"
    local actual
    actual="$(shasum -a 256 "$tarball" | awk '{print $1}')"
    if [ "$actual" != "$ALPINE_SHA256" ]; then
        rm -f "$tarball"
        die "Alpine checksum mismatch: got $actual, expected $ALPINE_SHA256"
    fi
    ok "Alpine $ALPINE_VERSION verified ($ALPINE_SHA256)"
}

# The tree is configured before conversion so the guest's first boot has the
# directories and files iSH expects. Anything requiring the guest kernel
# (apk, node) runs after fakefsify through the host ish CLI.
configure_tree() {
    local tree="$CACHE_DIR/alpine-tree"
    rm -rf "$tree"
    mkdir -p "$tree"
    log "extracting minirootfs"
    tar -xzf "$CACHE_DIR/$ALPINE_TARBALL" -C "$tree"

    # iSH creates some of these on boot, but having them in the image means a
    # freshly booted guest can write /tmp and /run before the app touches it.
    mkdir -p "$tree/dev/pts" "$tree/proc" "$tree/sys" "$tree/tmp" "$tree/run" \
        "$tree/root" "$tree/home" "$tree/lib"

    cat >"$tree/etc/apk/repositories" <<EOF
${ALPINE_MIRROR}/v${ALPINE_SERIES}/main
${ALPINE_MIRROR}/v${ALPINE_SERIES}/community
EOF

    # The guest's musl performs its own DNS over a socket that iSH maps onto a
    # host socket, so the build-time `apk add` run needs resolvers this machine
    # can reach. Use the CI machine's configured servers and fall back to
    # public ones; the app rewrites this file with the device resolvers at
    # boot, so this seed only matters for the build-time provisioning.
    local dns_servers=""
    if command -v scutil >/dev/null 2>&1; then
        dns_servers="$(scutil --dns 2>/dev/null \
            | sed -n 's/.*nameserver\[[0-9]*\] : \([^ ]*\).*/\1/p' \
            | awk '!seen[$0]++' | head -3)"
    fi
    if [ -z "$dns_servers" ] && [ -r /etc/resolv.conf ]; then
        dns_servers="$(sed -n 's/^nameserver[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' \
            /etc/resolv.conf | head -3)"
    fi
    if [ -z "$dns_servers" ]; then
        dns_servers="$(printf '1.1.1.1\n8.8.8.8')"
    fi
    : >"$tree/etc/resolv.conf"
    while IFS= read -r dns_server; do
        [ -n "$dns_server" ] || continue
        printf 'nameserver %s\n' "$dns_server" >>"$tree/etc/resolv.conf"
    done <<<"$dns_servers"
    ok "resolv.conf seeded with $(grep -c nameserver "$tree/etc/resolv.conf") resolver(s)"

    # A fixed, minimal environment for the app's commands and `dsh web`.
    # login-shell PATH puts /usr/local/bin first so a globally installed dsh
    # wins over any distro package.
    cat >"$tree/etc/profile.d/easy-dsh.sh" <<'EOF'
# Easy DSH sandbox defaults.
export HOME=/root
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LANG=C.UTF-8
export CHARSET=UTF-8
export TERM=xterm-256color
export NO_COLOR=1
cd /root 2>/dev/null || true
EOF

    # iSH's kernel injects --require=/lib/wasm-polyfill.js and
    # --require=/lib/fetch-polyfill.js into every node exec when those files
    # exist. They are part of the pinned iSH fork (GPLv3, see NOTICE): a pure
    # JS WebAssembly shim (undici's llhttp parser) and a lazy fetch() built on
    # native http/https. Without them jitless Node cannot fetch, which the DSH
    # installer needs. Copying them into the image at build time means the app
    # never has to patch the rootfs after it is extracted.
    local shim_dir="$ISH_DIR/app/RootfsPatch.bundle/files/lib"
    if [ ! -f "$shim_dir/wasm-polyfill.js" ] || [ ! -f "$shim_dir/fetch-polyfill.js" ]; then
        die "iSH Node shims not found under $shim_dir (pinned checkout incomplete?)"
    fi
    cp "$shim_dir/wasm-polyfill.js" "$tree/lib/wasm-polyfill.js"
    cp "$shim_dir/fetch-polyfill.js" "$tree/lib/fetch-polyfill.js"
    ok "rootfs tree configured"
}

convert_to_fakefs() {
    local tree="$CACHE_DIR/alpine-tree"
    local configured_tar="$CACHE_DIR/alpine-configured.tar.gz"
    local fakefs="$CACHE_DIR/alpine-fakefs"
    rm -f "$configured_tar"
    rm -rf "$fakefs"

    log "converting the tree to iSH fakefs"
    # macOS tar (bsdtar) is what fakefsify's libarchive reader is tested
    # against. --no-mac-metadata keeps extended attributes out of the image;
    # fakefs only stores the Linux metadata it understands.
    tar --no-mac-metadata -czf "$configured_tar" -C "$tree" . 2>/dev/null ||
        tar -czf "$configured_tar" -C "$tree" .
    "$HOST_BIN_DIR/fakefsify" "$configured_tar" "$fakefs"
    [ -d "$fakefs/data" ] || die "fakefsify produced no data/ directory"
    [ -f "$fakefs/meta.db" ] || die "fakefsify produced no meta.db"
    [ -f "$fakefs/data/bin/sh" ] || die "fakefs image has no /bin/sh"
    # Handed over through a global: log lines must never reach stdout, or the
    # path would be captured together with them.
    FAKEFS_DIR="$fakefs"
}

# Provision packages inside the guest. The host iSH CLI mounts the fakefs and
# runs real guest processes, so apk records the install in the image's own
# database exactly as a runtime `apk add` would.
install_packages() {
    local fakefs="$1"
    [ -d "$fakefs/data" ] && [ -f "$fakefs/meta.db" ] ||
        die "fakefs image is missing before provisioning: $fakefs"
    log "installing bash, coreutils, xdg-user-dirs, nodejs and npm inside the image (a few minutes)"
    local provision_log="$CACHE_DIR/apk-provisioning.log"
    if ! "$HOST_BIN_DIR/ish" -f "$fakefs" /bin/sh -ec '
        set -eu
        apk add --no-cache --no-progress bash coreutils ca-certificates xdg-user-dirs nodejs npm
        mkdir -p /root/.dsh /dev/pts /proc /sys /tmp /run
        node --version
        npm --version
        bash --version | head -n 1
    ' >"$provision_log" 2>&1; then
        cat "$provision_log" >&2
        die "apk provisioning failed inside the iSH guest"
    fi
    tail -n 5 "$provision_log" >&2

    # The kernel injects --jitless and friends into every node exec; prove the
    # binary actually starts under the emulator before shipping the image.
    log "verifying Node.js inside the emulator"
    "$HOST_BIN_DIR/ish" -f "$fakefs" /bin/sh -ec '
        set -eu
        node -e "if (process.version.localeCompare(\"v24.9.0\", undefined, {numeric: true}) < 0) process.exit(3); console.log(process.version)"
        test -x /usr/bin/npm
        command -v bash >/dev/null
        # `dsh web` resolves its first default workspace with
        # `xdg-user-dir DOCUMENTS` and refuses `$HOME`; the package provides
        # the command and the app writes the user-dirs file at start. A
        # missing binary here means the app cannot create that workspace.
        command -v xdg-user-dir >/dev/null
        # The app needs HTTPS to reach DeepSeek; without the bundle
        # the Node TLS handshake fails with an opaque certificate error.
        test -s /etc/ssl/certs/ca-certificates.crt
        awk "/BEGIN CERTIFICATE/{found=1} END{exit !found}" /etc/ssl/certs/ca-certificates.crt
        # iSH injects these into every node process; a missing file would
        # silently drop the WebAssembly/fetch emulation.
        test -s /lib/wasm-polyfill.js
        test -s /lib/fetch-polyfill.js
    ' || die "guest Node.js verification failed"

    ok "guest packages installed"
}

write_markers() {
    local fakefs="$1"
    # Markers are read by the app after extraction, before it boots the
    # kernel. They sit next to data/ and meta.db, not inside the guest tree.
    printf '%s\n' "alpine-${ALPINE_VERSION}-${ALPINE_ARCH}-ish-${ROOTFS_REVISION}" >"$fakefs/.version"
    printf '%s\n' "aarch64" >"$fakefs/.arch"
    printf '%s\n' "alpine-${ALPINE_VERSION}-ish" >"$fakefs/VERSION"
}

checkpoint_db() {
    local fakefs="$1"
    if command -v sqlite3 >/dev/null 2>&1; then
        # The CLI halts by unmounting, which closes sqlite and checkpoints the
        # WAL. Do it again explicitly; a -wal file in the zip would mean the
        # shipped metadata misses the apk install above.
        sqlite3 "$fakefs/meta.db" 'PRAGMA wal_checkpoint(TRUNCATE);' >/dev/null 2>&1 || true
    fi
    if [ -f "$fakefs/meta.db-wal" ] || [ -f "$fakefs/meta.db-shm" ]; then
        if command -v sqlite3 >/dev/null 2>&1; then
            rm -f "$fakefs/meta.db-wal" "$fakefs/meta.db-shm"
        else
            die "meta.db has a WAL sidecar and sqlite3 is unavailable to checkpoint it"
        fi
    fi
}

zip_rootfs() {
    local fakefs="$1"
    mkdir -p "$RESOURCES_DIR"
    local zip_path="$RESOURCES_DIR/alpine-rootfs.zip"
    rm -f "$zip_path" "$RESOURCES_DIR/VERSION" "$RESOURCES_DIR/.stamp"
    log "zipping the fakefs image"
    # Archive the *contents* of the fakefs root: data/, meta.db and the
    # markers all live at the archive root and are extracted next to each
    # other into <app support>/ish/rootfs.
    (
        cd "$fakefs"
        zip -q -r -X "$zip_path" . -x '*.db-shm' -x '*.db-wal'
    )
    [ -f "$zip_path" ] || die "failed to create $zip_path"
    cp "$fakefs/VERSION" "$RESOURCES_DIR/VERSION"
    cp "$fakefs/.version" "$RESOURCES_DIR/alpine-rootfs.version"
}

clean() {
    rm -rf "$CACHE_DIR"
    rm -f "$RESOURCES_DIR/alpine-rootfs.zip" "$RESOURCES_DIR/VERSION" \
        "$RESOURCES_DIR/alpine-rootfs.version" "$RESOURCES_DIR/.stamp"
    ok "cleaned rootfs cache and generated resources"
}

main() {
    require_tools
    local stamp
    stamp="$(rootfs_stamp)"
    if [ "${EASY_DSH_ROOTFS_FORCE:-0}" != "1" ] && stamp_is_fresh "$stamp"; then
        ok "alpine rootfs is up to date ($(cat "$RESOURCES_DIR/VERSION"))"
        return
    fi

    download_alpine
    configure_tree
    convert_to_fakefs
    [ -n "${FAKEFS_DIR:-}" ] || die "fakefs conversion did not produce a path"
    install_packages "$FAKEFS_DIR"
    write_markers "$FAKEFS_DIR"
    checkpoint_db "$FAKEFS_DIR"
    zip_rootfs "$FAKEFS_DIR"
    printf '%s' "$stamp" >"$RESOURCES_DIR/.stamp"

    # Keep the extracted fakefs out of the way; only the zip ships. The tar
    # and fakefs are cached so a rebuild skips download and conversion, but a
    # changed script forces the whole pipeline again.
    local size
    size="$(du -h "$RESOURCES_DIR/alpine-rootfs.zip" | cut -f1)"
    ok "alpine rootfs ready: $(cat "$RESOURCES_DIR/VERSION") ($size)"
}

case "${1:-}" in
    clean) clean ;;
    --help | -h)
        echo "Usage: $0 [clean]"
        echo "Builds ios/sandbox/resources/alpine-rootfs.zip from the pinned Alpine image."
        exit 0
        ;;
    *) main ;;
esac
