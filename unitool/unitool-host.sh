#!/bin/sh
# unitool-host.sh - host driver: root another Android device over adb.
#
# Runs on any host with adb in PATH: Linux, macOS, Windows (WSL/Git Bash),
# or an Android device itself (Termux: pkg install android-tools, then pair
# with the target's wireless debugging). Drives the on-device bundle
# (unitool-ondevice.tar.gz from the prerelease release) end to end:
#
#   unitool-host.sh devices            list attached devices
#   unitool-host.sh info   [-s SERIAL] device info + root status
#   unitool-host.sh check  [-s SERIAL] info + temp-root compatibility
#   unitool-host.sh root   [-s SERIAL] [bundle.tar.gz]
#                                      push bundle, extract, execute temp root
#   unitool-host.sh su     [-s SERIAL] [command...]
#                                      run a command as root on the device
#   unitool-host.sh clean  [-s SERIAL] remove unitool files from the device
#
# BUNDLE=/path/to/unitool-ondevice.tar.gz (or the positional bundle arg)
# picks the bundle; otherwise it is downloaded from the prerelease release.
set -eu

BUNDLE_URL=https://github.com/ahksoft/Temp-root_UniTool/releases/download/prerelease/unitool-ondevice.tar.gz
DIR=/data/local/tmp/unitool
STAGE=/data/local/tmp/unitool-bundle.tar.gz

usage() {
    sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
}

[ $# -ge 1 ] || usage
CMD=$1
shift
while [ $# -ge 2 ] && [ "$1" = "-s" ]; do
    SERIAL=$2
    shift 2
done
[ $# -ge 2 ] && [ "$1" = "-s" ] && usage

adb_() {
    if [ -n "${SERIAL:-}" ]; then
        adb -s "$SERIAL" "$@"
    else
        adb "$@"
    fi
}

sh_() {
    _out=$(adb_ shell "$1" 2>&1) && _st=0 || _st=$?
    printf '%s\n' "$_out" | tr -d '\r'
    return $_st
}

say() {
    printf '%s\n' "$*"
}

# stream remote output live; bound it when the host has timeout(1)
remote() {
    if command -v timeout >/dev/null 2>&1; then
        timeout "$1" adb ${SERIAL:+-s $SERIAL} shell "$2"
    else
        adb_ shell "$2"
    fi
}

# bounded su probe: a half-initialized ksud can leave su hanging
su_id() {
    if command -v timeout >/dev/null 2>&1; then
        timeout 10 adb ${SERIAL:+-s $SERIAL} shell 'su -c id' 2>/dev/null
    else
        adb_ shell 'su -c id' 2>/dev/null
    fi
}

die() {
    say "unitool-host: $*"
    exit 1
}

require_adb() {
    command -v adb >/dev/null 2>&1 || die "adb not found in PATH (Termux: pkg install android-tools)"
    if [ -n "${SERIAL:-}" ]; then
        adb_ get-state >/dev/null 2>&1 || die "no device with serial '$SERIAL' (see: unitool-host.sh devices)"
    else
        adb_ get-state >/dev/null 2>&1 || die "no device attached (see: unitool-host.sh devices, or pass -s SERIAL)"
    fi
}

prop() {
    sh_ "getprop $1"
}

# root_status: prints one of "adb" (adb itself is root), "su" (a working su
# exists -> device is already rooted), or "none".
root_status() {
    if [ "$(sh_ 'id -u')" = "0" ]; then
        say adb
        return 0
    fi
    if sh_ 'command -v su >/dev/null 2>&1 && su -c id >/dev/null 2>&1' >/dev/null 2>&1; then
        say su
        return 0
    fi
    say none
}

# DirtyFrag (CVE-2026-43284): supported (android release, kernel branch)
# pairs, mirroring DirtyFragStrategy.SUPPORTED_LKMS in the app.
df_supported() {
    case "$1:$2" in
    12:5.10|13:5.10|13:5.15|14:5.15|14:6.1|15:6.6|16:6.12|17:6.18) return 0 ;;
    esac
    return 1
}

# sets $android / $branch for df_supported
kmi() {
    android=$(prop ro.build.version.release | sed 's/[^0-9].*//')
    branch=$(printf '%s' "$(sh_ 'uname -r')" | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\)\..*/\1/p')
}

df_line() {
    if df_supported "$android" "$branch"; then
        say "dfroot:     kernel supported (Android $android, branch $branch; temproot-android$android-$branch.ko)"
        say "            but its ESP session can only be opened by the Temporary Root"
        say "            app (IpSecManager) - the adb flow uses GhostLock"
    else
        say "dfroot:     kernel not supported (Android ${android:-?}, branch ${branch:-?})"
    fi
}

device_info() {
    say "model:      $(prop ro.product.model) ($(prop ro.product.device))"
    say "android:    $(prop ro.build.version.release) (SDK $(prop ro.build.version.sdk))"
    say "kernel:     $(sh_ 'uname -r')"
    say "abi:        $(prop ro.product.cpu.abi)"
    kmi
    df_line
    say "root:       $(root_status)"
}

resolve_bundle() {
    BUNDLE=${BUNDLE:-}
    if [ -n "${1:-}" ]; then
        BUNDLE=$1
    fi
    if [ -z "$BUNDLE" ]; then
        for candidate in ./unitool-ondevice.tar.gz ../unitool-ondevice.tar.gz; do
            [ -f "$candidate" ] && BUNDLE=$candidate && break
        done
    fi
    if [ -n "$BUNDLE" ]; then
        [ -f "$BUNDLE" ] || die "bundle not found: $BUNDLE"
    else
        say "no local bundle; downloading from prerelease release..."
        BUNDLE=$(mktemp "${TMPDIR:-/tmp}/unitool-ondevice.XXXXXX.tar.gz")
        if command -v curl >/dev/null 2>&1; then
            curl -fL --progress-bar -o "$BUNDLE" "$BUNDLE_URL" || die "download failed: $BUNDLE_URL"
        elif command -v wget >/dev/null 2>&1; then
            wget -qO "$BUNDLE" "$BUNDLE_URL" || die "download failed: $BUNDLE_URL"
        else
            die "need curl or wget to download the bundle (or pass one: unitool-host.sh root bundle.tar.gz)"
        fi
    fi
}

case "$CMD" in
devices)
    command -v adb >/dev/null 2>&1 || die "adb not found in PATH (Termux: pkg install android-tools)"
    adb_ devices -l
    ;;
info)
    require_adb
    device_info
    ;;
