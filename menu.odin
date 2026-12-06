// Role: Status item dropdown menu showing live Herdr agents, running foreground processes, idle shells, OS process stats, detail submenus, and copy/open/update/quit actions.
// Wiring: Popped by ui.odin on status item click; consumes Herdr_Snapshot from herdr.odin and ObjC/clipboard helpers from darwin.odin.

package hw_herdr

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sys/posix"
import "core:time"
import "core:unicode/utf8"
import devlog "devlog:."

LAUNCH_AGENT_LABEL :: "com.halwayland.hw_herdr"

status_menu: Id

status_menu_show :: proc(button: Id, event: Id) {
	if status_menu == nil {
		status_menu = msg_id0(objc_getClass("NSMenu"), sel_registerName("new"))
		if status_menu != nil {
			msg_void_bool(status_menu, sel_registerName("setAutoenablesItems:"), false)
		}
	}
	if status_menu == nil || event == nil {
		return
	}
	status_menu_populate(status_menu, ui_state.snapshot)
	msg_void_id_id_id(
		objc_getClass("NSMenu"),
		sel_registerName("popUpContextMenu:withEvent:forView:"),
		status_menu,
		event,
		button,
	)
}

status_menu_populate :: proc(menu: Id, snapshot: Herdr_Snapshot) {
	msg_void0(menu, sel_registerName("removeAllItems"))
	now_sec := time.to_unix_seconds(time.now())

	menu_add_disabled(menu, status_menu_summary_text(snapshot))

	if snapshot.sessions_running > 0 {
		if snapshot.total_agents > 0 {
			menu_add_separator(menu)
			menu_add_disabled(menu, fmt.tprintf("Agents (%d)", snapshot.total_agents))
			for entry in snapshot.entries {
				if entry.kind != .Agent {
					continue
				}
				menu_add_agent_item(menu, entry, now_sec)
			}
		}

		if snapshot.process_count > 0 {
			menu_add_separator(menu)
			menu_add_disabled(menu, fmt.tprintf("Running Processes (%d)", snapshot.process_count))
			for entry in snapshot.entries {
				if entry.kind != .Process {
					continue
				}
				menu_add_process_item(menu, entry, now_sec)
			}
		}

		if snapshot.shell_count > 0 {
			menu_add_separator(menu)
			shells_item := menu_add_action(menu, fmt.tprintf("Idle Shells (%d)", snapshot.shell_count), nil, "")
			shells_sub := menu_new()
			for entry in snapshot.entries {
				if entry.kind != .Shell {
					continue
				}
				menu_add_shell_item(shells_sub, entry, now_sec)
			}
			msg_void_id(shells_item, sel_registerName("setSubmenu:"), shells_sub)
		}
	}

	menu_add_separator(menu)
	if snapshot.sessions_running > 0 {
		_ = menu_add_action(menu, "Open Herdr", sel_registerName("openHerdr:"), "")
	}
	menu_add_disabled(menu, fmt.tprintf("hw_herdr %s", VERSION))
	_ = menu_add_action(menu, "Check for Updates", sel_registerName("checkForUpdates:"), "")
	menu_add_separator(menu)
	_ = menu_add_action(menu, "Quit hw_herdr", sel_registerName("quitApp:"), "")
}

menu_new :: proc() -> Id {
	m := msg_id0(objc_getClass("NSMenu"), sel_registerName("new"))
	if m != nil {
		msg_void_bool(m, sel_registerName("setAutoenablesItems:"), false)
	}
	return m
}

menu_add_separator :: proc(menu: Id) {
	msg_void_id(
		menu,
		sel_registerName("addItem:"),
		msg_id0(objc_getClass("NSMenuItem"), sel_registerName("separatorItem")),
	)
}

menu_add_disabled :: proc(menu: Id, title: string) {
	item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring(title),
		nil,
		nsstring(""),
	)
	if item != nil {
		msg_void_bool(item, sel_registerName("setEnabled:"), false)
	}
}

menu_add_action :: proc(menu: Id, title: string, action: Sel, payload: string) -> Id {
	item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring(title),
		action,
		nsstring(""),
	)
	if item != nil {
		if action != nil {
			msg_void_id(item, sel_registerName("setTarget:"), ui_state.controller)
		}
		if payload != "" {
			msg_void_id(item, sel_registerName("setRepresentedObject:"), nsstring(payload))
		}
	}
	return item
}

