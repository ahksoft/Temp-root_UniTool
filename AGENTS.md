# AGENTS.md

Android app that exploits kernel bugs to load a privileged session and hand root to a
KernelSU-compatible manager. Two paths:

- **DirtyFrag** (CVE-2026-43284): in-place AES-CBC ESP page-cache write, then a bundled LKM per KMI.
- **GhostLock** (CVE-2026-43499): futex PI use-after-free, driven by a per-kernel profile.

Java orchestration + native binaries + LKM (DirtyFrag only) + a vendored C++ core (GhostLock).

## Build

- `make` — full release: builds all DirtyFrag LKMs in podman DDK containers, runs `:app:assembleRelease`, copies to `out/TemporaryRoot.apk`. Requires exported `SIGNING_PASS` and `SIGNING_ALIAS`; `keystore.jks` / `signing.properties` are generated and gitignored. Needs bash + podman (Linux/WSL/macOS).
- `./gradlew :app:assembleDebug` — APK only. Works on Windows, but needs prebuilt `app/src/main/jni/ko/*.ko`; CMake `.incbin`s all eight and the build fails if any are missing. `make clean` deletes them.
- `./gradlew :app:assembleRelease` without `signing.properties` silently falls back to debug signing.
- JDK 21 (`gradle/gradle-daemon-jvm.properties`), compileSdk/targetSdk 37, minSdk 32, `arm64-v8a` only. Version `2.0`, `versionCode 5`.
- The app has no tests. `profile-core` has one (`ProfileCompilerTest`); run `:profile-core:test` after touching the compiler. Everything else is verified by `assemble` plus a device run.
- `make` derives `DDK_IMAGE`/`DDK_RELEASE` by parsing the `image:` line in `.github/workflows/build.yml` — update the workflow, not the Makefile, when bumping the DDK.
- CI (`.github/workflows/build.yml`) builds a signed release from secrets `KEYSTORE_BASE64` / `KEYSTORE_PASSWORD` / `KEY_ALIAS`, and falls back to debug signing when they are absent. Pushing a `v*` tag publishes a GitHub release.

## The APK as its own SU manager (kernelsu-manager/, signing/)

- The release APK is signed with the committed `signing/temproot-release.p12`; CI rebuilds `kernelsu.ko` per GKI KMI with that certificate's SHA-256 as `KSU_EXPECTED_SIZE/HASH` (`signing/manager-signature.env`), so the kernel recognizes `build.bytes.temproot` as the SU manager. `kernel-allow-all.patch` makes every app root-by-default (explicit denies still honored). A custom `ksud` (Rust, `KSU_PACKAGE_NAME=build.bytes.temproot`) embeds those modules and is packed into the APK as `libksud.so` - no installed manager app is needed, and after `late-load` ksud `am start`s `me.weishu.kernelsu.ui.MainActivity` (an activity the app ships under exactly that class name). See `kernelsu-manager/README.md`.

## adb CLI (unitool/, cli/, app/src/main/jni/cli/)

- `unitool/unitool.py` is the no-app flow: a cross-platform (stdlib-only) host driver that checks device compatibility, downloads `<uname -r>.conf` from the upstream list, compiles it with the JVM compiler, pushes `temproot-cli`/`ghostlock`/`bootstrap` from the rolling prerelease plus `ksud` pulled from the installed KernelSU-family manager, runs the exploit and verifies `su -c id`. Root for adb shell is default because the core late-loads KernelSU with `--allow-shell`; app grants are kernel-enforced manager decisions and cannot be automated.
- `unitool/unitool-host.sh` is the plain-sh host driver (any adb host: PC, or another Android device via Termux + android-tools): `devices`/`info`/`check`/`root`/`su`/`clean` with `-s <serial>`; `root` pushes the bundle (local `unitool-ondevice.tar.gz`, `$BUNDLE`, or downloads it from the prerelease), extracts to `/data/local/tmp/unitool`, runs the device-side `unitool.sh check` + `run` and verifies `su -c id` reports uid 0; skips when the device is already rooted.
- `unitool.sh check` and `unitool-host.sh info/check` report both implants: DirtyFrag kernel support (the `DirtyFragStrategy.SUPPORTED_LKMS` table, with the caveat that its ESP session is app-only via IpSecManager) and GhostLock (bundled profile for the running kernel - what the shell flow runs).
- `unitool/unitool.sh` is the device-only variant: POSIX sh, runs from `adb shell` on the device itself or device-to-device over wireless debugging. It consumes the CI-built `unitool-ondevice.tar.gz` (`unitool/build-bundle.sh`, run in the build job) which bundles the binaries, a **standalone `ksud`** (from the official tiann/KernelSU release; embeds `kernelsu.ko` per GKI KMI, so **no KernelSU manager app is needed** - an installed manager is only a fallback) plus **every** upstream profile precompiled to `.glk1`, so no JVM is needed anywhere at run time. `cmd_run` backgrounds the exploit core with a timeout and takes its verdict from polling `su` (some ksud builds never return from `late-load` while root is already live).
- `temproot-cli` (`cli/temproot_cli.c`, CMake target in the app's externalNativeBuild) is the on-device front end: `check`, `ghostlock` (standalone, needs a compiled `<uname -r>.glk1`) and `dirtyfrag` (forwards ESP session arguments to `libtemproot.so`; the SA itself can only come from the app's IpSecManager). It is a plain-named executable on purpose - AGP only packages `lib*.so`, so it never lands in the APK; `make cli` copies it from the cxx output dir to `out/`.
- `ProfileCli.kt` (`com.ghostlock.app.cli.ProfileCli`) is the host-side GLK1 compiler (`make profile-compiler` -> `out/profile-compiler/`); it reuses `ProfileCompiler` and mirrors `GhostLockProfile`'s upstream include/preset download with `--fetch-deps`. `profile-core` now also has the `application` plugin for this - the app module still consumes it as a plain library.
- Workflow and caveats live in `cli/README.md`. The C CLI links libz for `/proc/config.gz` and keeps its module table in sync with `DirtyFragStrategy.SUPPORTED_LKMS` and `CMakeLists.txt`.
- CI (`build.yml`) also collects `temproot-cli`, `ghostlock` (bare, renamed from `libghostlock.so`) and `bootstrap` from the cxx output dir, tars `:profile-core:installDist` into `profile-compiler-linux-x64.tar.gz`, zips its jars into `profile-compiler-libs.zip`, and assembles `unitool-ondevice.tar.gz` via `unitool/build-bundle.sh` (all upstream profiles compiled, ~90 confs, non-profile includes/presets skipped by compiler failure) and publishes `unitool-host.sh` and `ksud` next to it; all are uploaded as artifacts and attached to releases alongside the APK.

