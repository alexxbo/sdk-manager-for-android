# SDK Manager for Android — notes for coding agents

SDK Manager for Android is a native SwiftUI Mac app (macOS 14+, follows the light or dark appearance, English UI)
that replaces the Android SDK Manager and the core of the Device Manager
without an IDE. It drives Google's Android CLI (`android`, Homebrew) with
`--no-metrics --sdk=<path>`. Packages come only through the CLI, never
`sdkmanager`; the one thing the app downloads into the SDK itself is a missing Pixel frame.

## Layout

- `Sources/AndroidManagerCore` — parsers, catalog, change runner, device actions, connected phones, project scanner (no UI).
- `Sources/AndroidManager` — SwiftUI app. `M3/` holds the Material Design 3 scheme (dynamic light/dark colours), fonts,
  custom shapes, controls and in-window menu and dialog overlays; `Resources/Fonts` the bundled TTFs, which
  `build-app.sh` copies to `Contents/Resources/Fonts`.
- `Tests/AndroidManagerTests` — tests of `AppModel` and the menu bar menu, for behaviour that only the app's own state shows.
- `Tests/AndroidManagerCoreTests` — unit tests on real CLI output, `package.xml` and AVD ini files.
  `ConfirmDialogTests` opens the app's confirm dialog and Copy form in a window and sends them keys.
  `JourneyTests` run the real CLI and emulator and only when `AM_SCRATCH_ROOT` points at a scratch folder
  holding `home/` and `sdk/`; they refuse any path containing `Library/Android`.
- `reference/rea-captures` — CLI 1.1 captures kept as a regression reference.
- `docs/images` — the README's icon and screenshots. They are taken with the app's `AM_SNAPSHOT_DIR` hook (`AM_SHOTS`
  picks the steps, `AM_APPEARANCE` the theme, `AM_DEFAULTS_SUITE` a scratch defaults domain) under a scratch `HOME` reached through a neutral path such as a
  `/Users/Shared/demo` link, because the app shows the SDK and AVD paths. They are saved as 256-colour PNGs with
  rounded corners to keep the repository small. Two pictures are not hook output: `pixel-frame.png` is a scratch emulator's screen (from `adb exec-out screencap`) inside the Pixel 8 frame art of its skin folder, and `menu-bar.png` composes the macOS top bar with the menu pictures; the hook writes neither.
- Device frames: `DeviceFrames.swift` downloads a missing frame into `<sdk>/skins` from Google's repository at the commit
  `DeviceTable.swift` names, checked against the table's SHA-256, never into a folder that exists.
  `Resources/DeviceFrames` holds its license notice, which `build-app.sh` copies into the app.
  `AM_FRAMES_URL=<url>` (a `file://` folder of `<skin>.tar.gz` works) replaces the source; a release build keeps it,
  and the checksums apply to it too.
- `scripts/build-app.sh` — builds `SDK Manager for Android.app`: universal, whole bundle ad-hoc signed; `VERSION` and `BUILD` inputs
  (default `0.0.0-dev`). `scripts/make-dmg.sh` packs it into `dist/` as an ULFO DMG with a `.sha256`.
- `.github/workflows` — `ci.yml` (build, tests, DMG artifact) and `release.yml` (a `v*` tag publishes a GitHub release,
  a pre-release when the tag has `-`; notes come from `CHANGELOG.md`). The tag is the only source of the version. A second job, `cask`, then bumps
  the cask in `alexxbo/homebrew-tap` with `scripts/update-cask.sh`, pushing over the `TAP_DEPLOY_KEY` deploy-key secret;
  it skips with a notice when the secret is absent. It runs on Linux, so `update-cask.sh` must work with bash and GNU sed.
  `rerun.yml` reruns the failed jobs of a CI or Release run when none of them got a machine: GitHub cancels a job after
  15 minutes without a free macOS runner, before any step. It stops at attempt 10, so do not rerun such a run by hand
  before that. It runs from `main` only. The build stays on `macos-26` although Intel runners are short less often,
  because no other job runs the code on arm64.
- `icon/AppIcon.icon` — the app icon, an Icon Composer document drawn after the sample icon on Android's adaptive icon
  page: SVG layers for a blue gradient background (`background.svg`, hidden in the dark and tinted styles so the
  system background shows) and a foreground of the eight-point badge (`badge.svg`, `badge-shadow.svg`) and the
  Android robot head (`android.svg`). `icon.json`'s own gradient fill ignores `orientation` and always runs top to
  bottom, so the diagonal gradient is an SVG layer. The SVGs use Android's 108 dp layer
  coordinates; their viewBox is the inner 72 dp that an Android launcher shows inside its mask, which macOS fills with
  its squircle, and the foreground stays inside the 66 dp safe zone. The robot head needs the CC BY 3.0 attribution in
  `README.md`. `build-app.sh` compiles the icon with `actool` from Xcode 26 or later into `Assets.car` and
  `AppIcon.icns`; with an older Xcode the app builds with the generic icon. Preview a change without building:
  `"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" "$PWD/icon/AppIcon.icon" --export-image --output-file out.png --platform macOS --rendition Default --width 1024 --height 1024 --scale 1`
  (renditions: `Default`, `Dark`, `ClearLight`, `ClearDark`, `TintedLight`, `TintedDark`).

