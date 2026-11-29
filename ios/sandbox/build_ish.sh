#!/bin/bash
# Copyright (c) 2026 the Easy DSH authors.
# SPDX-License-Identifier: AGPL-3.0-only
#
# Build the iSH aarch64 static libraries for the Easy DSH iOS sandbox.
#
# Easy DSH runs a DeepSeek Harness inside an in-process aarch64 Linux userland
# (iSH) on iOS. This script cross-compiles the kernel, the asbestos CPU
# emulator and fakefs from OpenMinis/ish-arm64 at a pinned commit, and also
# builds the host-side `ish` CLI and `fakefsify` that
# prepare_alpine_rootfs.sh uses to provision the Alpine image.
#
# iSH is GPLv3 (with an iOS App Store exception); this script downloads it at
# build time into ios/sandbox/ish/ (gitignored) and never vendors it. See
# ios/sandbox/NOTICE for the licence text we ship and the exact source pin.
#
# Adapted from the upstream GPL-3.0 build recipe in
# OpenMinis/OpenMinis deps/build_ish.sh (commit 09fc199928de), rewritten for
# this repository: artifact stamps, loud failures, SDK-slice directories and
# a separated host-tool build. Changes are ours; the upstream meson invocation
# and output layout are the contract of the iSH fork.
#
# Requirements (macOS only, run by ensure_artifacts.sh or by hand):
#   xcode-select --install
#   brew install meson ninja llvm lld libarchive
#
# Output (all gitignored):
#   ios/sandbox/build/iphoneos/          libish.a libish_emu.a libfakefs.a
#   ios/sandbox/build/iphonesimulator/   same, only with `all`/simulator target
#   ios/sandbox/build/include/ish/       headers (+ generated cpu-offsets.h)
#   ios/sandbox/build/host/bin/          ish, fakefsify (host CLI tools)
#   ios/sandbox/resources/libvdso.so.elf guest VDSO (incbin'd into libish.a)
#
# Usage:
#   ios/sandbox/build_ish.sh [iphoneos|iphonesimulator|all|host|clean]
#
# With no argument: EASY_DSH_ISH_SDK, else PLATFORM_NAME (Xcode script phase),
# else iphoneos. Device is the only slice Easy DSH ships; simulators are
# opt-in because the x86_64 simulator cannot run the aarch64 emulator at all
# (the asbestos engine has no x86_64 host gadgets).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ISH_DIR="$SCRIPT_DIR/ish"
BUILD_DIR="$SCRIPT_DIR/build"
INCLUDE_DIR="$BUILD_DIR/include/ish"
RESOURCES_DIR="$SCRIPT_DIR/resources"
PATCH_DIR="$SCRIPT_DIR/patches"

# Pinned upstream source. OpenMinis/OpenMinis main tracks this exact commit
# in its deps/ish gitlink (checked 2026-08-18). Bump both together, and keep
# ios/sandbox/NOTICE in sync.
ISH_REPO="${ISH_REPO:-https://github.com/OpenMinis/ish-arm64.git}"
ISH_SHA="${ISH_SHA:-19c690c3b979c3addef38318231b93a2dcdbe990}"

IOS_DEPLOYMENT_TARGET="${IOS_DEPLOYMENT_TARGET:-15.0}"

