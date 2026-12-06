// Role: Direct Unix-socket client for discovering running Herdr sessions (herdr-core and legacy herdr), collecting live agent/process/shell details and OS process stats.
// Wiring: Called by poller_worker and --once in main.odin; produces owned Herdr_Snapshot values consumed by ui.odin and menu.odin.

package hw_herdr

import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sys/posix"
import "core:time"
import devlog "devlog:."

HERDR_CORE_LIST_REQUEST :: "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"terminal.list\",\"params\":{}}\n"
HERDR_LEGACY_LIST_REQUEST :: "{\"id\":\"hw-herdr\",\"method\":\"agent.list\",\"params\":{}}\n"
HERDR_MAX_RESPONSE_BYTES :: 4 * 1024 * 1024
HERDR_SOCKET_TIMEOUT_SEC :: 1

Herdr_Terminal_Kind :: enum {
	Agent,
	Process,
	Shell,
}

Herdr_Terminal_Entry :: struct {
	kind:           Herdr_Terminal_Kind,
	session:        string,
	address:        string,
	name:           string,
	location:       string,
	title:          string,
	cwd:            string,
	app:            string,
	status:         string,
	message:        string,
	fg_name:        string,
	fg_command:     string,
	shell_pid:      i32,
	fg_pid:         i32,
	created_ms:     i64,
	status_ms:      i64,
	turn:           int,
	cols:           int,
	rows:           int,
	rss_bytes:      u64,
	cpu_ns:         u64,
	proc_start_sec: i64,
	thread_count:   i32,
}

Herdr_Snapshot :: struct {
	sessions_running: int,
	waiting_count:    int, // idle + done + blocked
	idle_count:       int,
	done_count:       int,
	blocked_count:    int,
	working_count:    int,
	unknown_count:    int,
	total_agents:     int,
	process_count:    int,
	shell_count:      int,
	polled_unix_sec:  i64,
	entries:          []Herdr_Terminal_Entry,
	allocator:        mem.Allocator,
}

herdr_snapshot_destroy :: proc(snapshot: ^Herdr_Snapshot) {
	if snapshot == nil || len(snapshot.entries) == 0 {
		if snapshot != nil {
			snapshot.entries = nil
		}
		return
	}
	alloc := snapshot.allocator
	if alloc.procedure == nil {
		snapshot.entries = nil
		return
	}
	for &e in snapshot.entries {
		delete(e.session, alloc)
		delete(e.address, alloc)
		delete(e.name, alloc)
		delete(e.location, alloc)
		delete(e.title, alloc)
		delete(e.cwd, alloc)
		delete(e.app, alloc)
		delete(e.status, alloc)
		delete(e.message, alloc)
		delete(e.fg_name, alloc)
		delete(e.fg_command, alloc)
	}
	delete(snapshot.entries, alloc)
	snapshot.entries = nil
}

// herdr_core_state_dir resolves herdr-core's state directory:
// $XDG_STATE_HOME/herdr-core when set, otherwise ~/.local/state/herdr-core.
herdr_core_state_dir :: proc(allocator := context.temp_allocator) -> string {
	if xdg := os.get_env("XDG_STATE_HOME", allocator); xdg != "" {
		if dir, err := filepath.join({xdg, "herdr-core"}, allocator); err == nil {
			return dir
		}
	}
	home, home_err := os.user_home_dir(allocator)
	if home_err != nil {
		return ""
	}
	dir, join_err := filepath.join({home, ".local/state/herdr-core"}, allocator)
	if join_err != nil {
		return ""
	}
	return dir
}

// herdr_legacy_config_dir resolves legacy herdr's base directory: the parent of
// $HERDR_CONFIG_PATH when set, otherwise ~/.config/herdr.
herdr_legacy_config_dir :: proc(allocator := context.temp_allocator) -> string {
	if env_path := os.get_env("HERDR_CONFIG_PATH", allocator); env_path != "" {
		return filepath.dir(env_path)
	}
	home, home_err := os.user_home_dir(allocator)
	if home_err != nil {
		return ""
	}
	dir, join_err := filepath.join({home, ".config/herdr"}, allocator)
	if join_err != nil {
		return ""
	}
	return dir
}