## Architecture

- `MainActivity` owns the single page: strategy picker, check, run, console, manager download and install. `SettingsActivity` holds the toggles and the GhostLock profile import; `AboutActivity` the credits and donation links.
- `VulnerabilityStrategy` is the extension point. `MainActivity` registers `DirtyFragStrategy` and `GhostLockStrategy`; the picker, tips, check and run all read from the strategy, so a new path needs no UI change.
- DirtyFrag: `ExploitRunner` opens the IpSec transform, stages `libksud.so` and `libbootstrap.so`, execs `libtemproot.so` and streams stdout. `lkm/temproot.c` is compiled per-KMI, embedded into `exp.c`; `bootstrap.c` runs as root after `insmod`, applies RO / disable-modules / soft-reboot, then launches `ksud`.
- GhostLock: `GhostLockStrategy` resolves a profile (upstream list first, imported `.conf` second), `GhostLockProfile` compiles it to `filesDir/ghostlock/<uname -r>.glk1`, then execs `libghostlock.so` from `nativeLibraryDir`. The core calls `ksud` itself, so `GHOSTLOCK_KSUD` points it at a wrapper: `bootstrap --protect <ksud>`, the real `ksud "$@"`, then `bootstrap --reboot <ksud>` 6 s after a successful late-load.
- `libtemproot.so`, `libbootstrap.so` and `libghostlock.so` are executables renamed `.so` because AGP only packages `lib*.so`. They are exec'd from `nativeLibraryDir`, so `useLegacyPackaging` and `android:extractNativeLibs="true"` must stay enabled.
- `profile-core/` is a Kotlin module (parser, resolver, merger, exporter). `ProfileExporter`, `ProfileResolver` and `ProfileMerger` are reachable only through `ProfileCompiler`; the app calls `ProfileCompiler.compile` on every start.

## Kernel targets are duplicated (DirtyFrag only)

Adding or removing a KMI means editing all of:
`Makefile` (`KMIS`), `.github/workflows/build.yml` (matrix), `app/src/main/jni/CMakeLists.txt` (`KO_FILES`), `app/src/main/jni/exp.c` (`.incbin` asm block + `KoImage` table + externs), and `DirtyFragStrategy.SUPPORTED_LKMS`. The `temproot-<kmi>.ko` filename is the contract between them.

GhostLock needs no LKM. Its "target" is a profile file named `<uname -r>.conf`, and adding one is a data change, not a code change.

## Cross-language coupling that fails silently

- `applicationId` `build.bytes.temproot`, prefs file `temporary_root`, and keys `su_manager` / `soft_reboot` / `disable_modules` are hardcoded in `app/src/main/jni/bootstrap.c` under `/data/user_de/0/build.bytes.temproot/`. Renaming any of them breaks the root handoff with no build error.
- Java settings use device-protected storage (`createDeviceProtectedStorageContext()`); `bootstrap.c` reads that XML directly. Keep writes on the same context.
- GhostLock state is separate: `filesDir/ghostlock/` holds `<uname -r>.conf`, the compiled profile and `ksud.sh`. That is normal credential-encrypted storage, unlike the prefs.
- `/dev/tr` is the one-shot re-entry guard checked by `ExploitRunner` and `BootReceiver`. `/dev/trm*` files are debug breadcrumbs emitted by `bootstrap.c`, not functional state.

## Repo gotchas

- The package `build.bytes.temproot` lives under `app/src/main/java/build/`, which collides with Gradle's `build/` ignore rule. `.gitignore` only re-includes `*.java` directly in that folder, so new files or subpackages there are ignored by default.
- `mockups/` (design reference) and `lkm/nord2-4.19/` (`device.config` reference dump; non-GKI 4.19 is unsupported) are local only and untracked.
- `README.md` is maintained by the project owner; `CHANGELOG.md` is the release history. Update the changelog with user-visible changes.
- Never commit `signing.properties`, `keystore.jks`, or `local.properties`.
