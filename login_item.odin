// Role: Launch-at-login registration through SMAppService.
// Wiring: Called at startup from main.odin; uses update_bundle_path from update.odin and ObjC helpers from darwin.odin.

package hw_herdr

import "core:os"

login_item_register :: proc(enabled: bool) {
	if !enabled || !darwin_objc_init() {
		return
	}
	executable, executable_err := os.get_executable_path(context.temp_allocator)
	if executable_err != nil || update_bundle_path(executable) == "" {
		return
	}
	if os.get_env("XPC_SERVICE_NAME", context.temp_allocator) == LAUNCH_AGENT_LABEL {
		return
	}
	service_class := objc_getClass("SMAppService")
	if service_class == nil {
		return
	}
	service := msg_id0(service_class, sel_registerName("mainAppService"))
	if service == nil {
		return
	}
	if !msg_bool_rawptr(service, sel_registerName("registerAndReturnError:"), nil) {
		log_event(app_state.log, "login_item_failed", "\"reason\":\"register\"")
	}
}
