// Role: Status item dropdown menu (live status summary, version, Check for Updates, Quit).
// Wiring: Popped by ui.odin on status item click; mirrors hw_activity_monitor/menu.odin.

package hw_herdr

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:time"
import devlog "devlog:."

LAUNCH_AGENT_LABEL :: "com.halwayland.hw_herdr"

status_menu: Id
status_menu_summary_item: Id

status_menu_show :: proc(button: Id, event: Id) {
	if status_menu == nil {
		status_menu = status_menu_build()
	}
	if status_menu == nil || event == nil {
		return
	}
	if status_menu_summary_item != nil {
		msg_void_id(
			status_menu_summary_item,
			sel_registerName("setTitle:"),
			nsstring(status_menu_summary_text(ui_state.snapshot)),
		)
	}
	msg_void_id_id_id(
		objc_getClass("NSMenu"),
		sel_registerName("popUpContextMenu:withEvent:forView:"),
		status_menu,
		event,
		button,
	)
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
	if snapshot.sessions_running > 1 {
		fmt.sbprintf(&b, " · %d sessions", snapshot.sessions_running)
	}
	return strings.to_string(b)
}

status_menu_build :: proc() -> Id {
	menu := msg_id0(objc_getClass("NSMenu"), sel_registerName("new"))
	if menu == nil {
		return nil
	}
	msg_void_bool(menu, sel_registerName("setAutoenablesItems:"), false)

	summary_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring("Checking Herdr…"),
		nil,
		nsstring(""),
	)
	msg_void_bool(summary_item, sel_registerName("setEnabled:"), false)
	status_menu_summary_item = summary_item

	version_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring(fmt.tprintf("hw_herdr %s", VERSION)),
		nil,
		nsstring(""),
	)
	msg_void_bool(version_item, sel_registerName("setEnabled:"), false)

	msg_void_id(
		menu,
		sel_registerName("addItem:"),
		msg_id0(objc_getClass("NSMenuItem"), sel_registerName("separatorItem")),
	)

	update_item := msg_id_id_id(
		menu,
		sel_registerName("addItemWithTitle:action:keyEquivalent:"),
		nsstring("Check for Updates"),
		sel_registerName("checkForUpdates:"),
		nsstring(""),
	)
	msg_void_id(update_item, sel_registerName("setTarget:"), ui_state.controller)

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
	msg_void_id(quit_item, sel_registerName("setTarget:"), ui_state.controller)
	return menu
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
