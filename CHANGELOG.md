# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project follows
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.3.0] - 2026-12-24

### Added

- **New device** offers Google's current phones, tablets and foldables, Pixel models among them, in tabs with each
  screen's size and resolution, and lets you pick the system image. It opens on Pixel 10; desktop profiles stay, on
  their own tab.
- A new Pixel gets its frame. When the SDK has none in `skins`, the app downloads it from Google's repository
  (`android.googlesource.com`) and checks each file first. If the download fails, the device is created without a frame
  and the app says so.
- The menu bar menu offers a new version of the app (**Update SDK Manager to …**) and opens the update dialog, also when
  the window is closed. The dot on the menu bar icon covers it too.

### Fixed

- Closing the window while the update dialog is open no longer stops the hourly check for a new version.
- Check for a newer Android CLI once an hour while the app runs in the menu bar, not only at launch, so the out-of-date
  notice appears without a restart. The notice also goes away after you update the CLI in a terminal.
- Holding Return in **New device** no longer accepts the SDK licenses in the dialog that opens next. The main button of
  every confirmation, such as **Delete device**, now takes a press of its own.
- Holding Return no longer closes the message of a run that ends while the key is down, such as the reason an install
  failed. **Close** now takes a press of its own.

## [1.2.0] - 2026-12-23

### Added

- List the phones adb sees on the Devices tab, with their connection state.
- Mirror a phone, or a running emulator from its More menu, in Google's device hub window (needs Android CLI 1.1).
- Drop APK files on a phone or a running emulator to install them, after a confirmation.
- Show a notice when the Android CLI that runs is out of date, including a copy in `~/.android/bin` that stays behind the
  Homebrew install, with a button that runs `android update`.
- Show the text of each SDK license you have not accepted before an install or update. This includes the licenses of
  packages already in the SDK, which the Android CLI accepts in the same run.
- **New device** checks what the Android CLI will download for the profile. If a license is not accepted yet, the app
  lists the packages with their sizes and shows the license before anything is downloaded.
- Offer to install the platforms, build-tools and NDKs that your projects name and the SDK lacks.
- A menu bar icon lists your devices with Start, Cold boot, Start headless (needs Android CLI 1.1) and Stop, and marks
  SDK updates found in the last loaded package list. Closing the window now leaves the app running; quit it with ⌘Q or
  from the menu bar. The app has one window.

### Changed

- Check for a new app version once an hour instead of once a day, at launch and while the app runs in the menu bar, so
  the **Update** item appears sooner after a release and without a restart.

### Fixed

- **New device** fills in the name of the chosen profile and keeps it in step with the profile until you type a name.
  The field opened empty, so **Create** stayed off until you typed one.
- A device keeps its name and system image on the Devices tab after the emulator rewrites its `config.ini` with spaces
  around `=`. It showed the folder name and "Image not installed" before.

## [1.1.0] - 2026-12-22

### Added

- **New device** on the Devices tab: pick a profile from the Android CLI, name the device and create it. The CLI picks
  and downloads the system image when it is not installed.
- **Copy…** in a device's More menu clones a stopped device under a new name.
- The Disk tab marks system images that no device uses, lists the `~/.android` caches and each Gradle version with its
  size, and moves caches and Gradle versions that no project names to the Trash after a confirmation. **Check projects**
  now also reads `gradle-wrapper.properties`.

### Fixed

- SDK Platforms groups with the same API number, such as Android API 37.2 and 37.2-ext25, keep the same order on every
  launch: the base platform first, then its extensions in numeric order.

## [1.0.0] - 2026-12-19

### Added

- A one-time request to star the project on GitHub, shown in the corner after the third successful operation, and a Star on GitHub link at the bottom of the navigation rail.
- The app version at the bottom of the navigation rail. Once a day the app checks the GitHub releases and shows an
  **Update** item when a newer version exists. With a Homebrew install, **Update and restart** upgrades the cask,
  clears the quarantine mark and reopens the app; with a DMG install, **Download** opens the release page.

### Changed

- The navigation rail lists Platforms, Devices, Tools, Disk and Sites, so Devices sits second and Sites last.

## [1.0.0-alpha.2] - 2026-12-18

### Added

- Install with Homebrew: `brew install --cask alexxbo/tap/sdk-manager-for-android`. The release workflow updates the cask.

### Changed

- New Material Design 3 look with a purple scheme that follows the macOS light or dark appearance: a navigation rail
  (Sites included), grouped SDK lists with system images, device cards with a More menu (cold boot, delete snapshot,
  always cold boot, wipe data and delete are available only on a stopped device) and in-window dialogs.

## [1.0.0-alpha.1] - 2026-12-18

### Added

- First public release: SDK Platforms and SDK Tools, update channels, devices (start, cold boot, stop, delete,
  delete Quick Boot snapshot, wipe data) and a Disk tab.
- A DMG release for Apple silicon and Intel Macs, ad-hoc signed, with a SHA-256 checksum.
- MIT licence, contributing guide, code of conduct and security policy.

### Changed

- The app is now called SDK Manager for Android, with bundle id `io.github.alexxbo.sdk-manager-for-android`.
