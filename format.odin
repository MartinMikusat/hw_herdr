// Role: Pure deterministic formatting helpers for Herdr snapshots, durations, memory/CPU stats, paths, and clipboard diagnostics.
// Wiring: Used by panel.odin (Swiss Grid rows and Copy button) and main.odin (--once CLI output).

package hw_herdr

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:unicode/utf8"

snapshot_summary_text :: proc(snapshot: Herdr_Snapshot) -> string {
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
	if snapshot.sessions_running > 1 {
		fmt.sbprintf(&b, " · %d sessions", snapshot.sessions_running)
	}
	return strings.to_string(b)
}

snapshot_diagnostics_text :: proc(snapshot: Herdr_Snapshot, now_sec: i64) -> string {
	if snapshot.sessions_running == 0 {
		return "No running Herdr sessions\n"
	}
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "%s\n", snapshot_summary_text(snapshot))
	for entry in snapshot.entries {
		loc := entry_location(entry)
		switch entry.kind {
		case .Agent:
			app := entry.app if entry.app != "" else entry.fg_name
			dur := format_elapsed_ms(now_sec, entry.status_ms)
			rss := format_bytes(entry.rss_bytes)
			cpu := format_cpu_ns(entry.cpu_ns)
			fmt.sbprintf(&b, "[%s] %s — %s", strings.to_upper(entry.status, context.temp_allocator), loc, app)
			if dur != "" do fmt.sbprintf(&b, " · %s", dur)
			if rss != "" do fmt.sbprintf(&b, " · %s", rss)
			if cpu != "" do fmt.sbprintf(&b, " · CPU %s", cpu)
			if entry.fg_pid > 0 do fmt.sbprintf(&b, " · PID %d", entry.fg_pid)
			if entry.turn > 0 do fmt.sbprintf(&b, " · turn %d", entry.turn)
			strings.write_byte(&b, '\n')
			if entry.message != "" {
				fmt.sbprintf(&b, "  %s\n", collapse_whitespace(entry.message))
			}
		case .Process:
			cmd := short_command(entry)
			dur := format_elapsed_sec(now_sec, entry.proc_start_sec)
			rss := format_bytes(entry.rss_bytes)
			cpu := format_cpu_ns(entry.cpu_ns)
			fmt.sbprintf(&b, "[PROC] %s — %s", loc, cmd)
			if dur != "" do fmt.sbprintf(&b, " · %s", dur)
			if rss != "" do fmt.sbprintf(&b, " · %s", rss)
			if cpu != "" do fmt.sbprintf(&b, " · CPU %s", cpu)
			if entry.fg_pid > 0 do fmt.sbprintf(&b, " · PID %d", entry.fg_pid)
			strings.write_byte(&b, '\n')
		case .Shell:
			fmt.sbprintf(&b, "[SHELL] %s — %s (%s)\n", loc, entry.fg_name, shorten_home(entry.cwd))
		}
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
	return truncate_runes(cmd, 48)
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