log()  { printf '\033[0;34m[ish-build]\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[0;32m[ish-build]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[ish-build]\033[0m %s\n' "$*"; }
die()  { printf '\033[0;31m[ish-build] error:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Toolchain discovery
# ---------------------------------------------------------------------------
# An Xcode script phase inherits a minimal PATH; Homebrew is not on it. Find
# Homebrew through its documented locations rather than assuming PATH, and
# fail loudly if a tool the build needs is absent: a silent fallback here
# produces libraries with a missing VDSO or wrong linker, which is much harder
# to diagnose than a missing formula.
setup_toolchain() {
    BREW_PREFIX=""
    for candidate in /opt/homebrew /usr/local; do
        if [ -x "$candidate/bin/brew" ]; then
            BREW_PREFIX="$candidate"
            break
        fi
    done
    if [ -z "$BREW_PREFIX" ] && command -v brew >/dev/null 2>&1; then
        BREW_PREFIX="$(brew --prefix)"
    fi
    if [ -z "$BREW_PREFIX" ]; then
        die "Homebrew not found. Install it, then: brew install meson ninja llvm lld libarchive"
    fi
    export PATH="$BREW_PREFIX/bin:$PATH"

    command -v meson >/dev/null 2>&1 || die "meson not found. brew install meson"
    command -v ninja >/dev/null 2>&1 || die "ninja not found. brew install ninja"

    LLVM_PREFIX=""
    for candidate in "$BREW_PREFIX/opt/llvm" "$BREW_PREFIX/opt/llvm@21" "$BREW_PREFIX/opt/llvm@20"; do
        if [ -x "$candidate/bin/clang" ]; then
            LLVM_PREFIX="$candidate"
            break
        fi
    done
    [ -n "$LLVM_PREFIX" ] || die "Homebrew LLVM not found. brew install llvm (needed for the aarch64 guest VDSO)"
    export EASY_DSH_LLVM_CLANG="$LLVM_PREFIX/bin/clang"

    # lld is a separate, keg-only formula on Homebrew. The VDSO link uses
    # `-fuse-ld=lld`, and clang looks for ld.lld next to itself and then on
    # PATH, so add the keg's bin directory explicitly when it exists.
    if [ -x "$BREW_PREFIX/opt/lld/bin/ld.lld" ]; then
        export PATH="$BREW_PREFIX/opt/lld/bin:$PATH"
    fi
    if [ ! -x "$LLVM_PREFIX/bin/ld.lld" ] && ! command -v ld.lld >/dev/null 2>&1; then
        die "ld.lld not found. brew install lld"
    fi
    export PATH="$LLVM_PREFIX/bin:$PATH"

    command -v xcrun >/dev/null 2>&1 || die "xcrun not found; install the Xcode command line tools"
    xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 || die "the iphoneos SDK is not installed; open Xcode > Settings > Components"

    # fakefsify links Homebrew libarchive (the fakefs import reader).
    if [ ! -d "$BREW_PREFIX/opt/libarchive" ]; then
        die "libarchive not found. brew install libarchive"
    fi

    # Apple's `ar` comes from Xcode; it is what the cross file names.
    command -v ar >/dev/null 2>&1 || die "ar not found; install the Xcode command line tools"
}

# ---------------------------------------------------------------------------
# Source checkout (pinned, idempotent)
# ---------------------------------------------------------------------------
fetch_ish() {
    if [ -d "$ISH_DIR/.git" ] || [ -f "$ISH_DIR/.git" ]; then
        local current
        current="$(git -C "$ISH_DIR" rev-parse HEAD 2>/dev/null || true)"
        if [ "$current" = "$ISH_SHA" ]; then
            log "iSH source already at $ISH_SHA"
            return
        fi
        log "iSH source at ${current:-unknown}, replacing with $ISH_SHA"
        rm -rf "$ISH_DIR"
    elif [ -e "$ISH_DIR" ]; then
        die "$ISH_DIR exists but is not a git checkout; remove it and retry"
    fi

    log "fetching $ISH_REPO @ $ISH_SHA"
    mkdir -p "$ISH_DIR"
    git -C "$ISH_DIR" init -q
    git -C "$ISH_DIR" remote add origin "$ISH_REPO"
    # Fetch exactly the pinned commit. Shallow works for a commit hash with
    # GitHub's uploadpack.allowReachableSHA1InWant (enabled for public repos).
    if ! git -C "$ISH_DIR" fetch -q --depth 1 origin "$ISH_SHA"; then
        log "shallow fetch of the pin failed; fetching full history"
        git -C "$ISH_DIR" fetch -q origin
    fi
    git -C "$ISH_DIR" -c advice.detachedHead=false checkout -q "$ISH_SHA"
    local got
    got="$(git -C "$ISH_DIR" rev-parse HEAD)"
    [ "$got" = "$ISH_SHA" ] || die "iSH checkout is $got, expected $ISH_SHA"

    # The libraries we build do not reference deps/libapps; skipping the
    # submodules keeps the CI first build minutes shorter. If meson ever starts
    # requiring one, setup will fail loudly below.
    ok "iSH source ready at $ISH_SHA"
}

# ---------------------------------------------------------------------------
# Our patches
# ---------------------------------------------------------------------------
# The patches are part of the build contract: each one exists because the
# pinned fork needs a fix for the embedded, host-controlled use this app makes
# of it. patches/README.md explains every hunk. Apply is idempotent so a
# persistent gitignored checkout can be reused.
apply_patches() {
    local patch
    for patch in "$PATCH_DIR"/*.patch; do
        [ -e "$patch" ] || continue
        if git -C "$ISH_DIR" apply --reverse --check "$patch" >/dev/null 2>&1; then
            log "patch already applied: $(basename "$patch")"
            continue
        fi
        if ! git -C "$ISH_DIR" apply --check "$patch" >/dev/null 2>&1; then
            die "patch does not apply to $ISH_SHA: $(basename "$patch") (upstream source changed?)"
        fi
        git -C "$ISH_DIR" apply "$patch"
        ok "applied $(basename "$patch")"
    done
}

# ---------------------------------------------------------------------------
# Artifact stamp
# ---------------------------------------------------------------------------
# Everything that changes the output goes into the stamp: the pinned source,
# our patches, this script, the deployment target and the Xcode SDK version.
# A mismatch rebuilds from a clean meson directory instead of trying to guess
# what changed.
recipe_stamp() {
    local sdk="$1"
    local sdk_version
    sdk_version="$(xcrun --sdk "$sdk" --show-sdk-version 2>/dev/null || echo unknown)"
    {
        printf 'ish=%s\n' "$ISH_SHA"
        printf 'sdk=%s\n' "$sdk"
        printf 'sdk_version=%s\n' "$sdk_version"
        printf 'deployment=%s\n' "$IOS_DEPLOYMENT_TARGET"
        printf 'script='
        shasum -a 256 "$SCRIPT_DIR/build_ish.sh" | awk '{print $1}'
        printf 'patches='
        shasum -a 256 "$PATCH_DIR"/*.patch 2>/dev/null | awk '{print $1}' | shasum -a 256 | awk '{print $1}'
    }
}

stamp_matches() {
    local sdk="$1" expected="$2"
    [ -f "$BUILD_DIR/$sdk/.stamp" ] || return 1
    [ -f "$BUILD_DIR/$sdk/libish.a" ] || return 1
    [ -f "$BUILD_DIR/$sdk/libish_emu.a" ] || return 1
    [ -f "$BUILD_DIR/$sdk/libfakefs.a" ] || return 1
    [ -f "$BUILD_DIR/$sdk/libish_all.a" ] || return 1
    [ "$(cat "$BUILD_DIR/$sdk/.stamp")" = "$expected" ] || return 1
    return 0
}

# ---------------------------------------------------------------------------
# Cross file
# ---------------------------------------------------------------------------
write_cross_file() {
    local sdk="$1" cross_file="$2"
    local sdk_path target_triple
    sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
    if [ "$sdk" = "iphonesimulator" ]; then
        target_triple="arm64-apple-ios$IOS_DEPLOYMENT_TARGET-simulator"
    else
        target_triple="arm64-apple-ios$IOS_DEPLOYMENT_TARGET"
    fi
    mkdir -p "$(dirname "$cross_file")"
    cat >"$cross_file" <<EOF
# Generated by ios/sandbox/build_ish.sh. Do not edit; it is rebuilt per SDK.
[binaries]
# `-target` and its triple must be separate argv entries: meson passes every
# list element verbatim, and clang treats a single "-target triple" string as
# one unknown option (this is what broke the first CI run).
c = ['clang', '-target', '$target_triple', '-isysroot', '$sdk_path']
ar = '$(command -v ar)'
strip = '$(command -v strip || echo strip)'
pkg-config = 'false'

[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'

[built-in options]
c_args = ['-O2', '-fno-common']
c_link_args = ['-isysroot', '$sdk_path', '-L$sdk_path/usr/lib']

[properties]
needs_exe_wrapper = true
sys_root = '$sdk_path'
library_dirs = ['$sdk_path/usr/lib']
EOF
}

# ---------------------------------------------------------------------------
# Device/simulator libraries
# ---------------------------------------------------------------------------
build_libs_for_sdk() {
    local sdk="$1"
    local stamp meson_dir out_dir cross_file
    stamp="$(recipe_stamp "$sdk")"
    meson_dir="$ISH_DIR/build-ios-$sdk"
    out_dir="$BUILD_DIR/$sdk"
    cross_file="$meson_dir/ios-cross.txt"

    if stamp_matches "$sdk" "$stamp"; then
        ok "$sdk artifacts are up to date (stamp matches)"
        return
    fi

    log "building $sdk iSH libraries (this takes several minutes)"
    rm -rf "$meson_dir" "$out_dir"
    mkdir -p "$meson_dir" "$out_dir"
    write_cross_file "$sdk" "$cross_file"

    (
        cd "$ISH_DIR"
        meson setup "$meson_dir" \
            --cross-file "$cross_file" \
            --buildtype=release \
            -Dlog="" \
            -Dlog_handler=nslog \
            -Dkernel=ish \
            -Dengine=asbestos \
            -Dguest_arch=arm64
        # Build only the static libraries. Never run a bare `ninja` in this
        # tree: the cross build would also try to build the host fakefsify
        # tool and its libarchive dependency against the iOS SDK.
        ninja -C "$meson_dir" libish.a libish_emu.a libfakefs.a

        # The guest VDSO is compiled for aarch64-linux-gnu and then incbin'd
        # into libish.a. If the cross clang/lld is missing the meson build
        # substitutes an empty stub, so verify the real ELF below.
        ninja -C "$meson_dir" vdso/arm64/libvdso.so.elf
    )

    cp "$meson_dir/libish.a" "$out_dir/libish.a"
    cp "$meson_dir/libish_emu.a" "$out_dir/libish_emu.a"
    cp "$meson_dir/libfakefs.a" "$out_dir/libfakefs.a"

    # libish and libish_emu call into each other (the kernel runs emulated
    # threads, the emulator calls kernel interrupt handlers), and libish calls
    # into libfakefs. ld64 does not rescan separate archives, so combine them
    # into one archive that carries a single symbol index; Xcode then links one
    # library. Homebrew's libtool or Apple's (same tool) works here.
    libtool -static -o "$out_dir/libish_all.a" \
        "$meson_dir/libish.a" \
        "$meson_dir/libish_emu.a" \
        "$meson_dir/libfakefs.a"

    local vdso="$meson_dir/vdso/arm64/libvdso.so.elf"
    [ -f "$vdso" ] || die "VDSO build produced no $vdso"
    # A stub VDSO is 0 bytes (or a few bytes). The real guest VDSO is a small
    # aarch64 ELF shared object; refuse to package a stub silently.
    local vdso_size
    vdso_size="$(wc -c <"$vdso" | tr -d ' ')"
    [ "$vdso_size" -gt 1024 ] || die "VDSO is only ${vdso_size}B; the aarch64 cross link did not run (check brew llvm/lld)"
    mkdir -p "$RESOURCES_DIR"
    cp "$vdso" "$RESOURCES_DIR/libvdso.so.elf"

    printf '%s' "$stamp" >"$out_dir/.stamp"
    # Headers and the generated cpu-offsets.h belong to this successful build;
    # copy them now (a cached artifact set skips the meson directory entirely).
    copy_headers "$sdk"
    ok "$sdk libraries built"
}

# Copy every header the app bridge may include. The bridge includes
# "ish/..." paths, and iSH's own headers include each other as "kernel/...",
# so the Xcode header search path carries both build/include and
# build/include/ish.
copy_headers() {
    local sdk="$1"
    local work
    work="$(mktemp -d "${TMPDIR:-/tmp}/easy-dsh-ish-headers.XXXXXX")"
    (
        cd "$ISH_DIR"
        find . -name '*.h' \
            -not -path './.git/*' \
            -not -path './deps/libapps/*' \
            -not -path './deps/linux/*' \
            -not -path './app/*' \
            -not -path './tools/*' \
            -not -path './build-*/*' \
            -print0 |
            while IFS= read -r -d '' header; do
                mkdir -p "$work/$(dirname "$header")"
                cp "$header" "$work/$header"
            done
    )
    # Generated by the build (cpu_state/fiber_frame field offsets used by the
    # SIGSEGV handler). It only exists in a meson build directory, so it is
    # copied here, as part of the same successful build that produced the
    # libraries, rather than on every invocation.
    local generated="$ISH_DIR/build-ios-$sdk/cpu-offsets.h"
    [ -f "$generated" ] || die "cpu-offsets.h was not generated for $sdk"
    cp "$generated" "$work/cpu-offsets.h"

    rm -rf "$INCLUDE_DIR"
    mkdir -p "$INCLUDE_DIR"
    cp -R "$work/." "$INCLUDE_DIR/"
    rm -rf "$work"

    # Umbrella header for the app's bridging header. iSH's headers rely on the
    # two include roots above; this only saves the app from listing each one.
    cat >"$INCLUDE_DIR/ish.h" <<'EOF'
/*
 * Umbrella header for the iSH static libraries linked into Easy DSH.
 *
 * iSH is GPLv3 with the iOS App Store exception; see ios/sandbox/NOTICE.
 * This header is part of our build output, not upstream source.
 */
#ifndef EASY_DSH_ISH_UMBRELLA_H
#define EASY_DSH_ISH_UMBRELLA_H

#include "misc.h"
#include "debug.h"
#include "kernel/init.h"
#include "kernel/task.h"
#include "kernel/calls.h"
#include "kernel/fs.h"
#include "kernel/signal.h"
#include "fs/fd.h"
#include "fs/fake.h"
#include "fs/dev.h"
#include "fs/devices.h"
#include "fs/tty.h"
#include "fs/real.h"
#include "fs/path.h"

#endif
EOF
    ok "headers copied to $INCLUDE_DIR"
}

