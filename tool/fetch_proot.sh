#!/usr/bin/env bash
# Restore the pinned Termux PRoot runtime from the archive checked into this
# repository into android/app/src/main/jniLibs/<abi>/.
#
# The Android Gradle build runs this before preBuild (see
# android/app/build.gradle.kts), and the extracted .so files are gitignored:
# they are a build artifact restored from dependencies/termux/, never edited by
# hand. Every file is verified against tool/proot_checksums.txt before it is
# copied, so a corrupted archive or a stray local edit fails the build instead
# of shipping.
#
# Usage: bash tool/fetch_proot.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CHECKSUMS_FILE="$SCRIPT_DIR/proot_checksums.txt"
ARCHIVE="$REPO_ROOT/dependencies/termux/proot-5.1.107.92.tar.xz"
JNI_LIBS="$REPO_ROOT/android/app/src/main/jniLibs"
# The archive is a pinned third-party artifact; see dependencies/termux/README.md.
ARCHIVE_SHA256="cc1c95d5638b7d1633a8af70b74845de9b2779dfcd81027b0bd214530e4efcd1"

if [[ ! -f "$ARCHIVE" ]]; then
  echo "error: PRoot archive is missing: $ARCHIVE" >&2
  echo "       It is checked into git; run from a clean checkout of this repo." >&2
  exit 1
fi
if [[ ! -f "$CHECKSUMS_FILE" ]]; then
  echo "error: checksum file is missing: $CHECKSUMS_FILE" >&2
  exit 1
fi

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

actual_archive="$(sha256_of "$ARCHIVE")"
if [[ "$actual_archive" != "$ARCHIVE_SHA256" ]]; then
  echo "error: checksum mismatch for $ARCHIVE" >&2
  echo "  expected: $ARCHIVE_SHA256" >&2
  echo "  actual:   $actual_archive" >&2
  exit 1
fi

TMPDIR_FETCH="$(mktemp -d "${TMPDIR:-/tmp}/easy-dsh-proot.XXXXXX")"
trap 'rm -rf "$TMPDIR_FETCH"' EXIT

echo "Extracting pinned Termux PRoot runtime from $ARCHIVE"
tar -xJf "$ARCHIVE" -C "$TMPDIR_FETCH"

# Verify every library before replacing any existing runtime file, so a failed
# verification never leaves a half-updated jniLibs tree behind.
verified=0
while read -r hash path; do
  [[ -z "${hash:-}" || "$hash" == \#* ]] && continue
  relative_path="${path#android/app/src/main/jniLibs/}"
  if [[ ! -f "$TMPDIR_FETCH/$relative_path" ]]; then
    echo "error: archive does not contain $path" >&2
    exit 1
  fi
  actual="$(sha256_of "$TMPDIR_FETCH/$relative_path")"
  if [[ "$actual" != "$hash" ]]; then
    echo "error: checksum mismatch for $path" >&2
    echo "  expected: $hash" >&2
    echo "  actual:   $actual" >&2
    exit 1
  fi
  verified=$((verified + 1))
done < "$CHECKSUMS_FILE"

if [[ "$verified" -eq 0 ]]; then
  echo "error: no checksums found in $CHECKSUMS_FILE" >&2
  exit 1
fi

while read -r hash path; do
  [[ -z "${hash:-}" || "$hash" == \#* ]] && continue
  relative_path="${path#android/app/src/main/jniLibs/}"
  mkdir -p "$(dirname "$JNI_LIBS/$relative_path")"
  cp "$TMPDIR_FETCH/$relative_path" "$JNI_LIBS/$relative_path"
  # Executed as a separate process by the app, so the executable bit matters.
  chmod 755 "$JNI_LIBS/$relative_path"
done < "$CHECKSUMS_FILE"

echo "Restored $verified PRoot runtime libraries; all checksums match $CHECKSUMS_FILE"
