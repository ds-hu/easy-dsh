#!/bin/bash
# Copyright (c) 2026 the Easy DSH authors.
# SPDX-License-Identifier: AGPL-3.0-only
#
# Build the iOS iSH sandbox artifacts before Xcode compiles the app.
#
# This is the script phase wired into the Runner target in
# ios/Runner.xcodeproj/project.pbxproj. It builds (or reuses) the static
# libraries in ios/sandbox/build/, the host tools they need, and the bundled
# Alpine rootfs in ios/sandbox/resources/. Everything it downloads or builds
# lives under gitignored paths; nothing is written into the repository.
#
# It fails loudly. There is deliberately no "skip the sandbox" switch: an
# Easy DSH iOS build without the iSH artifacts would link and launch but could
# never run the local Harness, which is worse than a red build.
#
# Invoked by Xcode with PLATFORM_NAME=iphoneos (or iphonesimulator). Also
# runnable by hand:
#   ios/sandbox/ensure_artifacts.sh
#   EASY_DSH_ISH_SDK=iphonesimulator ios/sandbox/ensure_artifacts.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
RESOURCES_DIR="$SCRIPT_DIR/resources"

log()  { printf '\033[0;34m[ish-artifacts]\033[0m %s\n' "$*" >&2; }
ok()   { printf '\033[0;32m[ish-artifacts]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[0;31m[ish-artifacts] error:\033[0m %s\n' "$*" >&2; exit 1; }

# Xcode runs build phases with a minimal environment. Put Homebrew on PATH
# here too so `shasum`, `curl`, `zip` and the build script's own discovery see
# the same tools whether this runs from Xcode or a terminal.
for candidate in /opt/homebrew /usr/local; do
    if [ -x "$candidate/bin/brew" ]; then
        export PATH="$candidate/bin:$PATH"
        break
    fi
done

SDK="${EASY_DSH_ISH_SDK:-${PLATFORM_NAME:-iphoneos}}"
case "$SDK" in
    iphoneos | iphonesimulator) ;;
    *) die "unsupported SDK '$SDK' (expected iphoneos or iphonesimulator)" ;;
esac

log "sandbox target: $SDK"

# 1. Static libraries for the slice Xcode is building.
"$SCRIPT_DIR/build_ish.sh" "$SDK"
# 2. Host tools are needed to convert and provision the Alpine image. They are
#    native macOS binaries, so they are built once regardless of the slice.
"$SCRIPT_DIR/build_ish.sh" host
# 3. The Alpine rootfs zip. prepare_alpine_rootfs.sh is stamp-guarded and
#    returns immediately when resources/.stamp still matches.
"$SCRIPT_DIR/prepare_alpine_rootfs.sh"

# 4. Prove the outputs exist. Xcode would otherwise fail later with a header
#    or linker error that names the symptom, not the missing build step.
missing=0
require_file() {
    if [ ! -f "$1" ]; then
        printf '\033[0;31m[ish-artifacts] missing:\033[0m %s\n' "$1" >&2
        missing=1
    fi
}
require_dir() {
    if [ ! -d "$1" ]; then
        printf '\033[0;31m[ish-artifacts] missing:\033[0m %s\n' "$1" >&2
        missing=1
    fi
}
require_dir "$BUILD_DIR/$SDK"
require_file "$BUILD_DIR/$SDK/libish.a"
require_file "$BUILD_DIR/$SDK/libish_emu.a"
require_file "$BUILD_DIR/$SDK/libfakefs.a"
require_file "$BUILD_DIR/$SDK/libish_all.a"
require_dir "$BUILD_DIR/include/ish"
require_file "$BUILD_DIR/include/ish/cpu-offsets.h"
require_file "$BUILD_DIR/host/bin/ish"
require_file "$BUILD_DIR/host/bin/fakefsify"
require_file "$RESOURCES_DIR/libvdso.so.elf"
require_file "$RESOURCES_DIR/alpine-rootfs.zip"
require_file "$RESOURCES_DIR/VERSION"
if [ "$missing" -ne 0 ]; then
    die "iSH sandbox artifacts are incomplete; see the log above"
fi

ok "sandbox artifacts ready for $SDK"
