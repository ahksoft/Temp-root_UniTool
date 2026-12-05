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
LIBS=profile-core/build/install/profile-compiler/lib

API="https://api.github.com/repos/YuKongA/ghostlock-app/contents/app/src/main/assets/kernel_profiles?ref=main"
RAW="https://raw.githubusercontent.com/YuKongA/ghostlock-app/main/app/src/main/assets/kernel_profiles"

for bin in temproot-cli ghostlock bootstrap; do
    [ -f "$OUT/$bin" ] || { echo "$OUT/$bin missing"; exit 1; }
done

rm -rf "$BUNDLE" src
mkdir -p "$BUNDLE/profiles" src
cp "$OUT/temproot-cli" "$OUT/ghostlock" "$OUT/bootstrap" unitool/unitool.sh "$BUNDLE/"
chmod 755 "$BUNDLE/temproot-cli" "$BUNDLE/ghostlock" "$BUNDLE/bootstrap" "$BUNDLE/unitool.sh"

names=$(curl -fsSL -H 'User-Agent: UniTool' "$API" \
    | python3 -c 'import json,sys; [print(i["name"]) for i in json.load(sys.stdin) if i["name"].endswith(".conf")]')
[ -n "$names" ] || { echo "upstream profile list is empty"; exit 1; }

for name in $names; do
    curl -fsSL "$RAW/$name" -o "src/$name"
done
echo "downloaded $(ls src | wc -l) upstream conf files"

ok=0
skipped=0
for conf in src/*.conf; do
    name=$(basename "$conf" .conf)
    if java -cp "$LIBS/*" com.ghostlock.app.cli.ProfileCliKt "$conf" "$BUNDLE/profiles/$name.glk1" >/dev/null 2>&1; then
        ok=$((ok + 1))
    else
        skipped=$((skipped + 1))
        rm -f "$BUNDLE/profiles/$name.glk1"
    fi
done
[ "$ok" -gt 0 ] || { echo "no profile compiled"; exit 1; }
echo "compiled $ok profiles (skipped $skipped includes/presets)"

tar czf "$OUT/unitool-ondevice.tar.gz" -C "$BUNDLE" .
echo "bundle: $OUT/unitool-ondevice.tar.gz ($(du -h "$OUT/unitool-ondevice.tar.gz" | cut -f1))"