Build and test: `swift build`, `swift test --skip JourneyTests`.

## Rules

- Never run `android sdk list`, `install` or `update` against a real SDK in tests: they write `.sdk/` and licenses
  into the SDK folder. Use a scratch SDK and a scratch `HOME`.
  A scratch `HOME` does not redirect `UserDefaults`: set `AM_DEFAULTS_SUITE=<name>` for any app run, or its operations count
  toward the real star request and the `star-no` step answers it. Afterwards run `defaults delete <name>`: the suite's file
  lands in the real preferences folder. The `star`, `star-no` and `star-yes` AM_SHOTS steps show the star card and answer it without or with opening the repository; `star-link` presses the rail link.
- The CLI ignores `ANDROID_AVD_HOME` and always uses `$HOME/.android/avd`, so a scratch `HOME` redirects it.
- `avdmanager` is a JVM tool and ignores `$HOME`: set `ANDROID_AVD_HOME` too, or it writes into the real AVD folder.
- Update check test hooks: `AM_RELEASES_URL=<url>` (a `file://` URL works) replaces the GitHub releases endpoint and
  `AM_CASK=<owner>/<tap>/<token>` replaces `alexxbo/tap/sdk-manager-for-android`, so a scratch tap can be upgraded.
  `update-check.json` in the support folder holds the last check; delete it to ask again before an hour passes.
- After `brew upgrade` the new bundle is quarantined again, and clearing it works on a bundle that was never launched
  quarantined; on one that was, macOS answered "Operation not permitted". `open` passes the caller's environment on.
- Homebrew's `android` is a launcher that runs `~/.android/bin/android-cli` (downloaded only when missing), so
  `brew upgrade` leaves that copy behind. `android info` prints both (`version`, `launcher_version`), and
  `android update` replaces the copy. `AM_CLI_METADATA_URL=<url>` replaces Google's latest-version file. To reproduce
  a stale copy, put an older `android-cli` in a scratch `HOME`'s `.android/bin`; CLI 1.0 is a JVM build and takes
  the default SDK path from the real home, so always pass `--sdk`.
- The CLI accepts licenses silently on install, so the confirm dialog is the only place a person sees them. The texts
  and each package's license id come from the CLI's protocol-buffer index, `<sdk>/.sdk/objects/<refs/remote>`, which
  `sdk list` writes. A license is accepted when `licenses/<id>` holds the SHA-1 of its text with wrapped lines joined
  and runs of spaces collapsed. An install or update also accepts the license of each package already in the SDK whose
  exact revision the index lists; a removal accepts none. The AM_SHOTS steps `confirm-missing` and `confirm-cli-update` open the two new confirm dialogs.
- `AM_ANDROID_BINARY=<path>` replaces the CLI lookup (to show the missing-CLI banner without touching the install).
- Never call `android sdk update` without a package: it updates everything.
- Running AVDs are detected from the process table, not from `multiinstance.lock` (it stays after exit).
- Phones come from `<sdk>/platform-tools/adb devices -l`, read only while the Devices tab is up (it starts the adb server).
  `android install` takes a serial, not an AVD name, so running emulators are matched with `adb -s <serial> emu avd name`.
  The `mirror:<device>` and `install:<device>=<apk>[+<apk>]` AM_SHOTS steps mirror and drop on a running device.
  To try it away from real phones and other emulators, start a private server first:
  `ANDROID_ADB_SERVER_PORT=5038 ADB_LOCAL_TRANSPORT_MAX_PORT=5554 adb --one-device none start-server`, and keep the port
  set for the emulator and the app.

## Menu bar

