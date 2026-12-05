# UniTool - Temporary Root over adb, no app

`unitool/unitool.py` is a cross-platform host driver (Python 3.8+, stdlib
only) plus the on-device binaries that turns a USB-connected device into a
temporary root shell - install nothing on the device except a KernelSU-family
manager (which provides `ksud`).

What it does, end to end:

1. **Compatibility check** - arch, kernel release, upstream GhostLock profile
   lookup, manager/ksud detection, re-entry guard.
2. **Profile resolution** - downloads `<uname -r>.conf` and its includes from
   the upstream assets dir (or takes `--profile <file>.conf`), compiles it to
   the GLK1 binary with the JVM compiler (Java 11+ needed on the host).
3. **Staging** - pushes `temproot-cli`, `ghostlock` (the CVE-2026-43499 core)
   and `bootstrap` from the rolling prerelease to `/data/local/tmp/unitool/`,
   and copies `ksud` out of the installed manager.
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
(`com.ghostlock.app.cli.ProfileCliKt`), runnable by any JVM 11+.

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
  host compiler entry point (`com.ghostlock.app.cli.ProfileCliKt`)
