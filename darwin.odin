// Role: Minimal Objective-C runtime and GCD dispatch glue for the menu bar UI and login item.
// Wiring: Used by ui.odin, menu.odin, and login_item.odin; mirrors hw_activity_monitor/darwin.odin.

package hw_herdr

import "core:dynlib"
import "core:strings"

Id :: rawptr
Sel :: rawptr

NSACCESSORY_ACTIVATION_POLICY :: 1

foreign import dispatch "system:System"
foreign dispatch {
	dispatch_async_f :: proc(queue: rawptr, ctx: rawptr, work: proc "c" (rawptr)) ---
	_dispatch_main_q: Dispatch_Queue_Storage
}

Dispatch_Queue_Storage :: struct {
	_opaque: u8,
}

Size :: struct {
	width, height: f64,
}

foreign import objc "system:objc"
foreign objc {
	objc_getClass          :: proc "c" (name: cstring) -> Id ---
	sel_registerName       :: proc "c" (name: cstring) -> Sel ---
	objc_allocateClassPair :: proc "c" (superclass: Id, name: cstring, extra: uint) -> Id ---
	objc_registerClassPair :: proc "c" (cls: Id) ---
	class_addMethod        :: proc "c" (cls: Id, name: Sel, imp: rawptr, types: cstring) -> bool ---
}

objc_send_address: rawptr

darwin_objc_init :: proc() -> bool {
	if objc_send_address != nil {
		return true
	}
	handle, loaded := dynlib.load_library("/usr/lib/libobjc.A.dylib")
	if !loaded {
		return false
	}
	objc_send_address, loaded = dynlib.symbol_address(handle, "objc_msgSend")
	return loaded
}

msg_id0 :: proc(receiver: Id, selector: Sel) -> Id {
	send := cast(proc "c" (Id, Sel) -> Id)objc_send_address
	return send(receiver, selector)
}

msg_void0 :: proc(receiver: Id, selector: Sel) {
	send := cast(proc "c" (Id, Sel))objc_send_address
	send(receiver, selector)
}

msg_void_id :: proc(receiver: Id, selector: Sel, argument: Id) {
	send := cast(proc "c" (Id, Sel, Id))objc_send_address
	send(receiver, selector, argument)
}

msg_id_id2 :: proc(receiver: Id, selector: Sel, a, b: Id) -> Id {
	send := cast(proc "c" (Id, Sel, Id, Id) -> Id)objc_send_address
	return send(receiver, selector, a, b)
}

msg_id_id_id :: proc(receiver: Id, selector: Sel, a, b, c: Id) -> Id {
	send := cast(proc "c" (Id, Sel, Id, Id, Id) -> Id)objc_send_address
	return send(receiver, selector, a, b, c)
}

msg_void_id_id_id :: proc(receiver: Id, selector: Sel, a, b, c: Id) {
	send := cast(proc "c" (Id, Sel, Id, Id, Id))objc_send_address
	send(receiver, selector, a, b, c)
}

msg_void_u :: proc(receiver: Id, selector: Sel, value: u64) {
	send := cast(proc "c" (Id, Sel, u64))objc_send_address
	send(receiver, selector, value)
}

msg_id_f64 :: proc(receiver: Id, selector: Sel, value: f64) -> Id {
	send := cast(proc "c" (Id, Sel, f64) -> Id)objc_send_address
	return send(receiver, selector, value)
}

msg_id_id_f64 :: proc(receiver: Id, selector: Sel, first: Id, second: f64) -> Id {
	send := cast(proc "c" (Id, Sel, Id, f64) -> Id)objc_send_address
	return send(receiver, selector, first, second)
}

msg_id_f64_f64 :: proc(receiver: Id, selector: Sel, first, second: f64) -> Id {
	send := cast(proc "c" (Id, Sel, f64, f64) -> Id)objc_send_address
	return send(receiver, selector, first, second)
}

msg_size_0 :: proc(receiver: Id, selector: Sel) -> Size {
	send := cast(proc "c" (Id, Sel) -> Size)objc_send_address
	return send(receiver, selector)
}

msg_void_i :: proc(receiver: Id, selector: Sel, value: int) {
	send := cast(proc "c" (Id, Sel, int))objc_send_address
	send(receiver, selector, value)
}

msg_void_sel :: proc(receiver: Id, selector: Sel, value: Sel) {
	send := cast(proc "c" (Id, Sel, Sel))objc_send_address
	send(receiver, selector, value)
}

msg_void_bool :: proc(receiver: Id, selector: Sel, value: bool) {
	send := cast(proc "c" (Id, Sel, bool))objc_send_address
	send(receiver, selector, value)
}

msg_void_f64 :: proc(receiver: Id, selector: Sel, value: f64) {
	send := cast(proc "c" (Id, Sel, f64))objc_send_address
	send(receiver, selector, value)
}

msg_bool_rawptr :: proc(receiver: Id, selector: Sel, argument: rawptr) -> bool {
	send := cast(proc "c" (Id, Sel, rawptr) -> bool)objc_send_address
	return send(receiver, selector, argument)
}

NSFontAttributeName_symbol: ^Id

nsfont_attribute_name :: proc() -> Id {
	if NSFontAttributeName_symbol == nil {
		handle, loaded := dynlib.load_library("/System/Library/Frameworks/AppKit.framework/AppKit")
		if !loaded {
			return nil
		}
		address, found := dynlib.symbol_address(handle, "NSFontAttributeName")
		if !found {
			return nil
		}
		NSFontAttributeName_symbol = (^Id)(address)
	}
	return NSFontAttributeName_symbol^
}

nsstring :: proc(value: string) -> Id {
	if len(value) == 0 {
		return msg_id0(objc_getClass("NSString"), sel_registerName("string"))
	}
	c_value := strings.clone_to_cstring(value, context.temp_allocator)
	send := cast(proc "c" (Id, Sel, cstring) -> Id)objc_send_address
	return send(objc_getClass("NSString"), sel_registerName("stringWithUTF8String:"), c_value)
}
