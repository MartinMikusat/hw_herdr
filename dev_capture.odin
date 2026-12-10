// Role: Headless ID-based capture pipeline for the hw_interface Dev Live-Edit Inspector.
// Wiring: Driven by --list-ids/--capture flags in main.odin; mirrors hw_activity_monitor/snapshot.odin. Uses deterministic sample data so captures never depend on live sessions.

package hw_herdr

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import MTL "vendor:darwin/Metal"
import "hw_interface:."

DEV_CAPTURE_NOW_SEC :: i64(1_700_000_000)

dev_sample_snapshot :: proc(allocator := context.temp_allocator) -> Herdr_Snapshot {
	now_ms := DEV_CAPTURE_NOW_SEC * 1000
	entries := make([]Herdr_Terminal_Entry, 7, allocator)
	entries[0] = {
		kind = .Agent, session = "default", address = "w1:p1", name = "hw_herdr fix", location = "hw_herdr",
		cwd = "/Users/martin/projects/hw_herdr", app = "Muse", status = "blocked",
		message = "Waiting for approval to run ./build.sh headless",
		fg_name = "muse", fg_command = "muse", shell_pid = 4101, fg_pid = 4102,
		created_ms = now_ms - 3_600_000, status_ms = now_ms - 240_000, turn = 7, cols = 120, rows = 32,
		rss_bytes = 412_000_000, cpu_ns = 9_600_000_000, proc_start_sec = DEV_CAPTURE_NOW_SEC - 3_600, thread_count = 3,
	}
	entries[1] = {
		kind = .Agent, session = "default", address = "w1:p2", name = "release notes", location = "hw_herdr",
		cwd = "/Users/martin/projects/hw_herdr", app = "Muse", status = "idle",
		message = "Done. The headless capture pipeline is ready.",
		fg_name = "muse", fg_command = "muse", shell_pid = 4201, fg_pid = 4202,
		created_ms = now_ms - 7_200_000, status_ms = now_ms - 900_000, turn = 3, cols = 120, rows = 32,
		rss_bytes = 380_000_000, cpu_ns = 4_200_000_000, proc_start_sec = DEV_CAPTURE_NOW_SEC - 7_200, thread_count = 2,
	}
	entries[2] = {
		kind = .Agent, session = "default", address = "w2:p1", name = "vendor bump", location = "odin-libs",
		cwd = "/Users/martin/projects/odin_libraries", app = "Codex", status = "done",
		message = "All tests pass.",
		fg_name = "codex", fg_command = "codex", shell_pid = 4301, fg_pid = 4302,
		created_ms = now_ms - 10_800_000, status_ms = now_ms - 1_800_000, turn = 11, cols = 100, rows = 28,
		rss_bytes = 210_000_000, cpu_ns = 18_000_000_000, proc_start_sec = DEV_CAPTURE_NOW_SEC - 10_800, thread_count = 4,
	}
	entries[3] = {
		kind = .Agent, session = "work", address = "w1:p1", name = "perf pass", location = "hw_interface",
		cwd = "/Users/martin/projects/hw_interface", app = "Claude", status = "working",
		fg_name = "claude", fg_command = "claude", shell_pid = 4401, fg_pid = 4402,
		created_ms = now_ms - 1_800_000, status_ms = now_ms - 65_000, turn = 2, cols = 140, rows = 40,
		rss_bytes = 520_000_000, cpu_ns = 30_000_000_000, proc_start_sec = DEV_CAPTURE_NOW_SEC - 1_800, thread_count = 5,
	}
	entries[4] = {
		kind = .Process, session = "default", address = "w2:p2", name = "build", location = "hw_herdr",
		cwd = "/Users/martin/projects/hw_herdr", fg_name = "hw-odin",
		fg_command = "/opt/homebrew/bin/hw-odin build /Users/martin/projects/hw_herdr -o:none",
		shell_pid = 4501, fg_pid = 4502,
		created_ms = now_ms - 120_000, status_ms = now_ms - 120_000, cols = 120, rows = 32,
		rss_bytes = 96_000_000, cpu_ns = 1_800_000_000, proc_start_sec = DEV_CAPTURE_NOW_SEC - 120, thread_count = 2,
	}
	entries[5] = {
		kind = .Process, session = "work", address = "w1:p2", name = "tests", location = "hw_interface",
		cwd = "/Users/martin/projects/hw_interface", fg_name = "odin",
		fg_command = "odin test ./hw_interface",
		shell_pid = 4601, fg_pid = 4602,
		created_ms = now_ms - 45_000, status_ms = now_ms - 45_000, cols = 140, rows = 40,
		rss_bytes = 64_000_000, cpu_ns = 380_000_000, proc_start_sec = DEV_CAPTURE_NOW_SEC - 45, thread_count = 1,
	}
	entries[6] = {
		kind = .Shell, session = "default", address = "w3:p1", name = "shell", location = "",
		cwd = "/Users/martin/projects/hw_herdr", fg_name = "zsh", fg_command = "zsh",
		shell_pid = 4701, fg_pid = 4701,
		created_ms = now_ms - 86_400_000, status_ms = now_ms - 86_400_000, cols = 120, rows = 32,
		rss_bytes = 12_000_000, cpu_ns = 50_000_000, proc_start_sec = DEV_CAPTURE_NOW_SEC - 86_400, thread_count = 1,
	}
	return {
		sessions_running = 2,
		waiting_count    = 3,
		idle_count       = 1,
		done_count       = 1,
		blocked_count    = 1,
		working_count    = 1,
		total_agents     = 4,
		process_count    = 2,
		shell_count      = 1,
		polled_unix_sec  = DEV_CAPTURE_NOW_SEC,
		entries          = entries,
	}
}

