# hw_herdr

Standalone macOS menu bar indicator (package `hw_herdr`) that shows the count
of idle/waiting Herdr agents (`idle`, `done`, `blocked`) in the top bar.

- Build with `./build.sh [debug|release]`. Remove an installed copy with
  `./uninstall.sh`. `./dev.sh` is the development watcher: it boots out any
  installed LaunchAgent, runs one bare debug binary (outside a `.app`, so it
  never self-updates), rebuilds on source changes, and restores the agent on
  exit.
- Polling: `herdr.odin` talks directly over Unix domain sockets to
  `~/.local/state/herdr-core/<name>/<name>.sock` (`herdr-core` / Herdr.app,
  respecting `XDG_STATE_HOME`, JSON-RPC `terminal.list` reading live agents,
  running foreground processes, and idle shells plus macOS `proc_pidinfo`
  RSS/CPU/uptime stats via `darwin.odin`) and legacy `~/.config/herdr/herdr.sock`
  + `~/.config/herdr/sessions/*/herdr.sock` (`agent.list`, respecting
  `HERDR_CONFIG_PATH`), with a 1-second socket timeout. It counts `idle`,
  `done`, and `blocked` as waiting.
- UI: `ui.odin` owns the `NSStatusBar` status item styled identically to
  `hw_activity_monitor` (`Iosevka` 13pt, `STATUS_TITLE_PADDING = 6`, attributed
  title with pinned length). Displays `—` when no Herdr server is running, or
  the integer waiting count when at least one session is active. Left-click
  toggles the `hw_interface` Swiss Grid Metal popover (`panel.odin`,
  `panel_window.odin`, `shaders.odin`), which renders live agents, running
  foreground processes, expandable inline detail drawers, optional idle shells,
  and docked mode following macOS Light/Dark appearance. Right-click opens the
  minimal AppKit `NSMenu` in `menu.odin` (`Docked Mode`, `Open Herdr`, version,
  `Check for Updates`, `Quit hw_herdr`). `--offscreen=PATH [--light|--dark] [--expand]`
  renders the live panel to a 2x Retina PNG for visual verification.
- `login_item.odin` registers the app with `SMAppService` at startup (config key
  `launch_at_login`, default on) only when running inside `hw_herdr.app` and
  not started by launchd (`XPC_SERVICE_NAME`).
- Updates match `hw_activity_monitor`: `update.odin` drives
  `hw_odin_native_update` (`-collection:native_update`), `version.odin` holds
  the compiled-in `HW_UPDATE_VERSION`, `HW_UPDATE_FEED_URL`, and
  `HW_UPDATE_TEAM_ID` (`VERSION` is `dev` without them, and a build without
  them never updates). The worker checks
  `https://github.com/MartinMikusat/hw_herdr/releases/latest/download/update.json`
  at startup and hourly, swaps `hw_herdr.app` in place, and relaunches.
- Release only when the operator asks:
  `python3 scripts/release_macos.py build <version> --notary-profile delta-support-native`,
  then `python3 scripts/release_macos.py publish dist.noindex/<version>` (clean,
  pushed commit). First install:
  `ditto -x -k dist.noindex/<version>/hw_herdr-<version>.zip /Applications`.
- Diagnostics: integrates `hw_odin_devlog` (`-collection:devlog`) and appends
  lifecycle/update events to `~/Library/Logs/hw_herdr.jsonl`.
