# Bell Schedule

A lightweight native macOS menu bar app built with SwiftUI. It supports the Northland Preparatory Academy Bell Schedule API and locally entered schedules for users without an API.

## Install on macOS Catalina or later

The Universal release targets Intel Macs on Catalina 10.15 and Apple Silicon Macs on Big Sur 11 or later. On macOS 10.15 through 12 an AppKit status item hosts the SwiftUI interface. Ventura and later use MenuBarExtra.

[Download BellSchedule.dmg](https://github.com/Ethan-SP/bell-schedule-menubar/releases/latest/download/BellSchedule.dmg). Open it, drag **BellSchedule** onto **Applications**, then eject the disk image. Open BellSchedule from Applications and click the bell in the menu bar. Quit any running copy before replacing it.

### If macOS cannot verify the developer

This release lacks Apple Developer ID signing and notarization. If you downloaded it from the official release above and trust it, you can use [Apple’s Open Anyway option](https://support.apple.com/en-us/102445) or paste this into Terminal after copying the app to Applications.

```sh
xattr -d com.apple.quarantine "/Applications/BellSchedule.app" && open "/Applications/BellSchedule.app"
```

If successful, this removes the download quarantine flag from this app only and skips the usual first-open check. It does not verify the publisher. If macOS reports malware or a damaged app, stop and discard the download.

**If Terminal says “Operation not permitted”**, the command stops before opening the app. Double-click BellSchedule in Applications, dismiss the developer warning, then open **System Settings → Privacy & Security**. Under Security, click **Open Anyway** for BellSchedule and confirm. The button is available for about an hour after you try to open the app.

### Install entirely from Terminal

Paste the whole block for a fresh install. It downloads the latest official Universal ZIP, checks its SHA-256 against GitHub’s release metadata, installs it in Applications and launches it. It stops if an existing copy is present. You need write access to Applications.

```sh
(
  set -eu
  dest=/Applications/BellSchedule.app
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    echo "BellSchedule already exists. Use Check for Updates from the bell menu."
    exit 1
  fi
  temp=$(mktemp -d)
  trap 'rm -r "$temp"' EXIT
  repo=Ethan-SP/bell-schedule-menubar
  curl -fsSL "https://api.github.com/repos/$repo/releases/latest" -o "$temp/release.json"
  field() { /usr/bin/plutil -extract "$1" raw -o - "$temp/release.json"; }
  i=0
  while [ "$(field "assets.$i.name")" != BellSchedule.app.zip ]; do
    i=$((i+1))
    [ "$i" -lt 100 ] || exit 1
  done
  digest=$(field "assets.$i.digest")
  url=$(field "assets.$i.browser_download_url")
  case "$url" in
    https://github.com/Ethan-SP/bell-schedule-menubar/releases/download/*/BellSchedule.app.zip) ;;
    *) exit 1 ;;
  esac
  curl -fsSL --proto '=https' "$url" -o "$temp/app.zip"
  actual=$(shasum -a 256 "$temp/app.zip" | awk '{print $1}')
  [ "$digest" = "sha256:$actual" ] || { echo "Checksum mismatch. Installation stopped."; exit 1; }
  ditto -x -k "$temp/app.zip" "$temp"
  app="$temp/BellSchedule.app"
  [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" = school.npa.BellScheduleMenuBar ]
  mv -n "$app" "$dest"
  [ ! -e "$app" ] && open "$dest"
)
```

## Features

- Menu bar bell icon with current period, local countdown, and progress bar
- High school and middle school selection for the default NPA endpoint
- Configurable compatible JSON API endpoint
- Manual schedule mode with persistent period names and times
- Passing time, before school, and after school states inferred from entered periods
- Automatic GitHub release checks and checksum-verified app replacement
- Native SwiftUI, Foundation, AppKit, and SF Symbols only

## Build

Open `BellSchedule.xcodeproj` in Xcode and build the `BellSchedule` scheme. The project is configured for a Universal Binary with `arm64` and `x86_64` architectures, targeting macOS 12 locally with Xcode 27. Release builds use Xcode 16.4 with MACOSX_DEPLOYMENT_TARGET=10.15 to support older systems.

For command-line builds with Xcode installed:

```sh
xcodebuild -project BellSchedule.xcodeproj -scheme BellSchedule -configuration Release -destination 'platform=macOS' -derivedDataPath build ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
```

## Time format

In Settings, turn **Use 24-hour time** off for times like **1:30 PM** or on for **13:30** (the default), then click Save. This applies to both schedule sources, manual entry, sync times and reminders.

## Five-minute reminders

Open the bell menu, click the gear, turn on **Notify me 5 minutes before class ends**, and click **Save**. Allow notifications when macOS asks. Reminders are off by default. To change a denied permission, open System Settings → Notifications → Bell Schedule.

Keep the app running. It sends one silent banner when a scheduled period has five minutes or less remaining, including if you launch during that window. This works with API and manual schedules. Each scheduled block counts, including lunch if listed as a period. Passing time does not trigger alerts.

## Manual schedules

Open Settings from the menu bar popover, choose **Manual**, set a schedule name, and add periods with start and end times in the selected format. Passing periods are inferred from gaps between entered periods. Schedules are stored locally in UserDefaults.

## API format

The default endpoint is `https://tools.npa.school/BellSchedule/api/v1/status`. The app expects an object containing `timestamp`, `date`, `timezone`, and a `schedules` array. Each array item identifies a school and includes its status, schedule metadata, optional current and next periods, seconds remaining, and elapsed percentage. See the [NPA API docs](https://tools.npa.school/BellSchedule/docs).

## Releases and updates

The app checks GitHub Releases once a day at launch and also has a **Check for Updates** button in the popover. Updates are downloaded only from this repository’s HTTPS release assets, checked against GitHub’s SHA-256 asset digest, and installed after the user accepts the update prompt. Automatic replacement requires the app to be in a folder writable by the current user.

To publish a release, push a version tag such as `v1.1.1`. The GitHub Actions workflow builds the Universal app, creates `BellSchedule.app.zip` and `BellSchedule.dmg`, and attaches both files to a GitHub Release. Keep the project’s `MARKETING_VERSION` aligned with the release tag. The repository must be public so users can check releases without GitHub credentials.

The release workflow gives the mounted volume a bell icon rendered from the native `bell.fill` SF Symbol. It produces ad hoc signed builds because this project does not have an Apple Developer ID signing certificate configured. macOS may require users to approve the app the first time they open it. Automatic updates replace the app only when it is installed in a folder writable by the current user; `~/Applications` is suitable when `/Applications` is protected.