// herdr_poll_all queries all running herdr-core daemons (~/.local/state/herdr-core/<name>/<name>.sock)
// and any running legacy herdr sessions (~/.config/herdr/herdr.sock and sessions/*/herdr.sock),
// aggregating agent/process/shell counts and sorted terminal details.
// Owned entry strings and slice are allocated with entry_allocator; temporary parsing uses temp_allocator.
herdr_poll_all :: proc(
	entry_allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) -> Herdr_Snapshot {
	snapshot := Herdr_Snapshot{
		polled_unix_sec = time.to_unix_seconds(time.now()),
		allocator       = entry_allocator,
	}
	entries := make([dynamic]Herdr_Terminal_Entry, 0, 16, entry_allocator)

	if core_dir := herdr_core_state_dir(temp_allocator); core_dir != "" {
		if dir_entries, err := os.read_all_directory_by_path(core_dir, temp_allocator); err == nil {
			for entry in dir_entries {
				if entry.type != .Directory {
					continue
				}
				sock_name := fmt.tprintf("%s.sock", entry.name)
				if sock, sock_err := filepath.join({entry.fullpath, sock_name}, temp_allocator); sock_err == nil {
					herdr_poll_core_socket(entry.name, sock, &snapshot, &entries, entry_allocator, temp_allocator)
				}
			}
		}
	}

	if legacy_dir := herdr_legacy_config_dir(temp_allocator); legacy_dir != "" {
		if default_sock, err := filepath.join({legacy_dir, "herdr.sock"}, temp_allocator); err == nil {
			herdr_poll_legacy_socket("default", default_sock, &snapshot, &entries, entry_allocator, temp_allocator)
		}
		if sessions_dir, join_err := filepath.join({legacy_dir, "sessions"}, temp_allocator); join_err == nil {
			if dir_entries, read_err := os.read_all_directory_by_path(sessions_dir, temp_allocator); read_err == nil {
				for entry in dir_entries {
					if entry.type != .Directory {
						continue
					}
					if sock, sock_err := filepath.join({entry.fullpath, "herdr.sock"}, temp_allocator); sock_err == nil {
						herdr_poll_legacy_socket(entry.name, sock, &snapshot, &entries, entry_allocator, temp_allocator)
					}
				}
			}
		}
	}

	slice.sort_by(entries[:], herdr_entry_less)
	snapshot.entries = entries[:]
	return snapshot
}

herdr_status_priority :: proc(status: string) -> int {
	switch status {
	case "blocked":
		return 0
	case "error":
		return 1
	case "done":
		return 2
	case "idle":
		return 3
	case "working":
		return 4
	case:
		return 5
	}
}

herdr_entry_less :: proc(a, b: Herdr_Terminal_Entry) -> bool {
	if a.kind != b.kind {
		return int(a.kind) < int(b.kind)
	}
	if a.kind == .Agent {
		pa := herdr_status_priority(a.status)
		pb := herdr_status_priority(b.status)
		if pa != pb {
			return pa < pb
		}
		if a.status_ms != b.status_ms {
			return a.status_ms > b.status_ms
		}
	}
	if a.location != b.location {
		return a.location < b.location
	}
	return a.address < b.address
}

herdr_poll_core_socket :: proc(
	session_name: string,
	socket_path: string,
	snapshot: ^Herdr_Snapshot,
	entries_out: ^[dynamic]Herdr_Terminal_Entry,
	entry_allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) {
	response, connected := herdr_socket_exchange(socket_path, HERDR_CORE_LIST_REQUEST, temp_allocator)
	if !connected {
		return
	}
	snapshot.sessions_running += 1
	if len(response) == 0 {
		return
	}
	herdr_parse_core_terminals(session_name, response, snapshot, entries_out, entry_allocator, temp_allocator)
}

herdr_poll_legacy_socket :: proc(
	session_name: string,
	socket_path: string,
	snapshot: ^Herdr_Snapshot,
	entries_out: ^[dynamic]Herdr_Terminal_Entry,
	entry_allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) {
	response, connected := herdr_socket_exchange(socket_path, HERDR_LEGACY_LIST_REQUEST, temp_allocator)
	if !connected {
		return
	}
	snapshot.sessions_running += 1
	if len(response) == 0 {
		return
	}
	herdr_parse_legacy_agents(session_name, response, snapshot, entries_out, entry_allocator, temp_allocator)
}