menu_add_agent_item :: proc(menu: Id, entry: Herdr_Terminal_Entry, now_sec: i64) {
	loc := entry_location(entry)
	app := entry.app if entry.app != "" else entry.fg_name
	dur := format_elapsed_ms(now_sec, entry.status_ms)
	rss := format_bytes(entry.rss_bytes)

	b1 := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b1, "%s %s", status_glyph(entry.status), loc)
	if app != "" {
		fmt.sbprintf(&b1, " — %s", app)
	}
	fmt.sbprintf(&b1, " · %s", entry.status)
	if dur != "" {
		fmt.sbprintf(&b1, " %s", dur)
	}
	if rss != "" {
		fmt.sbprintf(&b1, " · %s", rss)
	}
	primary := strings.to_string(b1)

	b2 := strings.builder_make(context.temp_allocator)
	if entry.message != "" {
		fmt.sbprintf(&b2, "   %s", truncate_runes(entry.message, 68))
	} else {
		strings.write_string(&b2, "   ")
		first := true
		if entry.cwd != "" {
			strings.write_string(&b2, shorten_home(entry.cwd))
			first = false
		}
		if entry.fg_pid > 0 {
			if !first do strings.write_string(&b2, " · ")
			fmt.sbprintf(&b2, "PID %d", entry.fg_pid)
			first = false
		}
		if entry.turn > 0 {
			if !first do strings.write_string(&b2, " · ")
			fmt.sbprintf(&b2, "turn %d", entry.turn)
		}
	}
	secondary := strings.to_string(b2)

	item := menu_add_action(menu, primary, sel_registerName("openHerdr:"), "")
	if item == nil {
		return
	}
	if attr := darwin_attributed_two_line(primary, secondary); attr != nil {
		msg_void_id(item, sel_registerName("setAttributedTitle:"), attr)
	}
	sub := menu_build_entry_submenu(entry, now_sec)
	if sub != nil {
		msg_void_id(item, sel_registerName("setSubmenu:"), sub)
	}
}

menu_add_process_item :: proc(menu: Id, entry: Herdr_Terminal_Entry, now_sec: i64) {
	loc := entry_location(entry)
	cmd := short_command(entry)
	dur := format_elapsed_sec(now_sec, entry.proc_start_sec)
	rss := format_bytes(entry.rss_bytes)

	b1 := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b1, "▸ %s — %s", loc, cmd)
	if dur != "" {
		fmt.sbprintf(&b1, " · %s", dur)
	}
	if rss != "" {
		fmt.sbprintf(&b1, " · %s", rss)
	}
	primary := strings.to_string(b1)

	b2 := strings.builder_make(context.temp_allocator)
	strings.write_string(&b2, "   ")
	first := true
	if entry.cwd != "" {
		strings.write_string(&b2, shorten_home(entry.cwd))
		first = false
	}
	if entry.fg_pid > 0 {
		if !first do strings.write_string(&b2, " · ")
		fmt.sbprintf(&b2, "PID %d", entry.fg_pid)
		first = false
	}
	if cpu := format_cpu_ns(entry.cpu_ns); cpu != "" {
		if !first do strings.write_string(&b2, " · ")
		fmt.sbprintf(&b2, "CPU %s", cpu)
	}
	secondary := strings.to_string(b2)

	item := menu_add_action(menu, primary, sel_registerName("openHerdr:"), "")
	if item == nil {
		return
	}
	if attr := darwin_attributed_two_line(primary, secondary); attr != nil {
		msg_void_id(item, sel_registerName("setAttributedTitle:"), attr)
	}
	sub := menu_build_entry_submenu(entry, now_sec)
	if sub != nil {
		msg_void_id(item, sel_registerName("setSubmenu:"), sub)
	}
}

menu_add_shell_item :: proc(menu: Id, entry: Herdr_Terminal_Entry, now_sec: i64) {
	loc := entry_location(entry)
	shell := entry.fg_name if entry.fg_name != "" else "shell"
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "%s — %s", loc, shell)
	if entry.cwd != "" {
		fmt.sbprintf(&b, " · %s", shorten_home(entry.cwd))
	}
	if entry.address != "" {
		fmt.sbprintf(&b, " (%s)", entry.address)
	}
	if up := format_elapsed_ms(now_sec, entry.created_ms); up != "" {
		fmt.sbprintf(&b, " · up %s", up)
	}
	if entry.cwd != "" {
		_ = menu_add_action(menu, strings.to_string(b), sel_registerName("copyValue:"), entry.cwd)
	} else {
		menu_add_disabled(menu, strings.to_string(b))
	}
}