parse_f32_arg :: proc(text: string) -> (f32, bool) {
	v, ok := strconv.parse_f64(text)
	if !ok {
		return 0, false
	}
	return f32(v), true
}

dev_compose_view :: proc(scene: ^hw_interface.Scene, view: string, dark: bool) -> (size: hw_interface.Point, ok: bool) {
	hw_interface.dev_enable_tracking(scene, true)
	snapshot := dev_sample_snapshot()
	m := panel_metrics_for(f32(FONT_SIZE_DEFAULT))
	panel.scroll = hw_interface.scroll_area_init()
	panel.show_shells = true
	delete(panel.selected_key)
	panel.selected_key = ""
	settings.open = false

	switch view {
	case "", "popover":
		size = {m.panel_width, panel_popover_height(snapshot, panel.show_shells, m)}
		panel_compose_scene(scene, size, snapshot, dark, 1.0, DEV_CAPTURE_NOW_SEC, f32(FONT_SIZE_DEFAULT))
	case "expanded":
		panel.selected_key = panel_entry_key(snapshot.entries[0], context.allocator)
		size = {m.panel_width, panel_popover_height(snapshot, panel.show_shells, m)}
		panel_compose_scene(scene, size, snapshot, dark, 1.0, DEV_CAPTURE_NOW_SEC, f32(FONT_SIZE_DEFAULT))
		delete(panel.selected_key)
		panel.selected_key = ""
	case "settings":
		settings.open = true
		settings.draft = config_defaults()
		settings.draft.theme = .Dark if dark else .Light
		settings.theme_motion = {}
		size = {m.panel_width, m.settings_height}
		panel_compose_scene(scene, size, snapshot, dark, 1.0, DEV_CAPTURE_NOW_SEC, f32(FONT_SIZE_DEFAULT))
		settings.open = false
	case:
		fmt.eprintln("[dev-capture] unknown view:", view)
		return {}, false
	}
	if scene.overflow {
		fmt.eprintln("[dev-capture] scene overflowed for view:", view)
		return {}, false
	}
	return size, true
}

