#!/usr/bin/env bash
# CI-only: build one kernelsu-<kmi>.ko inside the ddk-min container.
#
# The module's SU-manager identity is the Temporary Root APK signing
# certificate (signing/manager-signature.env): the kernel later recognizes
# build.bytes.temproot as the only manager. The tree comes pre-patched
# (kernel-allow-all.patch applied by build-ksu-src.sh): every app gets root
# by default.
#
# usage: build-ksu-ko.sh <ksu-src.tar.gz> <kmi> <out-dir>
set -euo pipefail

SRC=$1
KMI=$2
OUT=$3

: "${EXPECTED_SIZE:?EXPECTED_SIZE required (from signing/manager-signature.env)}"
: "${EXPECTED_HASH:?EXPECTED_HASH required (from signing/manager-signature.env)}"
# Same package name the custom ksud is built with (build-ksud.sh): the
# kernel matches the manager app's package against this (throne_tracker.c).
PACKAGE_NAME=${PACKAGE_NAME:-build.bytes.temproot}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# absolutize before cd-ing into the extracted tree
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)

tar xzf "$SRC" -C "$WORK"
cd "$WORK/KernelSU"

# Run INSIDE the ddk-min container (env pre-set: KDIR=/opt/ddk/kdir/<kmi>,
# ARCH=arm64, LLVM=1, CROSS_COMPILE, clang on PATH). The `ddk` CLI is a
# host-side docker wrapper and does not exist in the image, so call make
# directly — exactly what upstream's ddk-lkm.yml does. No ODIR override:
# the M=<out> src=<src> split-output mode breaks on 6.12/6.18 kernel trees,
# so the module builds into its own directory like upstream CI. KSU_* are
# plain Kbuild variables.
make -C "$WORK/KernelSU/kernel" CONFIG_KSU=m CC=clang \
    -j"$(nproc)" \
    "KSU_PACKAGE_NAME=$PACKAGE_NAME" \
    "KSU_EXPECTED_SIZE=$EXPECTED_SIZE" "KSU_EXPECTED_HASH=$EXPECTED_HASH"

KO="$WORK/KernelSU/kernel/kernelsu.ko"
[ -f "$KO" ] || { echo "kernelsu.ko not built for $KMI"; exit 1; }
llvm-strip -d "$KO" 2>/dev/null || strip -d "$KO" || true
mkdir -p "$OUT"
cp "$KO" "$OUT/kernelsu-$KMI.ko"

# Sanity: the module must carry our manager identity.
grep -qa "$EXPECTED_HASH" "$OUT/kernelsu-$KMI.ko" \
    || { echo "built kernelsu.ko does not embed the expected manager hash"; exit 1; }
echo "kernelsu-$KMI.ko: $(du -h "$OUT/kernelsu-$KMI.ko" | cut -f1)"
