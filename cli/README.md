# UniTool - Temporary Root over adb, no app

Two ways to run it:

- **On the device, no PC at all** - `unitool/unitool.sh` + the on-device
  bundle (below).
- **Driven from a PC** (any OS) - `unitool/unitool.py`, the host driver.
- **Driven from any shell with adb** (PC, or another Android device running
  Termux) - `unitool/unitool-host.sh`, the plain-sh host driver: it gets the
  info, checks whether the device is already rooted, then pushes the bundle,
  extracts it and executes the temp root for you.

Both turn a device into a temporary root shell - install **nothing** on the
device. The bundle ships a standalone `ksud` (from the official KernelSU
release; it embeds `kernelsu.ko` for every GKI KMI), so no KernelSU-family
manager app is needed. An installed manager is used as a fallback.

## On-device bundle (no PC, no JVM)

CI pre-compiles **every** upstream GhostLock profile and packs everything into
`unitool-ondevice.tar.gz`: `temproot-cli`, `ghostlock`, `bootstrap`,
`unitool.sh` and `profiles/<uname -r>.glk1` for all supported kernels. One
file, nothing to compile, anywhere Android runs the shell.

Get it onto the device in whatever way suits you:

- **device to device** - enable Wireless debugging on the target, on the other
  Android device install Termux + `pkg install android-tools`, `adb pair` /
  `adb connect <ip:port>`, then `adb push unitool-ondevice.tar.gz
  /data/local/tmp/` and `adb shell` into the steps below. The same trick works
  from the target device itself (Termux + android-tools, `adb connect
  127.0.0.1:<port>` after pairing with itself).
- from a PC with adb, or a file manager + `tar` in any shell that reaches
  `/data/local/tmp`.

Then, as the shell user:

```sh
cd /data/local/tmp && mkdir unitool && tar xzf unitool-ondevice.tar.gz -C unitool
cd unitool
sh unitool.sh check        # both implants: DirtyFrag KMI verdict + GhostLock profile match
sh unitool.sh run          # check, stage ksud, exploit, verify root, su wrapper
sh unitool.sh su "id"      # run a command as root
sh unitool.sh clean        # drop staged ksud/su
```

`run` picks the profile for the running kernel, stages `ksud` (bundled, or
from the installed manager when one exists), runs the exploit, waits for
`su -c id` to report uid 0 and installs the `su` wrapper at
`/data/local/tmp/unitool/su`. The exploit core runs in the background with a
timeout - some ksud builds never return from `late-load` while root is
already live - and the verdict comes from polling `su`, so the script always
finishes.

## Host driver (sh + adb, works device to device)

