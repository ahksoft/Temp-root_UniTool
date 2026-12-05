#!/usr/bin/env bash
# CI-only: assemble the on-device bundle for unitool.sh.
#
# Downloads every upstream GhostLock asset, compiles each kernel profile to
# GLK1 with the JVM compiler (profiles lacking a release field - includes and
# route presets - are skipped), and packs binaries + profiles + unitool.sh
# into one tarball that runs on the device with no PC and no JVM.
#
# usage: build-bundle.sh <out-dir> <bundle-dir>
set -euo pipefail

OUT=${1:?out dir with temproot-cli/ghostlock/bootstrap}
BUNDLE=${2:?bundle work dir}
LIBS="$PWD/profile-core/build/install/profile-compiler/lib"
MAIN=com.ghostlock.app.cli.ProfileCli

: "${GH_TOKEN:?GH_TOKEN required (api.github.com 403s unauthenticated CI runners)}"
API=repos/YuKongA/ghostlock-app/contents/app/src/main/assets/kernel_profiles?ref=main
RAW_ACCEPT=Accept:\ application/vnd.github.raw

for bin in temproot-cli ghostlock bootstrap; do
    [ -f "$OUT/$bin" ] || { echo "$OUT/$bin missing"; exit 1; }
done

rm -rf "$BUNDLE" src
mkdir -p "$BUNDLE/profiles" src
cp "$OUT/temproot-cli" "$OUT/ghostlock" "$OUT/bootstrap" unitool/unitool.sh "$BUNDLE/"
chmod 755 "$BUNDLE/temproot-cli" "$BUNDLE/ghostlock" "$BUNDLE/bootstrap" "$BUNDLE/unitool.sh"

names=$(gh api "$API" --jq '.[] | select(.name | endswith(".conf")) | .name')
[ -n "$names" ] || { echo "upstream profile list is empty"; exit 1; }

# Standalone ksud: embeds kernelsu.ko for every GKI KMI, so the exploit can
# hand root to the shell with no KernelSU manager app installed.
echo "downloading standalone ksud from tiann/KernelSU latest release..."
gh release download --repo tiann/KernelSU \
    --pattern 'ksud-aarch64-linux-android' --dir "$BUNDLE" --clobber
mv "$BUNDLE/ksud-aarch64-linux-android" "$BUNDLE/ksud"
chmod 755 "$BUNDLE/ksud"
[ "$(wc -c < "$BUNDLE/ksud")" -gt 1000000 ] || { echo "bundled ksud looks too small"; exit 1; }
cp "$BUNDLE/ksud" "$OUT/ksud"

for name in $names; do
    gh api -H "$RAW_ACCEPT" "repos/YuKongA/ghostlock-app/contents/app/src/main/assets/kernel_profiles/$name" > "src/$name"
done
echo "downloaded $(ls src | wc -l) upstream conf files"

ok=0
skipped=0
for conf in src/*.conf; do
    name=$(basename "$conf" .conf)
    if out=$(java -cp "$LIBS/*" "$MAIN" "$conf" "$BUNDLE/profiles/$name.glk1" 2>&1); then
        ok=$((ok + 1))
    else
        skipped=$((skipped + 1))
        rm -f "$BUNDLE/profiles/$name.glk1"
        if [ "$skipped" -le 3 ]; then
            echo "SKIP $name:"
            printf '%s\n' "$out" | tail -5
        fi
    fi
done
[ "$ok" -gt 0 ] || { echo "no profile compiled"; exit 1; }
echo "compiled $ok profiles (skipped $skipped includes/presets)"

tar czf "$OUT/unitool-ondevice.tar.gz" -C "$BUNDLE" .
echo "bundle: $OUT/unitool-ondevice.tar.gz ($(du -h "$OUT/unitool-ondevice.tar.gz" | cut -f1))"
