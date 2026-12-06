# hw_herdr

A minimal macOS menu bar indicator for [Herdr](https://herdr.dev) that shows
the count of idle/waiting coding agents (`idle`, `done`, `blocked`) across all
running Herdr sessions.

Styled to match `hw_activity_monitor` (`Iosevka` 13pt, attributed title with
pinned status-item width). Shows `—` when no Herdr server is running.

## Usage

```sh
./build.sh [debug|release]   # build binary (and release .app bundle)
./dev.sh                     # watcher: rebuild and relaunch on source changes
./uninstall.sh               # unload and remove bundle (config and logs kept)
./build/hw_herdr --once      # poll running Herdr sessions once and print counts
./build/hw_herdr --version
```

## Configuration

Optional override file at `~/Library/Application Support/hw_herdr/config.json`:

```json
{
  "interval_seconds": 2.0,
  "auto_update": true,
  "launch_at_login": true
}
```

## Updates

A signed release installed as `hw_herdr.app` checks GitHub releases at launch
and hourly via `hw_odin_native_update`, verifies the SHA-256 and Developer ID
signature, swaps the bundle in place, and relaunches.

Cutting a release:

```sh
python3 scripts/release_macos.py build <version> --notary-profile delta-support-native
python3 scripts/release_macos.py publish dist.noindex/<version>
```