menu_build_entry_submenu :: proc(entry: Herdr_Terminal_Entry, now_sec: i64) -> Id {
	sub := menu_new()
	if sub == nil {
		return nil
	}

	if entry.kind == .Agent {
		sb := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&sb, "Status: %s", entry.status)
		if dur := format_elapsed_ms(now_sec, entry.status_ms); dur != "" {
			fmt.sbprintf(&sb, " (%s)", dur)
		}
		if entry.turn > 0 {
			fmt.sbprintf(&sb, " · turn %d", entry.turn)
		}
		menu_add_disabled(sub, strings.to_string(sb))

		if entry.message != "" {
			menu_add_wrapped_lines(sub, "Message: ", entry.message, 64, 4)
		}
	}

	if entry.fg_command != "" {
		menu_add_disabled(sub, fmt.tprintf("Command: %s", truncate_runes(entry.fg_command, 76)))
	}
	if entry.cwd != "" {
		menu_add_disabled(sub, fmt.tprintf("Directory: %s", shorten_home(entry.cwd)))
	}

	lb := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&lb, "Location: %s", entry_location(entry))
	if entry.address != "" || entry.session != "" {
		strings.write_string(&lb, " (")
		if entry.address != "" {
			strings.write_string(&lb, entry.address)
			if entry.session != "" {
				strings.write_string(&lb, " · ")
			}
		}
		if entry.session != "" {
			strings.write_string(&lb, entry.session)
		}
		strings.write_byte(&lb, ')')
	}
	menu_add_disabled(sub, strings.to_string(lb))

	target_pid := entry.fg_pid if entry.fg_pid > 0 else entry.shell_pid
	if target_pid > 0 {
		pb := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&pb, "Process: PID %d", target_pid)
		if entry.fg_name != "" {
			fmt.sbprintf(&pb, " (%s)", entry.fg_name)
		}
		if rss := format_bytes(entry.rss_bytes); rss != "" {
			fmt.sbprintf(&pb, " · %s", rss)
		}
		if up := format_elapsed_sec(now_sec, entry.proc_start_sec); up != "" {
			fmt.sbprintf(&pb, " · up %s", up)
		}
		if cpu := format_cpu_ns(entry.cpu_ns); cpu != "" {
			fmt.sbprintf(&pb, " · CPU %s", cpu)
		}
		if entry.thread_count > 1 {
			fmt.sbprintf(&pb, " · %d thr", entry.thread_count)
		}
		menu_add_disabled(sub, strings.to_string(pb))
	}

	if entry.cols > 0 || entry.created_ms > 0 {
		tb := strings.builder_make(context.temp_allocator)
		strings.write_string(&tb, "Terminal: ")
		first := true
		if entry.cols > 0 && entry.rows > 0 {
			fmt.sbprintf(&tb, "%d×%d", entry.cols, entry.rows)
			first = false
		}
		if up := format_elapsed_ms(now_sec, entry.created_ms); up != "" {
			if !first do strings.write_string(&tb, " · ")
			fmt.sbprintf(&tb, "up %s", up)
		}
		menu_add_disabled(sub, strings.to_string(tb))
	}

	menu_add_separator(sub)
	_ = menu_add_action(sub, "Open Herdr", sel_registerName("openHerdr:"), "")
	if entry.cwd != "" {
		_ = menu_add_action(sub, "Copy Directory", sel_registerName("copyValue:"), entry.cwd)
	}
	if entry.fg_command != "" {
		_ = menu_add_action(sub, "Copy Command", sel_registerName("copyValue:"), entry.fg_command)
	}
	if target_pid > 0 {
		_ = menu_add_action(sub, "Copy PID", sel_registerName("copyValue:"), fmt.tprintf("%d", target_pid))
	}
	return sub
}

