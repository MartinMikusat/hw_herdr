// Role: Automatic updates from GitHub releases via hw_odin_native_update.
// Wiring: Driven by update_worker (main.odin) and update_check_now (menu.odin); mirrors hw_activity_monitor/update.odin.

package hw_herdr

import "base:intrinsics"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:thread"
import "core:time"
import devlog "devlog:."
import native_update "native_update:."

UPDATE_BUNDLE_ID :: "com.halwayland.hw-herdr"
UPDATE_BUNDLE_NAME :: "hw_herdr.app"
UPDATE_INTERVAL :: time.Hour

update_auto_enabled: bool
update_busy: bool

update_config :: proc() -> native_update.Config {
	return {
		feed_url    = UPDATE_FEED_URL,
		bundle_id   = UPDATE_BUNDLE_ID,
		team_id     = UPDATE_TEAM_ID,
		bundle_name = UPDATE_BUNDLE_NAME,
	}
}

update_bundle_path :: proc(executable_path: string) -> string {
	marker :: "/" + UPDATE_BUNDLE_NAME + "/Contents/MacOS/"
	index := strings.index(executable_path, marker)
	if index < 0 {
		return ""
	}
	return executable_path[:index + len(marker) - len("/Contents/MacOS/")]
}

update_failure :: proc(reason: string) {
	log_event(app_state.log, "update_failed", fmt.tprintf("\"stage\":%s", log_string(reason)))
	devlog.failed(
		devlog.global(),
		{feature = "updater", operation = "check_and_install"},
		{reason = "update_failed", detail = reason},
	)
}

update_check_and_install :: proc() {
	if UPDATE_VERSION == "" || UPDATE_FEED_URL == "" || UPDATE_TEAM_ID == "" {
		return
	}
	if intrinsics.atomic_exchange(&update_busy, true) {
		return
	}
	defer intrinsics.atomic_store(&update_busy, false)
	defer free_all(context.temp_allocator)

	executable, executable_err := os.get_executable_path(context.temp_allocator)
	if executable_err != nil {
		return
	}
	installed := update_bundle_path(executable)
	if installed == "" {
		return
	}

	prepared := native_update.prepare(update_config(), UPDATE_VERSION)
	defer native_update.discard(&prepared)
	switch prepared.status {
	case .Up_To_Date, .Idle, .Checking:
		return
	case .Error:
		update_failure(prepared.error)
		return
	case .Ready:
	}

	version := prepared.manifest.version
	log_event(app_state.log, "update_available", fmt.tprintf(
		"\"version\":%s,\"current\":%s",
		log_string(version),
		log_string(VERSION),
	))
	if message := native_update.apply(update_config(), &prepared, installed); message != "" {
		update_failure(message)
		return
	}
	log_event(app_state.log, "update_installed", fmt.tprintf(
		"\"version\":%s,\"previous\":%s",
		log_string(version),
		log_string(VERSION),
	))
	devlog.succeeded(devlog.global(), {feature = "updater", operation = "apply"})
	update_restart(installed)
}

update_restart :: proc(installed: string) {
	target := fmt.tprintf("gui/%d/%s", int(posix.getuid()), LAUNCH_AGENT_LABEL)
	process, start_err := os.process_start({command = {"/bin/launchctl", "kickstart", "-k", target}})
	kickstarted := false
	if start_err == nil {
		state, wait_err := os.process_wait(process, 10 * time.Second)
		kickstarted = wait_err == nil && state.exited && state.exit_code == 0
	}
	if !kickstarted && installed != "" {
		_, _ = os.process_start({
			command = {"/bin/sh", "-c", "sleep 0.2; /usr/bin/open -n \"$1\"", "relaunch", installed},
		})
	}
	os.exit(0)
}

update_worker :: proc(_: ^thread.Thread) {
	context = devlog.callback_context()
	for {
		if update_auto_enabled {
			update_check_and_install()
		}
		time.sleep(UPDATE_INTERVAL)
	}
}

update_check_thread :: proc(_: ^thread.Thread) {
	context = devlog.callback_context()
	update_check_and_install()
}

update_check_now :: proc() {
	if worker := thread.create(update_check_thread); worker != nil {
		thread.start(worker)
	}
}