`MenuBar.swift` rebuilds the menu from the disk and the process table each time it opens. Closing the window keeps the
app running. The `menubar` AM_SHOTS step prints the menu, draws the icon and takes a picture of the open menu
(`menubar:<device>` of a device's submenu); the picture uses `screencapture`, which needs the Screen Recording
permission. `menu-pick:<device>/<title>` or `menu-pick:<title>` performs an item, and `close-window`, `reopen` and
`windows` check the window.

## Create and copy devices

The app writes phones, tablets and foldables itself (`DeviceModels.swift`), because the CLI offers no Pixel profile and
cannot choose the image: `config.ini` is the CLI's `medium_phone` file plus the model's device keys and the chosen
image's `source.properties`, then the `.ini`. Missing packages go through `android sdk install` first. `skin.*` keys are
written only when `<sdk>/skins/<skin>` holds a `layout`, or `default/layout` for a foldable.

`DeviceTable.swift` is generated: `JAVA_HOME=<JDK 17> scripts/device-table.py <sdk>` asks `avdmanager` from
cmdline-tools 24.0 for each model (the SDK needs `cmdline-tools/latest`, `emulator` and one system image). Change the
model list in the script, not in the table. The script also downloads each frame archive at `FRAMES_COMMIT` and writes
its checksums into the table.

On the API 37.2 image the status bar clock sits under the frame's rounded corner of a Pixel 9, on a device made by
`avdmanager --skin` too: the image places it there.

Desktop profiles go through `android emulator create <profile>`. The CLI names the device after the profile, refuses a taken
name and cannot choose the system image (it picks and downloads one, such as android-36.1 `google_apis_playstore` for
`small_phone` and android-35 `google_apis_playstore_tablet` for `medium_tablet`). So the app runs it with `HOME` set to a
throwaway folder, then moves the device into the real AVD home under the typed name: the folder, the `.ini` (`path`,
`path.rel`), `AvdId` and `avd.ini.displayname` in `config.ini`.

That command downloads what is missing (`platform-tools`, `emulator`, the image) and accepts the licenses, and the image for
a profile follows no rule the app could repeat. So the app first runs the same command against a stand-in SDK in the
throwaway folder: only the `package.xml` files of the installed packages, and a read-only `.sdk/arch`. The CLI then stops
with `Failed to download package archive for <package>: …/.sdk/arch/<sha1>.part` before it fetches anything; the index
maps the SHA-1 to the package, its size and its license. The app marks that package installed and runs the command again
until it succeeds. CLI 1.0 hides that path (`<elided>`); the app then says that it cannot show the licenses.
`testTheRealCLINamesTheImageAndItsLicenseWithoutDownloading` checks these words against the real CLI.

Copy clones the folder without `hardware-qemu.ini` and the
lock files, and needs the source stopped. The `new-device`, `family:<name>`, `profile:<id>`, `images`, `image:<package path>`, `device-name:<text>`,
`copy-device:<name>`, `submit-device`, `wait-device-check` and `cancel-device` AM_SHOTS steps drive the forms; `images`
also saves the open list as a `-popover` picture.

## Recipe: create a device with a system image you choose

Tested with Android CLI 1.1, JDK 17 and `cmdline-tools/latest`:

```sh
SDK=~/Library/Android/sdk
export JAVA_HOME=/Library/Java/JavaVirtualMachines/zulu-17.jdk/Contents/Home   # any JDK 17
export ANDROID_SDK_ROOT="$SDK"
# 1. Command-line tools (provides avdmanager) and the system image, through the CLI
android --no-metrics --sdk="$SDK" sdk install cmdline-tools/latest
android --no-metrics --sdk="$SDK" sdk install system-images/android-36/google_apis_playstore/arm64-v8a
# 2. Create the AVD. Pick a profile with: avdmanager list device -c
echo no | "$SDK/cmdline-tools/latest/bin/avdmanager" create avd \
  -n Pixel_7_API_36 -k "system-images;android-36;google_apis_playstore;arm64-v8a" -d pixel_7
# 3. Check: the device shows up in the app, or
android --no-metrics --sdk="$SDK" emulator list
```

To try the recipe without touching real devices, also `export HOME=<scratch>` and
`ANDROID_AVD_HOME=<scratch>/.android/avd`. `echo no` answers the prompt about a custom hardware profile.

## Findings the app relies on

- Quick Boot saves `default_boot` into each `*.qcow2` file and `snapshots/default_boot` on every stop. `--cold` only skips loading.
  `fastboot.forceColdBoot=yes` in `config.ini` stops both loading and saving; the app's "Always cold boot" sets it.
- `qemu-img snapshot -d default_boot` frees clusters but the qcow2 file does not shrink; the app then compacts it with
  `qemu-img convert` keeping the backing file, verifies with `qemu-img compare`, and swaps it in only if smaller.
- The Android CLI that `android` resolves to depends on `$HOME`: an existing `~/.android/bin` copy can be older (1.0)
  than the Homebrew one (1.1). The app shows the engine version. List and install output format is the same.
- The CLI listing has no download sizes; confirm sheets say "size unknown" for installs.
- `actool` can resolve a relative `.icon` path against a folder other than the current one and fail with "no such file":
  pass absolute paths.
- `ictool` writes PNGs tagged Display P3: convert them to sRGB before comparing colour values with sRGB art.

## Style

UI strings in English. Code comments only record decisions. No keys, tokens or personal paths in code or history.