menu_add_wrapped_lines :: proc(menu: Id, prefix: string, text: string, width: int, max_lines: int) {
	cleaned := collapse_whitespace(text)
	if cleaned == "" {
		return
	}
	remaining := cleaned
	for line_idx := 0; line_idx < max_lines && len(remaining) > 0; line_idx += 1 {
		line_prefix := prefix if line_idx == 0 else "         "
		if utf8.rune_count_in_string(remaining) <= width {
			menu_add_disabled(menu, fmt.tprintf("%s%s", line_prefix, remaining))
			return
		}
		if line_idx == max_lines - 1 {
			menu_add_disabled(menu, fmt.tprintf("%s%s", line_prefix, truncate_runes(remaining, width)))
			return
		}
		split_byte := 0
		last_space := -1
		count := 0
		for r, idx in remaining {
			if count >= width {
				split_byte = idx
				break
			}
			if r == ' ' {
				last_space = idx
			}
			count += 1
		}
		if split_byte == 0 {
			menu_add_disabled(menu, fmt.tprintf("%s%s", line_prefix, remaining))
			return
		}
		cut := last_space if last_space > split_byte / 2 else split_byte
		menu_add_disabled(menu, fmt.tprintf("%s%s", line_prefix, strings.trim_space(remaining[:cut])))
		remaining = strings.trim_space(remaining[cut:])
	}
}

status_menu_summary_text :: proc(snapshot: Herdr_Snapshot) -> string {
	if snapshot.sessions_running == 0 {
		return "No running Herdr sessions"
	}
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "%d waiting", snapshot.waiting_count)
	if snapshot.waiting_count > 0 {
		strings.write_string(&b, " (")
		first := true
		if snapshot.blocked_count > 0 {
			fmt.sbprintf(&b, "%d blocked", snapshot.blocked_count)
			first = false
		}
		if snapshot.done_count > 0 {
			if !first do strings.write_string(&b, " · ")
			fmt.sbprintf(&b, "%d done", snapshot.done_count)
			first = false
		}
		if snapshot.idle_count > 0 {
			if !first do strings.write_string(&b, " · ")
			fmt.sbprintf(&b, "%d idle", snapshot.idle_count)
		}
		strings.write_byte(&b, ')')
	}
	if snapshot.working_count > 0 {
		fmt.sbprintf(&b, " · %d working", snapshot.working_count)
	}
	if snapshot.process_count > 0 {
		fmt.sbprintf(&b, " · %d proc", snapshot.process_count)
	}
	if snapshot.shell_count > 0 {
		fmt.sbprintf(&b, " · %d shells", snapshot.shell_count)
	}
	if snapshot.sessions_running > 1 {
		fmt.sbprintf(&b, " · %d sessions", snapshot.sessions_running)
	}
	return strings.to_string(b)
}

status_glyph :: proc(status: string) -> string {
	switch status {
	case "blocked":
		return "!"
	case "error":
		return "✕"
	case "done":
		return "✓"
	case "idle":
		return "○"
	case "working":
		return "●"
	case:
		return "·"
	}
}

entry_location :: proc(entry: Herdr_Terminal_Entry) -> string {
	if entry.location != "" {
		return entry.location
	}
	if entry.name != "" {
		return entry.name
	}
	if entry.cwd != "" {
		return filepath.base(entry.cwd)
	}
	if entry.address != "" {
		return entry.address
	}
	return entry.session
}

short_command :: proc(entry: Herdr_Terminal_Entry) -> string {
	cmd := strings.trim_space(entry.fg_command)
	if cmd == "" {
		return entry.fg_name if entry.fg_name != "" else "process"
	}
	// Strip shell wrappers like "/bin/sh <script>" so dev watchers read cleanly.
	for prefix in ([]string{"/bin/sh ", "/bin/bash ", "/bin/zsh ", "sh ", "bash ", "zsh "}) {
		if strings.has_prefix(cmd, prefix) {
			rest := strings.trim_space(cmd[len(prefix):])
			if rest != "" {
				cmd = rest
				break
			}
		}
	}
	if entry.cwd != "" {
		cwd_prefix := strings.concatenate({entry.cwd, "/"}, context.temp_allocator)
		if strings.has_prefix(cmd, cwd_prefix) && len(cmd) > len(cwd_prefix) {
			cmd = cmd[len(cwd_prefix):]
		}
	}
	return truncate_runes(cmd, 42)
}

shorten_home :: proc(path: string) -> string {
	if path == "" {
		return ""
	}
	home, err := os.user_home_dir(context.temp_allocator)
	if err == nil && home != "" && strings.has_prefix(path, home) {
		rest := path[len(home):]
		if rest == "" {
			return "~"
		}
		if rest[0] == '/' {
			return strings.concatenate({"~", rest}, context.temp_allocator)
		}
	}
	return path
}

collapse_whitespace :: proc(text: string) -> string {
	if text == "" {
		return ""
	}
	b := strings.builder_make(context.temp_allocator)
	in_space := false
	for r in text {
		if r == '\n' || r == '\r' || r == '\t' || r == ' ' {
			if !in_space && strings.builder_len(b) > 0 {
				strings.write_byte(&b, ' ')
				in_space = true
			}
		} else {
			strings.write_rune(&b, r)
			in_space = false
		}
	}
	return strings.trim_space(strings.to_string(b))
}