`unitool/unitool-host.sh` is a POSIX-sh host driver that automates the whole
flow over adb - on a PC (Linux/macOS/Windows WSL or Git Bash) or on another
Android device itself (Termux: `pkg install android-tools`, then pair with the
target's wireless debugging).

Download `unitool-host.sh` from the prerelease release (next to the bundle),
or take it from the repo. Then:

```sh
sh unitool-host.sh devices                  # list attached devices
sh unitool-host.sh info                     # model/android/kernel/abi + root status
sh unitool-host.sh check                    # info + both implants' compatibility
sh unitool-host.sh root                     # push bundle, extract, execute temp root
sh unitool-host.sh su id                    # run a command as root on the device
sh unitool-host.sh clean                    # remove unitool files from the device
```

Add `-s <serial>` to any command when more than one device is attached.
`info` and `check` report both implants: **DirtyFrag** (CVE-2026-43284,
KMI table from `DirtyFragStrategy.SUPPORTED_LKMS` - kernel support only,
since its ESP session can only be opened by the app's IpSecManager) and
**GhostLock** (CVE-2026-43499, the exploit the adb/shell flow actually runs).
`root` uses `unitool-ondevice.tar.gz` from the working directory (or
`BUNDLE=/path ...`), and otherwise downloads it from the prerelease release.
It skips everything if the device is already rooted, and verifies
`su -c id` reports uid 0 before claiming success.

## Host driver (Python)

`unitool/unitool.py` is a cross-platform host driver (Python 3.8+, stdlib
only).

What it does, end to end:

1. **Compatibility check** - arch, kernel release, upstream GhostLock profile
   lookup, manager/ksud detection, re-entry guard.
2. **Profile resolution** - downloads `<uname -r>.conf` and its includes from
   the upstream assets dir (or takes `--profile <file>.conf`), compiles it to
   the GLK1 binary with the JVM compiler (Java 11+ needed on the host).
3. **Staging** - pushes `temproot-cli`, `ghostlock` (the CVE-2026-43499 core)
   and `bootstrap` from the rolling prerelease to `/data/local/tmp/unitool/`,
   and stages `ksud` from the installed manager - or the standalone `ksud`
   from the prerelease when no manager is installed.
4. **Execution** - runs the exploit itself (futex PI UAF: SELinux permissive,
   cred = init_cred, then `ksud late-load --kmi <kmi> --allow-shell`).
5. **Root** - verifies `su -c id` reports uid 0 and installs a `su` wrapper at
   `/data/local/tmp/unitool/su`.

```sh
python unitool.py check          # compatibility report
python unitool.py run            # check + fetch + compile + push + exploit + verify
python unitool.py su "id"        # run a command as root
python unitool.py clean          # remove staged files from the device
```

Useful flags: `--serial <id>` (multiple devices), `--profile <file>.conf`
(kernels with no upstream profile), `--workdir`, `--refresh` (re-download
binaries).

## Root by default, no prompts

- **adb shell is root by default.** The core's root script late-loads KernelSU
  with `--allow-shell`, and KernelSU grants uid 2000 (shell) unconditionally -
  `adb shell su -c id` works with no manager interaction.
- **Apps:** KernelSU enforces su grants *in the kernel* and only the manager
  app may change the allowlist (`SET_APP_PROFILE` requires manager identity;
  `ksud` has no allowlist command in any fork). No CLI can pre-grant apps on
  stock KernelSU - allow apps once in the manager's Superuser tab.
- **Reboot clears everything** (temporary root, stock device again).

## Why no DirtyFrag in the CLI

DirtyFrag (CVE-2026-43284) writes the page cache through an in-place ESP
decrypt, and the required SA + UDP-encapsulation socket can only be created by
the app through `IpSecManager` - an adb shell process can never create one.
That path still needs the Temporary Root app; `check` reports the kernel
branch and module it would use.

## Device binaries

`temproot-cli` (staging, handoff wrapper, exec), `ghostlock` (exploit core)
and `bootstrap` (root-stage protections + soft reboot) are built by CI and
published as bare assets on the rolling [prerelease](../../releases/tag/prerelease);
`unitool.py` downloads them automatically (`--workdir` caches them).
`profile-compiler-libs.zip` holds the cross-platform compiler jars
(`com.ghostlock.app.cli.ProfileCli`), runnable by any JVM 11+.

---

# Manual / advanced flow

The pieces above can also be driven by hand.

## GhostLock - standalone

```sh
adb push temproot-cli ghostlock bootstrap <kernel>.glk1 /data/local/tmp/unitool/
adb shell chmod 755 /data/local/tmp/unitool/*
adb shell 'cd /data/local/tmp/unitool && GHOSTLOCK_HOME=$PWD TMPDIR=$PWD \
    ./temproot-cli ghostlock <kernel>.glk1'
```

`temproot-cli` resolves the core and `ksud` next to itself, stages the same
handoff wrapper the app uses (`bootstrap --protect <ksud>`, the real `ksud`,
then `bootstrap --reboot <ksud>` after a successful late-load) and execs the
core with `--load-prebuilt-profile`. Options: `--core`, `--ksud`,
`--bootstrap`, `--home`, `-- ARGS...` (forwarded to the core verbatim).

## temproot-cli check

`check [--profile-dir DIR] [--bin PATH] [--core PATH] [--ksud PATH]` prints
the same gates the app checks - arch, kernel branch, matching LKM,
`CONFIG_MODULE_SIG_FORCE`, staged binaries, GhostLock profile presence - and
exits 0 when at least one path is ready.

## DirtyFrag - needs the app's ESP session

`temproot-cli dirtyfrag [--bin PATH] -- ARGS...` forwards an existing ESP
session to `libtemproot.so`:

```sh
adb shell /data/local/tmp/unitool/temproot-cli dirtyfrag -- \
    --encap-port N --sender-port N --spi N --aes-key HEX \
    --lkm temproot|dfr [--soft-reboot 0|1] [--ksud-src PATH]
```

## Source map

- `unitool/unitool.py` - the cross-platform host driver
- `app/src/main/jni/cli/temproot_cli.c` - the on-device CLI (C, libz for
  `/proc/config.gz`)
- `profile-core/src/main/kotlin/com/ghostlock/app/cli/ProfileCli.kt` - the
  host compiler entry point (`com.ghostlock.app.cli.ProfileCli`)
