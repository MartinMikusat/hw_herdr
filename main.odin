// Role: Entry point, CLI flag handling, devlog setup, and polling loop for hw_herdr.
// Wiring: Coordinates config.odin, log.odin, herdr.odin, ui.odin, menu.odin, login_item.odin, and update.odin.

package hw_herdr

import "core:fmt"
import "core:os"
import "core:strings"
import "core:thread"
import "core:time"
import devlog "devlog:."

App_State :: struct {
	config: Config,
	log:    Log,
}

app_state: App_State

main :: proc() {
	devlog_cfg := devlog.DEFAULT_CONFIG
	devlog_cfg.profile = devlog.profile_from_env()
	if dir := devlog.default_directory("hw_herdr", "app", context.temp_allocator); dir != "" {
		if devlog.global_start(dir, devlog_cfg) {
			context.assertion_failure_proc = devlog.fatal_hook()
			defer devlog.global_destroy()
		}
	}

	once := false
	offscreen_path := ""
	offscreen_dark := true
	offscreen_expand := false
	offscreen_settings := false
	config_path_override := ""
	list_ids := false
	capture_spec := ""
	capture_out := ""
	capture_view := "popover"
	capture_theme := "dark"
	capture_pad: f32 = 8
	capture_scale: f32 = 2
	capture_apply_edits := ""
	capture_dev_overlay := ""
	for argument in os.args[1:] {
		switch {
		case argument == "--once":
			once = true
		case argument == "--version":
			fmt.printf("hw_herdr %s\n", VERSION)
			return
		case argument == "--list-ids":
			list_ids = true
		case strings.has_prefix(argument, "--capture="):
			capture_spec = argument[len("--capture="):]
		case strings.has_prefix(argument, "--out="):
			capture_out = argument[len("--out="):]
		case strings.has_prefix(argument, "--capture-out="):
			capture_out = argument[len("--capture-out="):]
		case strings.has_prefix(argument, "--view="):
			capture_view = argument[len("--view="):]
		case strings.has_prefix(argument, "--theme="):
			capture_theme = argument[len("--theme="):]
		case strings.has_prefix(argument, "--pad="):
			if v, ok := parse_f32_arg(argument[len("--pad="):]); ok {
				capture_pad = v
			}
		case strings.has_prefix(argument, "--scale="):
			if v, ok := parse_f32_arg(argument[len("--scale="):]); ok {
				capture_scale = v
			}
		case strings.has_prefix(argument, "--apply-edits="):
			capture_apply_edits = argument[len("--apply-edits="):]
		case strings.has_prefix(argument, "--dev-overlay="):
			capture_dev_overlay = argument[len("--dev-overlay="):]
		case strings.has_prefix(argument, "--offscreen="):
			offscreen_path = argument[len("--offscreen="):]
		case argument == "--light":
			offscreen_dark = false
		case argument == "--dark":
			offscreen_dark = true
		case argument == "--expand":
			offscreen_expand = true
		case argument == "--settings":
			offscreen_settings = true
		case strings.has_prefix(argument, "--config="):
			config_path_override = argument[len("--config="):]
		case:
			fmt.eprintln("usage: hw_herdr [--once] [--version] [--config=PATH] [--offscreen=PATH [--light|--dark] [--expand] [--settings]] [--list-ids] [--capture=all|ID,...] [--out=DIR] [--view=popover|expanded|settings] [--theme=light|dark] [--pad=PT] [--scale=N] [--apply-edits=FILE] [--dev-overlay=ID]")
			os.exit(2)
		}
	}

	if list_ids {
		if !run_dev_list_ids(capture_view, capture_theme == "dark") {
			os.exit(1)
		}
		return
	}

	if capture_spec != "" {
		if !run_dev_capture(capture_spec, capture_out, capture_view, capture_theme == "dark", capture_pad, capture_scale, capture_apply_edits, capture_dev_overlay) {
			os.exit(1)
		}
		return
	}

	config := config_defaults()
	path := config_path_override
	if path == "" {
		path = config_path()
	}
	config_load(&config, path)
	config_validate(&config)
	app_state.config = config

	if offscreen_path != "" {
		if !panel_render_offscreen_png(offscreen_path, offscreen_dark, offscreen_expand, offscreen_settings) {
			os.exit(1)
		}
		return
	}
	if once {
		run_once()
		return
	}
	run_app(config)
}