truncate_runes :: proc(text: string, max_runes: int) -> string {
	cleaned := collapse_whitespace(text)
	if max_runes <= 1 || utf8.rune_count_in_string(cleaned) <= max_runes {
		return cleaned
	}
	count := 0
	cut := len(cleaned)
	for _, idx in cleaned {
		if count == max_runes - 1 {
			cut = idx
			break
		}
		count += 1
	}
	return strings.concatenate({cleaned[:cut], "…"}, context.temp_allocator)
}

format_elapsed_ms :: proc(now_sec: i64, start_ms: i64) -> string {
	if start_ms <= 0 {
		return ""
	}
	return format_elapsed_sec(now_sec, start_ms / 1000)
}

format_elapsed_sec :: proc(now_sec: i64, start_sec: i64) -> string {
	if start_sec <= 0 || now_sec <= 0 {
		return ""
	}
	diff := now_sec - start_sec
	if diff < 0 {
		diff = 0
	}
	if diff < 60 {
		return fmt.tprintf("%ds", diff)
	}
	mins := diff / 60
	if mins < 60 {
		return fmt.tprintf("%dm", mins)
	}
	hours := mins / 60
	rem_mins := mins % 60
	if hours < 24 {
		if rem_mins == 0 {
			return fmt.tprintf("%dh", hours)
		}
		return fmt.tprintf("%dh %dm", hours, rem_mins)
	}
	days := hours / 24
	rem_hours := hours % 24
	if rem_hours == 0 {
		return fmt.tprintf("%dd", days)
	}
	return fmt.tprintf("%dd %dh", days, rem_hours)
}

format_bytes :: proc(bytes: u64) -> string {
	if bytes == 0 {
		return ""
	}
	mb := f64(bytes) / (1024.0 * 1024.0)
	if mb >= 1024.0 {
		return fmt.tprintf("%.1f GB", mb / 1024.0)
	}
	if mb >= 10.0 {
		return fmt.tprintf("%.0f MB", mb)
	}
	return fmt.tprintf("%.1f MB", mb)
}

format_cpu_ns :: proc(ns: u64) -> string {
	if ns == 0 {
		return ""
	}
	secs := f64(ns) / 1e9
	if secs < 10.0 {
		return fmt.tprintf("%.1fs", secs)
	}
	total_s := i64(secs)
	if total_s < 60 {
		return fmt.tprintf("%ds", total_s)
	}
	mins := total_s / 60
	rem_s := total_s % 60
	if mins < 60 {
		return fmt.tprintf("%dm %02ds", mins, rem_s)
	}
	hours := mins / 60
	rem_m := mins % 60
	return fmt.tprintf("%dh %02dm", hours, rem_m)
}

menu_copy_value_callback :: proc "c" (self: Id, cmd: Sel, sender: Id) {
	context = devlog.callback_context()
	if sender != nil {
		obj := msg_id0(sender, sel_registerName("representedObject"))
		text := nsstring_to_odin(obj, context.temp_allocator)
		if text != "" {
			darwin_copy_to_clipboard(text)
		}
	}
	free_all(context.temp_allocator)
}

menu_open_herdr_callback :: proc "c" (self: Id, cmd: Sel, sender: Id) {
	context = devlog.callback_context()
	_, _ = os.process_start({command = {"/usr/bin/open", "-a", "Herdr"}})
	free_all(context.temp_allocator)
}

menu_check_updates_callback :: proc "c" (self: Id, cmd: Sel, sender: Id) {
	context = devlog.callback_context()
	update_check_now()
}

menu_quit_callback :: proc "c" (self: Id, cmd: Sel, sender: Id) {
	context = devlog.callback_context()
	app_quit()
}

app_quit :: proc() {
	log_event(app_state.log, "quit", "\"source\":\"status_menu\"")
	devlog.stopped(devlog.global(), {feature = "app", operation = "run"})
	devlog.global_destroy()
	command := fmt.tprintf("launchctl bootout gui/%d/%s", int(posix.getuid()), LAUNCH_AGENT_LABEL)
	process, start_err := os.process_start({command = {"/bin/sh", "-c", command}})
	if start_err == nil {
		_, _ = os.process_wait(process, 5 * time.Second)
	}
	os.exit(0)
}
