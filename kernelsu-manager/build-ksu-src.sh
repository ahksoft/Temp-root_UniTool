#!/usr/bin/env bash
# CI-only: prepare the pinned KernelSU source tree with our manager patches.
#
# Produces a source tarball used by two consumers:
#   - the ddk-min matrix job that builds kernelsu-<kmi>.ko with our APK
#     certificate as the SU-manager identity (signing/manager-signature.env)
#   - the ksud job that embeds those modules and rebuilds ksud with
#     KSU_PACKAGE_NAME=build.bytes.temproot, so `ksud late-load` needs no
#     installed manager app and `am start`s the Temporary Root manager screen
#
# usage: build-ksu-src.sh <out-file.tar.gz>
set -euo pipefail

OUT=${1:?output tar.gz}
# absolute: the script cd's into the KernelSU tree before writing OUT
mkdir -p "$(dirname "$OUT")"
OUT=$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")
KSU_REF=${KSU_REF:-v3.3.1}
HERE=$(cd "$(dirname "$0")" && pwd)

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

git clone --depth 1 --branch "$KSU_REF" https://github.com/tiann/KernelSU "$WORK/KernelSU"
cd "$WORK/KernelSU"

# Auto-grant policy: unlisted apps get root by default (explicit allowlist
# entries still work, so a deny stays possible).
git apply "$HERE/kernel-allow-all.patch"

# The bundled ksud must talk about (and launch) our app, not tiann's manager.
# late-load restarts "<package_name>/me.weishu.kernelsu.ui.MainActivity", so
# the app ships an activity with exactly that class name.
grep -rn "KSU_PACKAGE_NAME" userspace/ksud/build.rs

# Package WITH the top-level KernelSU/ dir: consumers extract into a
# scratch dir and cd "$WORK/KernelSU".
tar czf "$OUT" --exclude=.git -C "$WORK" KernelSU
echo "ksu source: $OUT ($(du -h "$OUT" | cut -f1), ref $KSU_REF)"
