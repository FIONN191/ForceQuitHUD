# ForceQuitHUD

A floating ball for macOS that opens into a quick force-quit panel. It lives in the menu bar and stays on top of other windows. Click the ball to expand it, pick an app, and quit or force-quit it.

## Install

1. Download `ForceQuitHUD.zip` from the [latest release](https://github.com/FIONN191/ForceQuitHUD/releases/latest).
2. Unzip it and move `ForceQuitHUD.app` to `/Applications`.
3. The app is ad-hoc signed, so macOS blocks it on first launch. Clear the quarantine flag once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/ForceQuitHUD.app
   ```

## Updates

The app checks GitHub Releases shortly after launch and then every 6 hours.

- When a newer version exists, a blue dot appears on the ball and an "更新" button shows in the panel.
- With "自动安装更新" on (the default), the update installs by itself while the ball is collapsed or hidden, then the app restarts in place.
- The menu bar item's right-click menu has "检查更新…" for a manual check.

Before installing, the updater confirms that the download matches the release's SHA-256 digest, that the bundle ID and version are what it expects, and that the code signature is valid.

## Build

Requires macOS 14 and Swift 6.

```bash
swift test
./build.sh          # builds build/ForceQuitHUD.app
```

## Release

```bash
scripts/release.sh 1.2.0 "What changed"
```

The script bumps the version in `Resources/Info.plist`, runs the tests and builds. It then zips the app, tags the commit, pushes, and publishes the zip as a GitHub release. The `gh` CLI must be logged in.
