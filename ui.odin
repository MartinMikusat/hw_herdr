// Role: macOS menu bar status item styled identically to hw_activity_monitor (Iosevka 13pt, pinned width).
// Wiring: Initialized and run by main.odin; receives Herdr_Snapshot updates from poller_worker via GCD main queue; opens menu.odin on click.

package hw_herdr

import "core:fmt"
import devlog "devlog:."

NSVARIABLE_STATUS_ITEM_LENGTH :: -1.0
// Match hw_activity_monitor's exact status bar typography and padding.
STATUS_FONT_NAME :: "Iosevka"
STATUS_FONT_SIZE :: 13.0
STATUS_TITLE_PADDING :: f64(6)

NSEVENT_MASK_LEFT_MOUSE_UP :: u64(1 << 2)
NSEVENT_MASK_RIGHT_MOUSE_UP :: u64(1 << 4)

Ui_State :: struct {
	app:        Id,
	status_item: Id,
	button:     Id,
	controller: Id,
	snapshot:   Herdr_Snapshot,
}

ui_state: Ui_State
ui_snapshot_applied: bool

ui_register_controller :: proc() -> Id {
	cls := objc_getClass("HwHerdrController")
	if cls == nil {
		super := objc_getClass("NSObject")
		cls = objc_allocateClassPair(super, "HwHerdrController", 0)
		if cls == nil {
			return nil
		}
		_ = class_addMethod(cls, sel_registerName("statusClicked:"), rawptr(ui_status_clicked_callback), "v@:@")
		_ = class_addMethod(cls, sel_registerName("checkForUpdates:"), rawptr(menu_check_updates_callback), "v@:@")
		_ = class_addMethod(cls, sel_registerName("quitApp:"), rawptr(menu_quit_callback), "v@:@")
		_ = class_addMethod(cls, sel_registerName("copyValue:"), rawptr(menu_copy_value_callback), "v@:@")
		_ = class_addMethod(cls, sel_registerName("openHerdr:"), rawptr(menu_open_herdr_callback), "v@:@")
		objc_registerClassPair(cls)
	}
	return msg_id0(cls, sel_registerName("new"))
}

ui_status_clicked_callback :: proc "c" (self: Id, cmd: Sel, sender: Id) {
	context = devlog.callback_context()
	event := msg_id0(ui_state.app, sel_registerName("currentEvent"))
	status_menu_show(ui_state.button, event)
	free_all(context.temp_allocator)
}

ui_start :: proc() -> bool {
	if !darwin_objc_init() {
		return false
	}
	app := msg_id0(objc_getClass("NSApplication"), sel_registerName("sharedApplication"))
	if app == nil {
		return false
	}
	ui_state.app = app
	msg_void_i(app, sel_registerName("setActivationPolicy:"), NSACCESSORY_ACTIVATION_POLICY)

	controller := ui_register_controller()
	if controller == nil {
		return false
	}
	ui_state.controller = controller

	status_bar := msg_id0(objc_getClass("NSStatusBar"), sel_registerName("systemStatusBar"))
	status_item := msg_id_f64(status_bar, sel_registerName("statusItemWithLength:"), NSVARIABLE_STATUS_ITEM_LENGTH)
	if status_item == nil {
		return false
	}
	ui_state.status_item = status_item
	button := msg_id0(status_item, sel_registerName("button"))
	if button == nil {
		return false
	}
	ui_state.button = button
	ui_set_status_title("—")

	msg_void_id(button, sel_registerName("setTarget:"), controller)
	msg_void_sel(button, sel_registerName("setAction:"), sel_registerName("statusClicked:"))
	msg_void_u(
		button,
		sel_registerName("sendActionOn:"),
		NSEVENT_MASK_LEFT_MOUSE_UP | NSEVENT_MASK_RIGHT_MOUSE_UP,
	)
	return true
}

ui_run :: proc() {
	if ui_state.app != nil {
		msg_void0(ui_state.app, sel_registerName("run"))
	}
}

ui_status_font :: proc() -> Id {
	font := msg_id_id_f64(
		objc_getClass("NSFont"),
		sel_registerName("fontWithName:size:"),
		nsstring(STATUS_FONT_NAME),
		STATUS_FONT_SIZE,
	)
	if font == nil {
		font = msg_id_f64_f64(
			objc_getClass("NSFont"),
			sel_registerName("monospacedSystemFontOfSize:weight:"),
			0,
			0,
		)
	}
	if font == nil {
		font = msg_id_f64(objc_getClass("NSFont"), sel_registerName("menuBarFontOfSize:"), 0)
	}
	return font
}

ui_set_status_title :: proc(text: string) {
	item := ui_state.status_item
	button := ui_state.button
	if item == nil || button == nil {
		return
	}
	font := ui_status_font()
	attribute_name := nsfont_attribute_name()
	attributes: Id
	if font != nil && attribute_name != nil {
		attributes = msg_id_id2(
			objc_getClass("NSDictionary"),
			sel_registerName("dictionaryWithObject:forKey:"),
			font,
			attribute_name,
		)
	}
	attributed: Id
	if attributes != nil {
		allocated := msg_id0(objc_getClass("NSAttributedString"), sel_registerName("alloc"))
		attributed = msg_id_id2(
			allocated,
			sel_registerName("initWithString:attributes:"),
			nsstring(text),
			attributes,
		)
	}
	if attributed != nil {
		msg_void_id(button, sel_registerName("setAttributedTitle:"), attributed)
		size := msg_size_0(attributed, sel_registerName("size"))
		msg_void_f64(item, sel_registerName("setLength:"), f64(size.width) + STATUS_TITLE_PADDING)
		return
	}
	msg_void_id(button, sel_registerName("setTitle:"), nsstring(text))
	msg_void_f64(item, sel_registerName("setLength:"), NSVARIABLE_STATUS_ITEM_LENGTH)
}

ui_post_snapshot :: proc(snapshot: Herdr_Snapshot) {
	if ui_state.app == nil {
		s := snapshot
		herdr_snapshot_destroy(&s)
		return
	}
	boxed := new(Herdr_Snapshot, context.allocator)
	boxed^ = snapshot
	dispatch_async_f(&_dispatch_main_q, boxed, ui_apply_snapshot_c)
}

ui_apply_snapshot_c :: proc "c" (raw_snapshot: rawptr) {
	context = devlog.callback_context()
	boxed := (^Herdr_Snapshot)(raw_snapshot)
	defer free(boxed)
	ui_apply_snapshot(boxed^)
}

ui_apply_snapshot :: proc(snapshot: Herdr_Snapshot) {
	herdr_snapshot_destroy(&ui_state.snapshot)
	ui_state.snapshot = snapshot
	if snapshot.sessions_running == 0 {
		ui_set_status_title("—")
	} else {
		ui_set_status_title(fmt.tprintf("%d", snapshot.waiting_count))
	}
	if !ui_snapshot_applied {
		ui_snapshot_applied = true
		log_event(app_state.log, "ui_ready", fmt.tprintf(
			"\"sessions\":%d,\"waiting\":%d,\"total\":%d",
			snapshot.sessions_running,
			snapshot.waiting_count,
			snapshot.total_agents,
		))
	}
	free_all(context.temp_allocator)
}
