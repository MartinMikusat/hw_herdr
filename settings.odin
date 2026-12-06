// Role: In-panel Settings modal state (theme selector and font size controls with live preview and JSON persistence).
// Wiring: Rendered by panel.odin; receives activations from panel.odin, key events from panel_window.odin, and Open Settings from menu.odin.

package hw_herdr

import "core:fmt"
import "core:math"
import AK "vendor:darwin/AppKit"
import "hw_interface:."

SETTINGS_KEY_RETURN :: u16(36)
SETTINGS_KEY_ESCAPE :: u16(53)

Settings :: struct {
	open:             bool,
	draft:            Config,
	original:         Config,
	theme_motion:     hw_interface.Segment_Motion,
	message:          string,
	message_is_error: bool,
}

settings: Settings

settings_open :: proc() {
	settings.draft = app_state.config
	settings.original = app_state.config
	settings.theme_motion = {}
	settings.message = ""
	settings.message_is_error = false
	settings.open = true
	panel_settings_resized()
}

settings_close :: proc() {
	if !settings.open {
		return
	}
	settings.open = false
	panel_content_changed()
}

settings_save :: proc() {
	config := settings.draft
	config_validate(&config)
	path := config_path()
	if path == "" || !config_save(config, path) {
		settings.message = "Could not write the config file."
		settings.message_is_error = true
		panel_mark_dirty()
		return
	}
	app_state.config = config
	log_event(app_state.log, "settings_saved", fmt.tprintf(
		"\"theme\":\"%v\",\"font_size\":%.0f",
		config.theme,
		config.font_size,
	))
	settings_close()
}

settings_step_font_size :: proc(delta: f64) {
	current := settings.draft.font_size
	if current <= 0 {
		current = FONT_SIZE_DEFAULT
	}
	next := math.round(current + delta)
	settings.draft.font_size = clamp(next, FONT_SIZE_MIN, FONT_SIZE_MAX)
	panel_settings_resized()
}

settings_reset_font_size :: proc() {
	settings.draft.font_size = FONT_SIZE_DEFAULT
	panel_settings_resized()
}

settings_key :: proc(event: ^AK.Event) -> bool {
	if !settings.open {
		return false
	}
	key := event->keyCode()
	switch key {
	case SETTINGS_KEY_ESCAPE:
		settings_close()
		return true
	case SETTINGS_KEY_RETURN:
		settings_save()
		return true
	}
	return false
}

settings_activate :: proc(id: hw_interface.Id) -> bool {
	if !settings.open {
		return false
	}
	#partial switch Panel_Control_Id(u64(id)) {
	case .Settings_Theme_System:
		settings.draft.theme = .System
		panel_mark_dirty()
		return true
	case .Settings_Theme_Light:
		settings.draft.theme = .Light
		panel_mark_dirty()
		return true
	case .Settings_Theme_Dark:
		settings.draft.theme = .Dark
		panel_mark_dirty()
		return true
	case .Settings_Font_Down:
		settings_step_font_size(-FONT_SIZE_STEP)
		return true
	case .Settings_Font_Reset:
		settings_reset_font_size()
		return true
	case .Settings_Font_Up:
		settings_step_font_size(FONT_SIZE_STEP)
		return true
	case .Settings_Save:
		settings_save()
		return true
	case .Settings_Cancel:
		settings_close()
		return true
	}
	return false
}