clean_slice() {
    local sdk="$1"
    log "cleaning $sdk build products"
    rm -rf "$ISH_DIR/build-ios-$sdk" "$BUILD_DIR/$sdk"
}

# ---------------------------------------------------------------------------
# Host tools (native macOS build: ish CLI + fakefsify)
# ---------------------------------------------------------------------------
host_tools_stamp() {
    {
        printf 'ish=%s\n' "$ISH_SHA"
        printf 'script='
        shasum -a 256 "$SCRIPT_DIR/build_ish.sh" | awk '{print $1}'
        printf 'patches='
        shasum -a 256 "$PATCH_DIR"/*.patch 2>/dev/null | awk '{print $1}' | shasum -a 256 | awk '{print $1}'
    }
}

build_host_tools() {
    local meson_dir="$ISH_DIR/build-native"
    local out_dir="$BUILD_DIR/host"
    local stamp
    stamp="$(host_tools_stamp)"
    if [ -f "$out_dir/.stamp" ] && [ -x "$out_dir/bin/ish" ] && [ -x "$out_dir/bin/fakefsify" ] &&
        [ "$(cat "$out_dir/.stamp")" = "$stamp" ]; then
        ok "host iSH tools are up to date"
        return
    fi

    log "building host iSH CLI and fakefsify"
    rm -rf "$meson_dir" "$out_dir"
    mkdir -p "$meson_dir" "$out_dir/bin"
    (
        cd "$ISH_DIR"
        meson setup "$meson_dir" \
            --buildtype=release \
            -Dlog="" \
            -Dkernel=ish \
            -Dengine=asbestos \
            -Dguest_arch=arm64
        ninja -C "$meson_dir" ish tools/fakefsify
    )
    cp "$meson_dir/ish" "$out_dir/bin/ish"
    cp "$meson_dir/tools/fakefsify" "$out_dir/bin/fakefsify"
    printf '%s' "$stamp" >"$out_dir/.stamp"
    ok "host tools built: $out_dir/bin/{ish,fakefsify}"
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------
resolve_targets() {
    local raw="${1:-}"
    if [ -z "$raw" ]; then
        raw="${EASY_DSH_ISH_SDK:-${PLATFORM_NAME:-iphoneos}}"
    fi
    case "$raw" in
        clean) echo "clean" ;;
        iphoneos | iphonesimulator) echo "$raw" ;;
        all | both) echo "iphoneos iphonesimulator" ;;
        host) echo "host" ;;
        *) die "unknown target '$raw' (expected iphoneos, iphonesimulator, all, host or clean)" ;;
    esac
}

main() {
    local targets
    targets="$(resolve_targets "${1:-}")"

    if [ "$targets" = "clean" ]; then
        rm -rf "$ISH_DIR" "$BUILD_DIR" "$RESOURCES_DIR/libvdso.so.elf"
        rm -f "$RESOURCES_DIR/.stamp"
        ok "cleaned iSH checkouts and build products"
        return
    fi

    setup_toolchain
    fetch_ish
    apply_patches

    local target
    for target in $targets; do
        if [ "$target" = "host" ]; then
            build_host_tools
        else
            build_libs_for_sdk "$target"
        fi
    done

    ok "done"
}

main "$@"