// herdr_socket_exchange connects to a Herdr Unix socket, sends one newline-
// delimited JSON request, and reads the newline-terminated response. Returns
// connected=false when the socket does not exist or no server is listening.
herdr_socket_exchange :: proc(
	socket_path: string,
	request: string,
	allocator := context.temp_allocator,
) -> (response: []byte, connected: bool) {
	addr: posix.sockaddr_un
	addr.sun_family = .UNIX
	if len(socket_path) == 0 || len(socket_path) >= len(addr.sun_path) {
		return nil, false
	}
	copy(addr.sun_path[:], socket_path)

	fd := posix.socket(.UNIX, .STREAM)
	if fd < 0 {
		return nil, false
	}
	defer posix.close(fd)

	timeout := posix.timeval{tv_sec = HERDR_SOCKET_TIMEOUT_SEC, tv_usec = 0}
	_ = posix.setsockopt(fd, posix.SOL_SOCKET, .RCVTIMEO, &timeout, size_of(timeout))
	_ = posix.setsockopt(fd, posix.SOL_SOCKET, .SNDTIMEO, &timeout, size_of(timeout))

	if posix.connect(fd, (^posix.sockaddr)(&addr), size_of(addr)) != .OK {
		return nil, false
	}

	sent := 0
	for sent < len(request) {
		remaining := len(request) - sent
		n := posix.send(fd, raw_data(request[sent:]), uint(remaining), {})
		if n <= 0 {
			devlog.failed(
				devlog.global(),
				{feature = "herdr", operation = "socket_send"},
				{reason = "send_failed", detail = "list"},
			)
			return nil, true
		}
		sent += int(n)
	}

	buf := make([dynamic]byte, 0, 4096, allocator)
	chunk: [4096]byte
	for len(buf) < HERDR_MAX_RESPONSE_BYTES {
		n := posix.recv(fd, &chunk[0], len(chunk), {})
		if n <= 0 {
			break
		}
		slice := chunk[:n]
		newline := -1
		for b, i in slice {
			if b == '\n' {
				newline = i
				break
			}
		}
		if newline >= 0 {
			append(&buf, ..slice[:newline])
			break
		}
		append(&buf, ..slice)
	}
	return buf[:], true
}

herdr_record_status :: proc(snapshot: ^Herdr_Snapshot, status: string) {
	snapshot.total_agents += 1
	switch status {
	case "idle":
		snapshot.idle_count += 1
		snapshot.waiting_count += 1
	case "done":
		snapshot.done_count += 1
		snapshot.waiting_count += 1
	case "blocked":
		snapshot.blocked_count += 1
		snapshot.waiting_count += 1
	case "working":
		snapshot.working_count += 1
	case:
		snapshot.unknown_count += 1
	}
}

json_int :: proc(val: json.Value) -> (i64, bool) {
	switch v in val {
	case json.Integer:
		return i64(v), true
	case json.Float:
		return i64(v), true
	case json.Null, json.Boolean, json.String, json.Array, json.Object:
		return 0, false
	}
	return 0, false
}

json_join_argv :: proc(val: json.Value, allocator := context.temp_allocator) -> string {
	arr, is_arr := val.(json.Array)
	if !is_arr || len(arr) == 0 {
		return ""
	}
	b := strings.builder_make(allocator)
	first := true
	for item in arr {
		s, ok := item.(json.String)
		if !ok || len(s) == 0 {
			continue
		}
		if !first {
			strings.write_byte(&b, ' ')
		}
		strings.write_string(&b, s)
		first = false
	}
	return strings.to_string(b)
}

