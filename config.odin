// Role: Configuration defaults and JSON override loader for hw_herdr.
// Wiring: Read at startup by main.odin from ~/Library/Application Support/hw_herdr/config.json.

package hw_herdr

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"

Config :: struct {
	interval_seconds: f64,
	auto_update:      bool,
	launch_at_login:  bool,
}

config_defaults :: proc() -> Config {
	return {
		interval_seconds = 2.0,
		auto_update      = true,
		launch_at_login  = true,
	}
}

config_path :: proc() -> string {
	home, home_err := os.user_home_dir(context.allocator)
	if home_err != nil {
		return ""
	}
	path, join_err := filepath.join({home, "Library/Application Support/hw_herdr/config.json"})
	if join_err != nil {
		return ""
	}
	return path
}

config_load :: proc(config: ^Config, path: string) {
	assert(config != nil, "config required")
	if path == "" {
		return
	}
	data, read_err := os.read_entire_file(path, context.temp_allocator)
	if read_err != nil {
		return
	}
	if unmarshal_err := json.unmarshal(data, config); unmarshal_err != nil {
		fmt.eprintf("hw_herdr: %s is not valid JSON: %v; using defaults\n", path, unmarshal_err)
	}
}

config_validate :: proc(config: ^Config) {
	assert(config != nil, "config required")
	config.interval_seconds = clamp(config.interval_seconds, 0.5, 60.0)
}
