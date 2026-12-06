// Role: Minimal AppKit right-click context menu for the status item (Docked Mode, Open Herdr, version, Check for Updates, Quit).
// Wiring: Popped by panel_window.odin on right-click; mirrors hw_activity_monitor/menu.odin while left-click opens the hw_interface panel.

package hw_herdr

import "core:fmt"
import "core:os"
import "core:sys/posix"
import "core:time"
import devlog "devlog:."

LAUNCH_AGENT_LABEL :: "com.halwayland.hw_herdr"

status_menu: Id
status_menu_dock_item: Id

status_menu_show :: proc(button: Id, event: Id) {
	if status_menu == nil {
		status_menu = status_menu_build()
	}
	if status_menu == nil || event == nil {
		return
	}
	if status_menu_dock_item != nil {
		msg_void_i(status_menu_dock_item, sel_registerName("setState:"), panel_docked ? 1 : 0)
	}
	msg_void_id_id_id(
		objc_getClass("NSMenu"),
		sel_registerName("popUpContextMenu:withEvent:forView:"),
		status_menu,
		event,
		button,
	)
}

status_menu_build :: proc() -> Id {
	menu := msg_id0(objc_getClass("NSMenu"), sel_registerName("new"))
	if menu == nil {
		return nil
	}
	msg_void_bool(menu, sel_registerName("setAutoenablesItems:"), false)

	dock_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring("Docked Mode"),
		sel_registerName("toggleDocked:"),
		nsstring(""),
	)
	msg_void_id(dock_item, sel_registerName("setTarget:"), rawptr(panel_window.controller))
	status_menu_dock_item = dock_item

	settings_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring("Open Settings"),
		sel_registerName("openSettings:"),
		nsstring(""),
	)
	msg_void_id(settings_item, sel_registerName("setTarget:"), rawptr(panel_window.controller))

	open_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring("Open Herdr"),
		sel_registerName("openHerdr:"),
		nsstring(""),
	)
	msg_void_id(open_item, sel_registerName("setTarget:"), rawptr(panel_window.controller))

	version_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring(fmt.tprintf("hw_herdr %s", VERSION)),
		nil,
		nsstring(""),
	)
	msg_void_bool(version_item, sel_registerName("setEnabled:"), false)

	update_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring("Check for Updates"),
		sel_registerName("checkForUpdates:"),
		nsstring(""),
	)
	msg_void_id(update_item, sel_registerName("setTarget:"), rawptr(panel_window.controller))

	msg_void_id(
		menu,
		sel_registerName("addItem:"),
		msg_id0(objc_getClass("NSMenuItem"), sel_registerName("separatorItem")),
	)

	quit_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring("Quit hw_herdr"),
		sel_registerName("quitApp:"),
		nsstring(""),
	)
	msg_void_id(quit_item, sel_registerName("setTarget:"), rawptr(panel_window.controller))
	return menu
}

panel_toggle_docked_callback :: proc "c" (self: Id, cmd: Sel, sender: Id) {
	context = devlog.callback_context()
	panel_toggle_docked()
	if panel_docked && !panel_window.visible {
		panel_window_show()
	}
}

panel_open_settings_callback :: proc "c" (self: Id, cmd: Sel, sender: Id) {
	context = devlog.callback_context()
	settings_open()
	if panel_window.visible {
		panel_mark_dirty()
	} else {
		panel_window_show()
	}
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
