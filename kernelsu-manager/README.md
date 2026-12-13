# kernelsu-manager/ - the APK as its own SU manager

The Temporary Root APK no longer hands root to a separate KernelSU manager
app: it **is** the manager. This directory holds the CI plumbing that makes
that possible.

## Why a custom KernelSU build is required

KernelSU's kernel module enforces the manager identity *in the kernel*
(`kernel/manager/apk_sign.c`): an APK is the manager iff its v2 signing
certificate SHA-256 equals a hash compiled into the module
(`KSU_EXPECTED_SIZE` / `KSU_EXPECTED_HASH` Kbuild variables). There is no
supercall that lets a root process appoint an arbitrary manager. So becoming
the manager requires rebuilding `kernelsu.ko` with **our** APK certificate's
hash.

## What the CI builds

- `build-ksu-src.sh` - clones KernelSU (pinned tag), applies
  `kernel-allow-all.patch`.
- `kernel-allow-all.patch` - root-by-default policy: unlisted apps get root
  automatically (`__ksu_is_allow_uid` returns true outside system uids;
  explicit allowlist entries, including denies, are still honored).
- `build-ksu-ko.sh` - builds `kernelsu-<kmi>.ko` per GKI KMI in the same
  ddk-min containers as the exploit LKMs, with
  `KSU_EXPECTED_SIZE/HASH` from `signing/manager-signature.env` (the cert in
  `signing/temproot-release.p12`, which also signs the APK).
- `build-ksud.sh` - rebuilds `ksud` (Rust, aarch64-linux-android) with
  `KSU_PACKAGE_NAME=build.bytes.temproot`, embedding the custom modules as
  `{kmi}_kernelsu.ko` assets. Consequences:
  - no installed KernelSU manager app is needed for root handoff;
  - after `late-load`, ksud restarts the manager via
    `am start build.bytes.temproot/me.weishu.kernelsu.ui.MainActivity` -
    the app ships an activity with exactly that class name
    (`app/src/main/java/me/weishu/kernelsu/ui/MainActivity.java`).

## Wiring

- `signing/manager-signature.env` must always match the certificate that
  signs the release APK; `app/build.gradle.kts` falls back to the committed
  PKCS12 when no signing secret is configured, so CI builds are
  self-consistent. Regenerating the keystore requires regenerating the env
  file and rebuilding every kernelsu.ko.
- The `build-temproot` job packs the custom ksud into the APK as
  `lib/arm64-v8a/libksud.so` (jniLibs); `ExploitRunner.suManagerPackage()`
  defaults to the app itself, so `stageAssets` copies the bundled ksud.
- The unitool on-device bundle ships the same custom ksud.

## Guarantees and limits

- adb shell gets root via `--allow-shell` (as before); apps get root
  **automatically** by the patched policy - no per-app grant prompts.
- System uids (1000, <2000) are still excluded; explicit denies survive.
- Everything is temporary: rebooting clears the loaded module, root and all.