run_once :: proc() {
	devlog.started(devlog.global(), {feature = "cli", operation = "once"})
	snapshot := herdr_poll_all(context.temp_allocator, context.temp_allocator)
	now_sec := snapshot.polled_unix_sec
	if snapshot.sessions_running == 0 {
		fmt.println("No running Herdr sessions")
	} else {
		fmt.printf(
			"%d waiting (%d blocked, %d done, %d idle), %d working, %d process(es), %d idle shell(s) across %d session(s)\n",
			snapshot.waiting_count,
			snapshot.blocked_count,
			snapshot.done_count,
			snapshot.idle_count,
			snapshot.working_count,
			snapshot.process_count,
			snapshot.shell_count,
			snapshot.sessions_running,
		)
		for entry in snapshot.entries {
			loc := entry_location(entry)
			switch entry.kind {
			case .Agent:
				app := entry.app if entry.app != "" else entry.fg_name
				dur := format_elapsed_ms(now_sec, entry.status_ms)
				rss := format_bytes(entry.rss_bytes)
				fmt.printf("  [agent] %s %s — %s · %s", status_glyph(entry.status), loc, app, entry.status)
				if dur != "" do fmt.printf(" %s", dur)
				if rss != "" do fmt.printf(" · %s", rss)
				if entry.fg_pid > 0 do fmt.printf(" · PID %d", entry.fg_pid)
				if entry.turn > 0 do fmt.printf(" · turn %d", entry.turn)
				fmt.println()
				if entry.message != "" {
					fmt.printf("          %s\n", truncate_runes(entry.message, 100))
				}
			case .Process:
				cmd := short_command(entry)
				dur := format_elapsed_sec(now_sec, entry.proc_start_sec)
				rss := format_bytes(entry.rss_bytes)
				fmt.printf("  [proc ] ▸ %s — %s", loc, cmd)
				if dur != "" do fmt.printf(" · %s", dur)
				if rss != "" do fmt.printf(" · %s", rss)
				if entry.fg_pid > 0 do fmt.printf(" · PID %d", entry.fg_pid)
				fmt.println()
			case .Shell:
				fmt.printf("  [shell] %s — %s (%s)\n", loc, entry.fg_name, shorten_home(entry.cwd))
			}
		}
	}
	devlog.succeeded(devlog.global(), {feature = "cli", operation = "once"})
	free_all(context.temp_allocator)
}

run_app :: proc(config: Config) {
	app_state.config = config
	app_state.log = log_open()
	update_auto_enabled = config.auto_update
	login_item_register(config.launch_at_login)

	log_event(app_state.log, "started", fmt.tprintf(
		"\"pid\":%d,\"interval_seconds\":%.1f,\"version\":%s",
		os.get_pid(),
		config.interval_seconds,
		log_string(VERSION),
	))
	devlog.started(devlog.global(), {feature = "app", operation = "run"})

	if !ui_start() {
		log_event(app_state.log, "ui_unavailable", "\"fallback\":\"headless\"")
		devlog.failed(
			devlog.global(),
			{feature = "ui", operation = "start"},
			{reason = "ui_unavailable"},
		)
		if update_auto_enabled {
			if worker := thread.create(update_worker); worker != nil {
				thread.start(worker)
			}
		}
		run_headless()
		return
	}
	if worker := thread.create(poller_worker); worker != nil {
		thread.start(worker)
	}
	if update_auto_enabled {
		if worker := thread.create(update_worker); worker != nil {
			thread.start(worker)
		}
	}
	ui_run()
}

poller_worker :: proc(_: ^thread.Thread) {
	context = devlog.callback_context()
	for {
		snapshot := herdr_poll_all(context.allocator, context.temp_allocator)
		ui_post_snapshot(snapshot)
		free_all(context.temp_allocator)
		time.sleep(time.Duration(app_state.config.interval_seconds * f64(time.Second)))
	}
}

run_headless :: proc() {
	for {
		snapshot := herdr_poll_all(context.temp_allocator, context.temp_allocator)
		_ = snapshot
		free_all(context.temp_allocator)
		time.sleep(time.Duration(app_state.config.interval_seconds * f64(time.Second)))
	}
}
