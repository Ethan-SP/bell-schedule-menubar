# Bell Schedule

A lightweight native macOS menu bar app built with SwiftUI. It supports the Northland Preparatory Academy Bell Schedule API and locally entered schedules for users without an API.

## Features

- Menu bar bell icon with current period, local countdown, and progress bar
- High school and middle school selection for the default NPA endpoint
- Configurable compatible JSON API endpoint
- Manual schedule mode with persistent period names and times
- Passing time, before school, and after school states inferred from entered periods
- Automatic GitHub release checks and checksum-verified app replacement
- Native SwiftUI, Foundation, AppKit, and SF Symbols only

## Build

Open `BellSchedule.xcodeproj` in Xcode and build the `BellSchedule` scheme. The project is configured for a Universal Binary with `arm64` and `x86_64` architectures, targeting macOS 13 or later.

For command-line builds with Xcode installed:

```sh
xcodebuild -project BellSchedule.xcodeproj -scheme BellSchedule -configuration Release -destination 'platform=macOS' -derivedDataPath build ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
```

## Manual schedules

Open Settings from the menu bar popover, choose **Manual**, set a schedule name, and add periods with 24-hour `HH:MM` start and end times. Passing periods are inferred from gaps between entered periods. Schedules are stored locally in UserDefaults.

## API format

The default endpoint is `https://tools.npa.school/BellSchedule/api/v1/status`. The app expects an object containing `timestamp`, `date`, `timezone`, and a `schedules` array. Each array item identifies a school and includes its status, schedule metadata, optional current and next periods, seconds remaining, and elapsed percentage. See the [NPA API docs](https://tools.npa.school/BellSchedule/docs).

## Releases and updates

The app checks GitHub Releases once a day at launch and also has a **Check for Updates** button in the popover. Updates are downloaded only from this repository’s HTTPS release assets, checked against GitHub’s SHA-256 asset digest, and installed after the user accepts the update prompt. Automatic replacement requires the app to be in a folder writable by the current user.

To publish a release, push a version tag such as `v1.1.1`. The GitHub Actions workflow builds the Universal app, creates `BellSchedule.app.zip` and `BellSchedule.dmg`, and attaches both files to a GitHub Release. Keep the project’s `MARKETING_VERSION` aligned with the release tag. The repository must be public so users can check releases without GitHub credentials.

The release workflow gives the DMG and mounted volume a bell icon rendered from the native `bell.fill` SF Symbol. It produces unsigned builds because this project does not have an Apple Developer ID signing certificate configured. macOS may require users to approve the app the first time they open it. Automatic updates replace the app only when it is installed in a folder writable by the current user; `~/Applications` is suitable when `/Applications` is protected.