@(private="file")
dev_sanitize_filename :: proc(id: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	for i in 0 ..< len(id) {
		ch := id[i]
		if (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == '-' || ch == '_' || ch == '.' {
			strings.write_byte(&b, ch)
		} else {
			strings.write_byte(&b, '_')
		}
	}
	if strings.builder_len(b) == 0 {
		strings.write_string(&b, "full")
	}
	return strings.to_string(b)
}

run_dev_list_ids :: proc(view: string, dark: bool) -> bool {
	scene := new(hw_interface.Scene)
	defer {
		hw_interface.scene_destroy(scene)
		free(scene)
	}
	if _, ok := dev_compose_view(scene, view, dark); !ok {
		return false
	}
	json_text := hw_interface.dev_list_components_json(scene)
	defer delete(json_text)
	fmt.println(json_text)
	return true
}

run_dev_capture :: proc(spec, out_dir, view: string, dark: bool, pad_pt, scale: f32, apply_edits: string = "", dev_overlay_id: string = "") -> bool {
	target_dir := out_dir if out_dir != "" else "/tmp/hw_herdr_capture"
	if err := os.make_directory_all(target_dir); err != nil && err != .Exist {
		fmt.eprintln("[dev-capture] could not create output dir:", target_dir, err)
		return false
	}
	device := MTL.CreateSystemDefaultDevice()
	if device == nil {
		fmt.eprintln("[dev-capture] no Metal device available")
		return false
	}
	queue := device->newCommandQueue()
	if queue == nil {
		fmt.eprintln("[dev-capture] could not create Metal command queue")
		return false
	}
	renderer := new(hw_interface.Renderer)
	defer free(renderer)
	if !hw_interface.renderer_init(renderer, device, .BGRA8Unorm, UI_METALLIB) {
		fmt.eprintln("[dev-capture] renderer_init failed")
		return false
	}
	defer hw_interface.renderer_destroy(renderer)

	scene := new(hw_interface.Scene)
	defer {
		hw_interface.scene_destroy(scene)
		free(scene)
	}
	scene.theme = panel_theme_for(dark, f32(FONT_SIZE_DEFAULT))
	if apply_edits != "" {
		if _, loaded_ok := hw_interface.dev_load_overrides_file(scene, apply_edits); !loaded_ok {
			fmt.eprintln("[dev-capture] failed to load edits file:", apply_edits)
			return false
		}
	}
	if dev_overlay_id != "" {
		hw_interface.dev_set_active(scene, true)
		scene.dev.selected_id = dev_overlay_id
	}
	if _, ok := dev_compose_view(scene, view, dark); !ok {
		return false
	}

	requests := make([dynamic]hw_interface.Dev_Capture_Request, context.temp_allocator)
	if spec == "all" || spec == "full" {
		out_path := fmt.tprintf("%s/%s_%s.png", target_dir, view if view != "" else "popover", "dark" if dark else "light")
		append(&requests, hw_interface.Dev_Capture_Request{target_id = "", out_path = out_path, pad_pt = 0})
	} else {
		for raw_id in strings.split(spec, ",", context.temp_allocator) {
			id := strings.trim_space(raw_id)
			if id == "" {
				continue
			}
			fname := dev_sanitize_filename(id)
			out_path := fmt.tprintf("%s/%s.png", target_dir, fname)
			append(&requests, hw_interface.Dev_Capture_Request{target_id = id, out_path = out_path, pad_pt = pad_pt})
		}
	}
	if len(requests) == 0 {
		fmt.eprintln("[dev-capture] no valid capture targets in:", spec)
		return false
	}
	captured, ok := hw_interface.dev_capture_batch(device, queue, renderer, scene, requests[:], scale)
	if !ok || captured == 0 {
		fmt.eprintln("[dev-capture] capture failed (captured=", captured, "of", len(requests), ")")
		return false
	}
	fmt.printf("[dev-capture] captured %d PNG(s) to %s\n", captured, target_dir)
	return true
}