check)
    require_adb
    device_info
    kernel=$(sh_ 'uname -r')
    abi=$(prop ro.product.cpu.abi)
    case "$abi" in
    arm64*) ;;
    *) die "unsupported ABI '$abi' (temp root needs arm64)";;
    esac
    if [ "$(root_status)" != none ]; then
        say "rootable:    already rooted, nothing to do"
        exit 0
    fi
    resolve_bundle ""
    if tar tzf "$BUNDLE" "profiles/$kernel.glk1" >/dev/null 2>&1 ||
        tar tzf "$BUNDLE" | grep -qF "profiles/$kernel.glk1"; then
        say "compatible:  yes - bundled profile for kernel $kernel"
    else
        say "compatible:  UNKNOWN - no bundled profile for kernel $kernel"
        say "             bundled kernels (first 10):"
        tar tzf "$BUNDLE" | grep '\.glk1$' | sed 's|.*/||; s|\.glk1$||' | head -10 |
            while IFS= read -r k; do say "               $k"; done
        say "             the exploit refuses to run without a matching profile"
    fi
    ;;
root)
    require_adb
    status=$(root_status)
    if [ "$status" != none ]; then
        say "device is already rooted ($status); nothing to do"
        exit 0
    fi
    resolve_bundle "${1:-}"
    say "pushing bundle to device..."
    adb_ push "$BUNDLE" "$STAGE" >/dev/null
    say "extracting to $DIR..."
    sh_ "rm -rf '$DIR' && mkdir -p '$DIR' && tar xzf '$STAGE' -C '$DIR' && chmod 755 '$DIR'/*" >/dev/null
    say "compatibility check on device:"
    remote 60 "cd '$DIR' && sh unitool.sh check"
    say "executing temp root (up to ~3 minutes; progress streams below)..."
    remote 300 "cd '$DIR' && TMPDIR='$DIR' sh unitool.sh run" ||
        die "temp root failed on device - see the output above"
    if su_id | grep -q 'uid=0'; then
        say "SUCCESS: device is rooted (shell has root by default; verify with: unitool-host.sh su id)"
    else
        die "exploit ran but 'su -c id' did not return uid=0"
    fi
    ;;
su)
    require_adb
    if [ $# -gt 0 ]; then
        adb_ shell su -c "$*"
    else
        adb_ shell su
    fi
    ;;
clean)
    require_adb
    sh_ "rm -rf '$DIR' '$STAGE'" >/dev/null
    say "removed $DIR and $STAGE from the device"
    ;;
*)
    usage
    ;;
esac
