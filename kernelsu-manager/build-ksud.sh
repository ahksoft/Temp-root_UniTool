#!/usr/bin/env bash
# CI-only: build the custom ksud (aarch64-linux-android).
#
# Embeds our patched kernelsu-<kmi>.ko modules (SU-manager identity = the
# Temporary Root APK certificate) and is compiled with
# KSU_PACKAGE_NAME=build.bytes.temproot so `ksud late-load` restarts the
# Temporary Root manager screen instead of tiann's app. No installed
# KernelSU manager is needed on the device.
#
# usage: build-ksud.sh <ksu-src.tar.gz> <dir-with-kernelsu-*.ko> <out-file>
set -euo pipefail

SRC=$1
KOS=$2
OUT=$3
PKG=build.bytes.temproot

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# absolutize before cd-ing into the extracted tree
KOS=$(cd "$KOS" && pwd)
mkdir -p "$(dirname "$OUT")"
OUT=$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")

tar xzf "$SRC" -C "$WORK"
cd "$WORK/KernelSU"

# 1. embed the custom modules under the names late-load looks up
#    (assets::get_asset_data("{kmi}_kernelsu.ko"))
for ko in "$KOS"/kernelsu-*.ko; do
    name=$(basename "$ko" | sed 's/^kernelsu-//; s/\.ko$//')
    cp "$ko" "userspace/ksud/bin/aarch64/${name}_kernelsu.ko"
done
ls userspace/ksud/bin/aarch64/

# 2. ksuinit asset (same recipe as upstream .github/workflows/ksuinit.yml)
if ! command -v rustup >/dev/null 2>&1; then
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
    export PATH="$HOME/.cargo/bin:$PATH"
fi
rustup target add aarch64-linux-android

: "${ANDROID_NDK_HOME:?ANDROID_NDK_HOME required (nttld/setup-ndk)}"
source .github/scripts/setup-rust-build.sh aarch64-linux-android 26
BUILTINS="$($CLANG_PATH --print-resource-dir)/lib/linux/libclang_rt.builtins-aarch64-android.a"
test -f "$BUILTINS"
# ksuinit-only flags (upstream ksuinit.yml); ksud builds WITHOUT them
# (upstream ksud.yml) — crt-static breaks the ksud link (-llog not found).
RUSTFLAGS="-C target-feature=+crt-static -C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wno-unused-command-line-argument -C link-arg=$BUILTINS" \
    cargo build --package ksuinit --target=aarch64-linux-android --release
cp "target/aarch64-linux-android/release/ksuinit" userspace/ksud/bin/aarch64/ksuinit

# 3. LKM bootstrap object consumed by the ksud build
clang --target=aarch64-linux-gnu -c -nostdlib \
    -o userspace/ksud/.lkm_image_bootstrap.o \
    userspace/ksud/src/lkm_image_bootstrap.S

# 4. ksud itself, pointed at our package
export KSU_PACKAGE_NAME=$PKG
cargo build --package ksud --target=aarch64-linux-android --release

KSUD="target/aarch64-linux-android/release/ksud"
[ -f "$KSUD" ] || { echo "ksud was not built"; exit 1; }
# Sanity: our modules and package name must be embedded.
for kmi_file in "$KOS"/kernelsu-*.ko; do
    kmi=$(basename "$kmi_file" | sed 's/^kernelsu-//; s/\.ko$//')
    grep -aq "${kmi}_kernelsu.ko" "$KSUD" || { echo "ksud missing embedded $kmi module"; exit 1; }
done
grep -aq "$PKG" "$KSUD" || { echo "ksud missing package name $PKG"; exit 1; }
cp "$KSUD" "$OUT"
chmod 755 "$OUT"
echo "ksud: $(du -h "$OUT" | cut -f1) (package $PKG, $(ls "$KOS" | wc -l) embedded modules)"
