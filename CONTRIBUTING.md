# Contributing

Thanks for helping. Bug reports, ideas and pull requests are welcome. Please follow the
[Code of Conduct](CODE_OF_CONDUCT.md).

## Build

You need macOS 14 or later and Xcode (Xcode 26 or later compiles the app icon; older versions build with the generic
icon). The app drives Google's Android CLI: `brew install --cask android-cli`.

```sh
swift build                  # debug build
scripts/build-app.sh         # universal, ad-hoc signed "SDK Manager for Android.app"
VERSION=0.0.0-dev scripts/make-dmg.sh   # dist/*.dmg and its .sha256
```

`scripts/build-app.sh` reads `VERSION` and `BUILD` (both default to `0.0.0-dev`).

## Test

The gate for every change:

```sh
swift test --skip JourneyTests
```

Unit tests run on real CLI output, `package.xml` and AVD ini files. A test states the intent it protects and fails
on a describable bug.

`JourneyTests` run the real CLI and emulator against a scratch folder and are skipped unless `AM_SCRATCH_ROOT`
points at a folder holding `home/` and `sdk/`. Rules for anything that touches the SDK:

- Never run `android sdk list`, `install` or `update` against your real SDK: they write `.sdk/` and licences into it.
  Use a scratch SDK and a scratch `HOME`.
- The CLI ignores `ANDROID_AVD_HOME` and uses `$HOME/.android/avd`, so a scratch `HOME` redirects it.
  `avdmanager` ignores `$HOME`: set `ANDROID_AVD_HOME` too.
- Never call `android sdk update` without a package: it updates everything.

`AGENTS.md` has the details and a recipe to create a test device.

## Commits and pull requests

- Commit subjects follow [Conventional Commits](https://www.conventionalcommits.org/): `feat:`, `fix:`, `docs:`,
  `test:`, `refactor:`, `chore:`, optionally with a scope.
- Keep a pull request to one change, add a line under *Unreleased* in `CHANGELOG.md` for anything a user notices,
  and say how you checked it.
- UI strings are English. Code comments record decisions, not what the code says.

## Licence and fixtures

Contributions are under the [MIT licence](LICENSE). The files in `Tests/AndroidManagerCoreTests/Fixtures/real-sdk`
are Google's SDK package files, kept as test data under Google's terms, not under this project's licence. The archives in
`Fixtures/device-art` are Google's device frames, under the Apache License 2.0
(`Sources/AndroidManager/Resources/DeviceFrames`).
