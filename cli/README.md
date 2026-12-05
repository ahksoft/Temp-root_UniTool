# adb CLI

Run Temporary Root from an adb shell without installing the app. Two pieces:

| Piece | Runs on | What it does |
| --- | --- | --- |
| `temproot-cli` | device | `check`, `ghostlock`, `dirtyfrag` (see below) |
| `profile-compiler` | host | compiles a HOCON `<uname -r>.conf` into the `.glk1` binary the GhostLock core reads |

The KernelSU-compatible manager (KernelSU Next, ReSukiSU, ...) must still be
installed on the device: both paths hand root to its `ksud`.

## Build

```sh
make cli                # out/temproot-cli (needs the LKMs + NDK, like the APK build)
make profile-compiler   # out/profile-compiler/ (JDK 21)
```

`make cli` builds through `:app:assembleDebug`, so `app/src/main/jni/ko/*.ko`
must exist (`make` builds them first). The binary is a plain-named CMake
target: AGP only packages `lib*.so`, so it never lands in the APK - it lands
in the cxx output dir, which `make cli` copies to `out/temproot-cli`.

## GhostLock (CVE-2026-43499) - fully standalone

```sh
# 1. Compile the profile for this exact kernel on the host.
adb shell uname -r
#   e.g. 6.1.115-android14-11-ga2521ca27699-ab13294383
out/profile-compiler/bin/profile-compiler <kernel>.conf --fetch-deps
#   -> <kernel>.glk1 next to the .conf (upstream profiles and their
#      execution-*.conf presets come from the ghostlock-app assets dir)

# 2. Push everything next to the CLI.
adb push out/temproot-cli <kernel>.glk1 /data/local/tmp/
adb push libghostlock.so /data/local/tmp/        # from the APK's lib/arm64
adb shell chmod +x /data/local/tmp/temproot-cli /data/local/tmp/libghostlock.so

# 3. ksud from the manager, then run.
adb shell 'cp $(pm path <manager> | sed s/package://;s/base.apk//)lib/arm64/libksud.so /data/local/tmp/ksud'
adb shell /data/local/tmp/temproot-cli check
adb shell /data/local/tmp/temproot-cli ghostlock /data/local/tmp/<kernel>.glk1
```

`ghostlock` options:

- `--core PATH` - GhostLock core (default: `libghostlock.so` or `ghostlock`
  next to the CLI)
- `--ksud PATH` - manager daemon (default: `ksud` or `libksud.so` next to the
  CLI)
- `--bootstrap PATH` - stage `libbootstrap.so` as `bootstrap` to get the same
  handoff wrapper the app uses (`bootstrap --protect <ksud>`, the real `ksud`,
  then `bootstrap --reboot <ksud>` after a successful late-load); without it
  `GHOSTLOCK_KSUD` points straight at `ksud`
- `--home DIR` - `GHOSTLOCK_HOME`/`TMPDIR` (default: `/data/local/tmp`)
- `-- ARGS...` - forwarded to the core verbatim

Exit code 0 means the core reported success; anything else means the run
failed or was rejected - reboot before retrying.

## DirtyFrag (CVE-2026-43284) - needs the app's ESP session

The page-cache write fires when the kernel decrypts an ESP packet, and the SA
plus encapsulation socket can only be created through `IpSecManager` - i.e. by
the app, never by an adb shell process. `temproot-cli dirtyfrag` therefore
only forwards a session that already exists:

```sh
adb shell /data/local/tmp/temproot-cli dirtyfrag -- \
    --encap-port N --sender-port N --spi N --aes-key HEX \
    --lkm temproot|dfr [--soft-reboot 0|1] [--ksud-src PATH]
```

`--bin PATH` selects the core (default: `libtemproot.so` or `temproot` next to
the CLI). Every argument after `--` is passed to `libtemproot.so` unchanged.
For the normal flow, run the exploit from the app.

## check

`temproot-cli check [--profile-dir DIR] [--bin PATH] [--core PATH] [--ksud
PATH]` prints the same gates the app checks - arch, kernel branch, matching
LKM, `CONFIG_MODULE_SIG_FORCE`, staged binaries, GhostLock profile presence -
and exits 0 when at least one path is ready.

## Source map

- `app/src/main/jni/cli/temproot_cli.c` - the CLI (C, links libz for
  `/proc/config.gz`)
- `profile-core/src/main/kotlin/com/ghostlock/app/cli/ProfileCli.kt` - the host
  compiler entry point (`com.ghostlock.app.cli.ProfileCliKt`)