herdr_parse_core_terminals :: proc(
	session_name: string,
	data: []byte,
	snapshot: ^Herdr_Snapshot,
	entries_out: ^[dynamic]Herdr_Terminal_Entry,
	entry_allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) {
	root, parse_err := json.parse(data, allocator = temp_allocator)
	if parse_err != nil {
		devlog.failed(
			devlog.global(),
			{feature = "herdr", operation = "parse_core_response"},
			{reason = "invalid_json", detail = session_name},
		)
		return
	}
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return
	}
	result_obj, is_res := obj["result"].(json.Object)
	if !is_res {
		return
	}
	terminals, is_arr := result_obj["terminals"].(json.Array)
	if !is_arr {
		return
	}

	for item in terminals {
		term, is_term := item.(json.Object)
		if !is_term {
			continue
		}
		term_state, _ := term["state"].(json.String)
		if term_state != "live" {
			continue
		}

		address, _ := term["address"].(json.String)
		name, _ := term["name"].(json.String)
		title, _ := term["title"].(json.String)
		cwd, _ := term["cwd"].(json.String)
		shell_pid_i64, _ := json_int(term["pid"])
		created_ms, _ := json_int(term["created_ms"])
		status_ms, _ := json_int(term["status_ms"])
		turn_i64, _ := json_int(term["turn"])
		cols_i64, _ := json_int(term["cols"])
		rows_i64, _ := json_int(term["rows"])

		location := ""
		if labels, has_labels := term["labels"].(json.Object); has_labels {
			location, _ = labels["where"].(json.String)
		}

		fg_name := ""
		fg_command := ""
		fg_cwd := ""
		fg_pid := i32(0)
		if fg, has_fg := term["foreground"].(json.Object); has_fg {
			fg_name, _ = fg["name"].(json.String)
			fg_cwd, _ = fg["cwd"].(json.String)
			fg_pid_i64, _ := json_int(fg["pid"])
			fg_pid = i32(fg_pid_i64)
			fg_command = json_join_argv(fg["argv"], temp_allocator)
		}
		if fg_cwd != "" {
			cwd = fg_cwd
		}

		shell_pid := i32(shell_pid_i64)
		kind: Herdr_Terminal_Kind = .Shell
		app := ""
		status := ""
		message := ""

		// Plain shells (e.g. zsh) have status == null; coding agents report an
		// OSC 7501 status object with state in {idle, working, done, blocked, error}.
		if status_obj, has_status := term["status"].(json.Object); has_status {
			s, _ := status_obj["state"].(json.String)
			if s != "" {
				kind = .Agent
				status = s
				app, _ = status_obj["app"].(json.String)
				message, _ = status_obj["msg"].(json.String)
				herdr_record_status(snapshot, status)
			}
		}

		if kind != .Agent {
			if fg_pid > 0 && fg_pid != shell_pid {
				kind = .Process
				snapshot.process_count += 1
			} else {
				kind = .Shell
				snapshot.shell_count += 1
			}
		}

		if entries_out != nil {
			stats: Proc_Stats
			if kind == .Agent || kind == .Process {
				target_pid := fg_pid if fg_pid > 0 else shell_pid
				stats = darwin_proc_stats(target_pid)
			}
			append(entries_out, Herdr_Terminal_Entry{
				kind           = kind,
				session        = strings.clone(session_name, entry_allocator),
				address        = strings.clone(address, entry_allocator),
				name           = strings.clone(name, entry_allocator),
				location       = strings.clone(location, entry_allocator),
				title          = strings.clone(title, entry_allocator),
				cwd            = strings.clone(cwd, entry_allocator),
				app            = strings.clone(app, entry_allocator),
				status         = strings.clone(status, entry_allocator),
				message        = strings.clone(message, entry_allocator),
				fg_name        = strings.clone(fg_name, entry_allocator),
				fg_command     = strings.clone(fg_command, entry_allocator),
				shell_pid      = shell_pid,
				fg_pid         = fg_pid,
				created_ms     = created_ms,
				status_ms      = status_ms,
				turn           = int(turn_i64),
				cols           = int(cols_i64),
				rows           = int(rows_i64),
				rss_bytes      = stats.rss_bytes,
				cpu_ns         = stats.cpu_ns,
				proc_start_sec = stats.start_sec,
				thread_count   = stats.thread_count,
			})
		}
	}
}

herdr_parse_legacy_agents :: proc(
	session_name: string,
	data: []byte,
	snapshot: ^Herdr_Snapshot,
	entries_out: ^[dynamic]Herdr_Terminal_Entry,
	entry_allocator := context.allocator,
	temp_allocator := context.temp_allocator,
) {
	root, parse_err := json.parse(data, allocator = temp_allocator)
	if parse_err != nil {
		devlog.failed(
			devlog.global(),
			{feature = "herdr", operation = "parse_response"},
			{reason = "invalid_json", detail = session_name},
		)
		return
	}
	obj, is_obj := root.(json.Object)
	if !is_obj {
		return
	}
	result_obj, is_res := obj["result"].(json.Object)
	if !is_res {
		return
	}
	agents_arr, is_arr := result_obj["agents"].(json.Array)
	if !is_arr {
		return
	}

	for item in agents_arr {
		agent_obj, is_agent := item.(json.Object)
		if !is_agent {
			continue
		}
		status, _ := agent_obj["agent_status"].(json.String)
		herdr_record_status(snapshot, status)

		if entries_out != nil {
			name, _ := agent_obj["name"].(json.String)
			app, _ := agent_obj["display_agent"].(json.String)
			if app == "" {
				app, _ = agent_obj["agent"].(json.String)
			}
			pane_id, _ := agent_obj["pane_id"].(json.String)
			cwd, _ := agent_obj["cwd"].(json.String)
			append(entries_out, Herdr_Terminal_Entry{
				kind    = .Agent,
				session = strings.clone(session_name, entry_allocator),
				address = strings.clone(pane_id, entry_allocator),
				name    = strings.clone(name, entry_allocator),
				cwd     = strings.clone(cwd, entry_allocator),
				app     = strings.clone(app, entry_allocator),
				status  = strings.clone(status, entry_allocator),
			})
		}
	}
}
