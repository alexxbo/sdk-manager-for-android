<div align="center">

<img src="docs/images/icon.png" width="128" height="128" alt="SDK Manager for Android app icon">

# SDK Manager for Android

**Manage the Android SDK and emulator devices on your Mac, without opening an IDE.**

[![CI](https://github.com/alexxbo/sdk-manager-for-android/actions/workflows/ci.yml/badge.svg)](https://github.com/alexxbo/sdk-manager-for-android/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/alexxbo/sdk-manager-for-android?include_prereleases)](https://github.com/alexxbo/sdk-manager-for-android/releases)
[![License: MIT](https://img.shields.io/github/license/alexxbo/sdk-manager-for-android)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)

[**Download**](https://github.com/alexxbo/sdk-manager-for-android/releases) ·
[Install](#install) ·
[Build from source](#build-from-source) ·
[Support](#support)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/platforms-dark.png">
  <img src="docs/images/platforms-light.png" alt="SDK Platforms tab: packages grouped by API level, with the installed platform and system image marked Installed">
</picture>

## Features

Three features to look at first:

<table>
  <tr>
    <td width="75%"><img src="docs/images/newdevice-light.png" alt="New device form in light mode: the Phones, Tablets, Foldables and Desktop tabs, with Pixel 10 selected in the Phones list"></td>
    <td width="25%"><img src="docs/images/pixel-frame.png" alt="Emulator screen of a Pixel 8 running Android, inside the Pixel 8 device frame, with the status bar clock visible"></td>
  </tr>
  <tr>
    <td align="center"><b>New device.</b> Pixel phones, tablets and foldables, on the system image you choose</td>
    <td align="center">The emulator in its Pixel frame</td>
  </tr>
</table>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/disk-dark.png">
  <img src="docs/images/disk-light.png" alt="Disk tab after Check projects: a line saying the projects name one package this SDK does not have, with an Install them button, an NDK marked not found in projects, the Caches and Gradle tile, and the Move selected to Trash button below the list">
</picture>

**Project check.** After **Check projects**, the Disk tab offers to install the packages your projects name and the SDK
lacks, and marks the platforms, build-tools and NDKs that no project names. See
[Find what you can remove](#find-what-you-can-remove).

<picture>
  <img src="docs/images/menu-bar.png" alt="The top right of the macOS menu bar: the SDK Manager for Android icon is highlighted among the system icons, and its menu is open with the Demo Phone submenu showing Start, Cold boot and Start headless greyed out and Stop enabled">
</picture>

**Menu bar.** Start, cold boot, start headless (needs Android CLI 1.1) or stop a device from the menu bar icon,
without opening the window. Closing the window keeps the app running in the menu bar; quit with ⌘Q or **Quit SDK Manager**.

All features:

- **SDK Platforms and SDK Tools.** Install, update and remove packages from the Stable, Beta or Canary channel,
  with platforms and system images grouped by API level.
- **Devices.** Create a Pixel or generic phone, tablet or foldable on the system image you choose, or a desktop device
  from the Android CLI's profiles. A Pixel gets its frame around the emulator: when the SDK has none in `skins`, the
  app downloads it from Google's repository and checks each file against a checksum it carries. Without a connection
  the device is created without a frame. Copy a device, start, cold boot or stop an emulator, wipe its data, delete its
  Quick Boot snapshot, delete it or show it in Finder.
- **Phones, mirroring and APKs.** Phones that adb sees are listed under the emulators. **Mirror** opens a phone's screen
  in Google's device hub window (a running emulator has **Mirror screen** in its More menu); this needs Android CLI 1.1.
  Drop an `.apk` file on a phone or a running emulator to install it; several files dropped together are installed as the
  split APKs of one app. Listing and installing use the SDK's Platform-Tools.
- **Licenses before you install.** When a package needs an SDK license you have not accepted, the confirm dialog shows
  its text first. Creating a device does the same for the system image and tools that it downloads. Both also show the
  licenses of packages already in the SDK, because the Android CLI accepts those in the same run.
- **Android CLI check.** The app tells you when the CLI that runs is out of date, and updates it on your click. This
  happens after `brew upgrade` too: Homebrew's `android` starts the copy in `~/.android/bin`, which stays as it was.
- **Menu bar.** Start, cold boot, start headless (needs Android CLI 1.1) or stop a device without opening the window.
  Closing the window keeps the app running; quit with ⌘Q or **Quit SDK Manager** in the menu.
  The icon gets a dot when the last loaded package list holds an update for something you have installed, or when a new
  version of the app is out.
- **Disk cleanup.** See how much space packages, devices, `~/.android` caches and Gradle versions take, and
  [find what none of your devices or projects use](#find-what-you-can-remove) so you can remove it. After
  **Check projects**, the Disk tab also offers to install the platforms, build-tools and NDKs your projects name and the
  SDK lacks.
- **Native.** A small SwiftUI app in Material Design 3 that follows the macOS light or dark appearance.
- **No SDK downloader of its own.** Packages come through Google's Android CLI, the same `android` command you can run
  yourself. The app itself downloads only the Pixel frames a new device lacks.

<table>
  <tr>
    <td width="50%"><img src="docs/images/devices-dark.png" alt="Devices tab in dark mode: a running Pixel 10 emulator with its Stop button, a stopped Pixel 9 with its Start button, a Pixel 8 phone under the Phones heading with its Mirror button, and the New device button at the bottom right"></td>
    <td width="50%"><img src="docs/images/device-menu-light.png" alt="Device menu of a running emulator in light mode: Mirror screen is enabled at the top, the other items for a running device are greyed out, and Show in Finder is at the bottom"></td>
  </tr>
  <tr>
    <td align="center">Devices</td>
    <td align="center">Device actions</td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img width="50%" src="docs/images/confirm-license-dark.png" alt="Confirm SDK changes dialog in dark mode for an install of Android SDK Platform 35: it says the android-sdk-license is not accepted yet, shows its text, and has Cancel and Accept and apply buttons"></td>
  </tr>
  <tr>
    <td colspan="2" align="center">Confirm before any change; a license you have not accepted is shown in full</td>
  </tr>
</table>

## Find what you can remove

The Disk tab lists every SDK package and device by the space it takes. Press **Check projects** and the app reads the
Gradle files in your projects folder: `compileSdk`, `buildToolsVersion` and `ndkVersion`, in build scripts, version
catalogs and properties files. Each platform, build-tools version and NDK that no project names is marked
**not found in projects**, and packages the SDK has retired are marked **obsolete**. Select the ones you do not need,
press **Remove selected packages…**, and the app lists what it will remove and asks before it changes anything.

The same tab marks system images that no device uses (**no device uses it**), lists the `~/.android/cache` and
`~/.android/build-cache` folders, and lists each Gradle version from `~/.gradle` (its wrapper download, version cache and
daemon logs) with its size. A Gradle version can be selected once **Check projects** has read the
`gradle-wrapper.properties` files and none of them names it. **Move selected to Trash…** lists the folders and moves them
to the Trash after you confirm, so Put Back restores them. The shared dependency cache `~/.gradle/caches/modules-2`
is never listed.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/disk-dark.png">
  <img src="docs/images/disk-light.png" alt="Disk tab after Check projects: an NDK marked not found in projects in the package list, with the Move selected to Trash and Remove selected packages buttons below it">
</picture>

The scan reads only the folder you choose, runs when you press the button and stays on your Mac. A mark is a hint:
a project outside that folder, or another tool, can still need the package.

## Requirements

- macOS 14 or later, Apple silicon or Intel.
- Google's Android CLI, the engine the app drives: `brew install --cask android-cli`.

The default SDK is `~/Library/Android/sdk` and can be changed in the app.

## Install

With [Homebrew](https://brew.sh), which also installs the Android CLI:

```sh
brew install --cask alexxbo/tap/sdk-manager-for-android
```

Or by hand:

1. Download `SDK-Manager-for-Android-<version>.dmg` from the [latest release](https://github.com/alexxbo/sdk-manager-for-android/releases).
2. Open the DMG and drag **SDK Manager for Android** to **Applications**.

> [!IMPORTANT]
> **macOS blocks the first launch**, however you install it. The app is not signed with an Apple Developer ID or notarized by Apple.
> Allow it once:
>
> 1. Open the app. When macOS says it cannot verify the app, click **Done**, not **Move to Trash**.
> 2. Open **System Settings > Privacy & Security**, scroll to **Security** and click **Open Anyway**.
>    The button stays for about an hour after step 1.
> 3. Confirm with **Open Anyway** and your password or Touch ID.
>
> After that, the app opens normally.

Each release has a `.sha256` file to check the download: `shasum -a 256 -c SDK-Manager-for-Android-<version>.dmg.sha256`.

### Updates

At launch and once an hour while it runs, also with the window closed, the app reads the newest Android CLI version
number from `dl.google.com`. When the CLI you run is older, a notice in the window offers to update it.
Creating a Pixel whose frame the SDK lacks downloads it from `android.googlesource.com`.

The version is at the bottom of the navigation rail. At launch and while it runs, also with the window closed, the app
asks GitHub for the list of releases once an hour (one request to `api.github.com`, no sign-in; the request carries the
app version, and GitHub sees your IP address, as for any web request). A request that fails is repeated after about five
minutes. When a newer version exists, an **Update** item appears above the version, and **Update SDK Manager to
&lt;version&gt;…** in the menu bar menu; both open the same dialog. A pre-release install is offered pre-releases, a stable
install only stable releases.

- Installed with Homebrew: **Update and restart** runs `brew update` and `brew upgrade --cask alexxbo/tap/sdk-manager-for-android`,
  clears the quarantine mark from the new copy so macOS does not ask for **Open Anyway** again, and opens the new version.
- Installed from the DMG: **Download** opens the release page. The new copy needs **Open Anyway** once more.

## Support

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/O8E62CO6K8)

Donations go toward an Apple Developer account, so the app can be signed and installed without the steps above,
and toward supporting the developer.

## Build from source

```sh
scripts/build-app.sh                 # builds "SDK Manager for Android.app", universal and ad-hoc signed
scripts/make-dmg.sh                  # dist/*.dmg and its .sha256
swift test --skip JourneyTests       # unit tests
```

`VERSION` and `BUILD` environment variables set the app version and build number (default `0.0.0-dev`).
The app icon is built from the SVG layers in `icon/AppIcon.icon` with `actool` from Xcode 26 or later;
with an older Xcode the app gets the generic icon. See [CONTRIBUTING.md](CONTRIBUTING.md) for the test rules,
including the journey tests that use a real emulator in a scratch folder.

## License

[MIT](LICENSE). The files in `Tests/AndroidManagerCoreTests/Fixtures/real-sdk` are Google's SDK package files, kept as
test data under Google's terms. The archives in `Tests/AndroidManagerCoreTests/Fixtures/device-art` are Google's
device frames (see **Device frames** below).

## Credits

The app icon is drawn after the sample icon on Android's
[adaptive icons](https://developer.android.com/develop/ui/compose/system/icon_design_adaptive) page.
The Android robot is reproduced or modified from work created and shared by Google and used according to terms
described in the [Creative Commons 3.0 Attribution License](https://creativecommons.org/licenses/by/3.0/).
Android is a trademark of Google LLC.

### Device frames

The Pixel frames the app downloads are Android Studio's device art, from
[platform/tools/adt/idea](https://android.googlesource.com/platform/tools/adt/idea/+/48a8e307793de4fe65f374f42bb9546def546f82/artwork/resources/device-art-resources),
under the Apache License 2.0 (`Sources/AndroidManager/Resources/DeviceFrames`). Pixel is a trademark of Google LLC.

### Fonts

The app bundles [Roboto](https://github.com/googlefonts/roboto-classic), [Roboto Mono](https://github.com/googlefonts/robotomono)
and [Roboto Flex](https://github.com/TypeNetwork/Roboto-Flex) under the SIL Open Font License 1.1
(`Sources/AndroidManager/Resources/Fonts/OFL.txt`, with each font's copyright line), and a subset of
[Material Symbols](https://github.com/google/material-design-icons) under the Apache License 2.0
(`Sources/AndroidManager/Resources/Fonts/LICENSE-Apache-2.0.txt`).
