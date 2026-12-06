// Role: Configuration defaults, validation, and JSON load/save for hw_herdr (poll interval, theme, font size, update/login flags).
// Wiring: Loaded at startup by main.odin from ~/Library/Application Support/hw_herdr/config.json; edited and saved by settings.odin.

package hw_herdr

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"

FONT_SIZE_DEFAULT :: f64(10)
FONT_SIZE_MIN :: f64(8)
FONT_SIZE_MAX :: f64(18)
FONT_SIZE_STEP :: f64(1)

Theme :: enum {
	System,
	Light,
	Dark,
}

CONFIG_JSON_OPTIONS :: json.Marshal_Options{
	pretty         = true,
	use_enum_names = true,
}

Config :: struct {
	interval_seconds: f64,
	auto_update:      bool,
	launch_at_login:  bool,
	theme:            Theme,
	font_size:        f64,
}

config_defaults :: proc() -> Config {
	return {
		interval_seconds = 2.0,
		auto_update      = true,
		launch_at_login  = true,
		theme            = .System,
		font_size        = FONT_SIZE_DEFAULT,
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
	if config.font_size <= 0 {
		config.font_size = FONT_SIZE_DEFAULT
	}
	config.font_size = clamp(config.font_size, FONT_SIZE_MIN, FONT_SIZE_MAX)
}

config_save :: proc(config: Config, path: string) -> bool {
	if path == "" {
		return false
	}
	dir := filepath.dir(path)
	if dir != "" && !os.exists(dir) {
		if mk_err := os.make_directory_all(dir); mk_err != nil {
			return false
		}
	}
	validated := config
	config_validate(&validated)
	data, err := json.marshal(validated, CONFIG_JSON_OPTIONS, context.temp_allocator)
	if err != nil {
		return false
	}
	return os.write_entire_file(path, data) == nil
}
