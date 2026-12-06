// Role: Direct Unix-socket client for discovering running Herdr sessions and counting idle/waiting agents.
// Wiring: Called by poller_worker and --once in main.odin; produces Herdr_Snapshot values consumed by ui.odin and menu.odin.

package hw_herdr

import "core:encoding/json"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sys/posix"
import devlog "devlog:."

HERDR_AGENT_LIST_REQUEST :: "{\"id\":\"hw-herdr\",\"method\":\"agent.list\",\"params\":{}}\n"
HERDR_MAX_RESPONSE_BYTES :: 4 * 1024 * 1024
HERDR_SOCKET_TIMEOUT_SEC :: 1

Herdr_Snapshot :: struct {
	sessions_running: int,
	waiting_count:    int, // idle + done + blocked
	idle_count:       int,
	done_count:       int,
	blocked_count:    int,
	working_count:    int,
	unknown_count:    int,
	total_agents:     int,
}

Herdr_Agent_Entry :: struct {
	session: string,
	name:    string,
	kind:    string,
	status:  string,
	pane_id: string,
}

// herdr_config_dir resolves Herdr's base directory: the parent of
// $HERDR_CONFIG_PATH when set, otherwise ~/.config/herdr.
herdr_config_dir :: proc(allocator := context.temp_allocator) -> string {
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

// herdr_poll_all queries the default Herdr session and every named session
// under <config_dir>/sessions/*/herdr.sock, aggregating agent status counts.
// When agents_out is non-nil, each discovered agent is appended using allocator.
herdr_poll_all :: proc(
	agents_out: ^[dynamic]Herdr_Agent_Entry = nil,
	allocator := context.temp_allocator,
) -> Herdr_Snapshot {
	snapshot: Herdr_Snapshot
	base_dir := herdr_config_dir(allocator)
	if base_dir == "" {
		return snapshot
	}

	if default_sock, err := filepath.join({base_dir, "herdr.sock"}, allocator); err == nil {
		herdr_poll_socket("default", default_sock, &snapshot, agents_out, allocator)
	}

	sessions_dir, join_err := filepath.join({base_dir, "sessions"}, allocator)
	if join_err != nil {
		return snapshot
	}
	entries, read_err := os.read_all_directory_by_path(sessions_dir, allocator)
	if read_err != nil {
		return snapshot
	}
	for entry in entries {
		if entry.type != .Directory {
			continue
		}
		if sock, sock_err := filepath.join({entry.fullpath, "herdr.sock"}, allocator); sock_err == nil {
			herdr_poll_socket(entry.name, sock, &snapshot, agents_out, allocator)
		}
	}
	return snapshot
}

herdr_poll_socket :: proc(
	session_name: string,
	socket_path: string,
	snapshot: ^Herdr_Snapshot,
	agents_out: ^[dynamic]Herdr_Agent_Entry,
	allocator := context.temp_allocator,
) {
	response, connected := herdr_socket_exchange(socket_path, HERDR_AGENT_LIST_REQUEST, allocator)
	if !connected {
		return
	}
	snapshot.sessions_running += 1
	if len(response) == 0 {
		return
	}
	herdr_parse_agent_list(session_name, response, snapshot, agents_out, allocator)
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
				{reason = "send_failed", detail = "agent.list"},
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

herdr_parse_agent_list :: proc(
	session_name: string,
	data: []byte,
	snapshot: ^Herdr_Snapshot,
	agents_out: ^[dynamic]Herdr_Agent_Entry,
	allocator := context.temp_allocator,
) {
	root, parse_err := json.parse(data, allocator = allocator)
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
	result_val, has_result := obj["result"]
	if !has_result {
		return
	}
	result_obj, is_res_obj := result_val.(json.Object)
	if !is_res_obj {
		return
	}
	agents_val, has_agents := result_obj["agents"]
	if !has_agents {
		return
	}
	agents_arr, is_arr := agents_val.(json.Array)
	if !is_arr {
		return
	}

	for item in agents_arr {
		agent_obj, is_agent := item.(json.Object)
		if !is_agent {
			continue
		}
		status, _ := agent_obj["agent_status"].(json.String)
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

		if agents_out != nil {
			name, _ := agent_obj["name"].(json.String)
			kind, _ := agent_obj["display_agent"].(json.String)
			if kind == "" {
				kind, _ = agent_obj["agent"].(json.String)
			}
			pane_id, _ := agent_obj["pane_id"].(json.String)
			append(agents_out, Herdr_Agent_Entry{
				session = strings.clone(session_name, allocator),
				name    = strings.clone(name, allocator),
				kind    = strings.clone(kind, allocator),
				status  = strings.clone(status, allocator),
				pane_id = strings.clone(pane_id, allocator),
			})
		}
	}
}
