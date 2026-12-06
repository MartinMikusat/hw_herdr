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
	dispatch_async_f   :: proc(queue: rawptr, ctx: rawptr, work: proc "c" (rawptr)) ---
	_dispatch_main_q: Dispatch_Queue_Storage
	proc_pidinfo       :: proc "c" (pid: i32, flavor: i32, arg: u64, buffer: rawptr, buffersize: i32) -> i32 ---
	mach_timebase_info :: proc "c" (info: ^Mach_Timebase_Info) -> i32 ---
}

PROC_PIDTBSDINFO :: 3
PROC_PIDTASKINFO :: 4

Mach_Timebase_Info :: struct {
	numer: u32,
	denom: u32,
}

// Verified against macOS <sys/proc_info.h> on arm64 (sizeof = 96).
Proc_Task_Info :: struct {
	pti_virtual_size:      u64,
	pti_resident_size:     u64,
	pti_total_user:        u64,
	pti_total_system:      u64,
	pti_threads_user:      u64,
	pti_threads_system:    u64,
	pti_policy:            i32,
	pti_faults:            i32,
	pti_pageins:           i32,
	pti_cow_faults:        i32,
	pti_messages_sent:     i32,
	pti_messages_received: i32,
	pti_syscalls_mach:     i32,
	pti_syscalls_unix:     i32,
	pti_csw:               i32,
	pti_threadnum:         i32,
	pti_numrunning:        i32,
	pti_priority:          i32,
}
#assert(size_of(Proc_Task_Info) == 96)
#assert(offset_of(Proc_Task_Info, pti_resident_size) == 8)
#assert(offset_of(Proc_Task_Info, pti_total_user) == 16)
#assert(offset_of(Proc_Task_Info, pti_total_system) == 24)
#assert(offset_of(Proc_Task_Info, pti_threadnum) == 84)

// Verified against macOS <sys/proc_info.h> on arm64 (sizeof = 136).
Proc_Bsd_Info :: struct {
	_pad0:           [16]u8,
	pbi_ppid:        u32,
	_pad1:           [100]u8,
	pbi_start_tvsec: u64,
	pbi_start_tvusec: u64,
}
#assert(size_of(Proc_Bsd_Info) == 136)
#assert(offset_of(Proc_Bsd_Info, pbi_ppid) == 16)
#assert(offset_of(Proc_Bsd_Info, pbi_start_tvsec) == 120)

Proc_Stats :: struct {
	rss_bytes:    u64,
	cpu_ns:       u64,
	start_sec:    i64,
	thread_count: i32,
	valid:        bool,
}

darwin_timebase: Mach_Timebase_Info

darwin_proc_stats :: proc(pid: i32) -> Proc_Stats {
	stats: Proc_Stats
	if pid <= 0 {
		return stats
	}
	if darwin_timebase.denom == 0 {
		_ = mach_timebase_info(&darwin_timebase)
		if darwin_timebase.denom == 0 {
			darwin_timebase = {numer = 1, denom = 1}
		}
	}
	ti: Proc_Task_Info
	if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, size_of(ti)) == size_of(ti) {
		stats.rss_bytes = ti.pti_resident_size
		ticks := ti.pti_total_user + ti.pti_total_system
		stats.cpu_ns = u64((u128(ticks) * u128(darwin_timebase.numer)) / u128(darwin_timebase.denom))
		stats.thread_count = ti.pti_threadnum
		stats.valid = true
	}
	bi: Proc_Bsd_Info
	if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bi, size_of(bi)) == size_of(bi) {
		stats.start_sec = i64(bi.pbi_start_tvsec)
		stats.valid = true
	}
	return stats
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
NSForegroundColorAttributeName_symbol: ^Id
NSPasteboardTypeString_symbol: ^Id
appkit_handle: dynlib.Library

darwin_appkit_symbol :: proc(name: string) -> ^Id {
	if appkit_handle == nil {
		loaded: bool
		appkit_handle, loaded = dynlib.load_library("/System/Library/Frameworks/AppKit.framework/AppKit")
		if !loaded {
			return nil
		}
	}
	address, found := dynlib.symbol_address(appkit_handle, name)
	if !found {
		return nil
	}
	return (^Id)(address)
}

nsfont_attribute_name :: proc() -> Id {
	if NSFontAttributeName_symbol == nil {
		NSFontAttributeName_symbol = darwin_appkit_symbol("NSFontAttributeName")
	}
	if NSFontAttributeName_symbol == nil {
		return nil
	}
	return NSFontAttributeName_symbol^
}

nsforeground_color_attribute_name :: proc() -> Id {
	if NSForegroundColorAttributeName_symbol == nil {
		NSForegroundColorAttributeName_symbol = darwin_appkit_symbol("NSForegroundColorAttributeName")
	}
	if NSForegroundColorAttributeName_symbol == nil {
		return nil
	}
	return NSForegroundColorAttributeName_symbol^
}

nspasteboard_type_string :: proc() -> Id {
	if NSPasteboardTypeString_symbol == nil {
		NSPasteboardTypeString_symbol = darwin_appkit_symbol("NSPasteboardTypeString")
	}
	if NSPasteboardTypeString_symbol == nil {
		return nil
	}
	return NSPasteboardTypeString_symbol^
}

msg_id_id :: proc(receiver: Id, selector: Sel, a: Id) -> Id {
	send := cast(proc "c" (Id, Sel, Id) -> Id)objc_send_address
	return send(receiver, selector, a)
}

msg_bool_id2 :: proc(receiver: Id, selector: Sel, a, b: Id) -> bool {
	send := cast(proc "c" (Id, Sel, Id, Id) -> bool)objc_send_address
	return send(receiver, selector, a, b)
}

msg_cstring0 :: proc(receiver: Id, selector: Sel) -> cstring {
	send := cast(proc "c" (Id, Sel) -> cstring)objc_send_address
	return send(receiver, selector)
}

nsstring :: proc(value: string) -> Id {
	if len(value) == 0 {
		return msg_id0(objc_getClass("NSString"), sel_registerName("string"))
	}
	c_value := strings.clone_to_cstring(value, context.temp_allocator)
	send := cast(proc "c" (Id, Sel, cstring) -> Id)objc_send_address
	return send(objc_getClass("NSString"), sel_registerName("stringWithUTF8String:"), c_value)
}

nsstring_to_odin :: proc(ns_str: Id, allocator := context.temp_allocator) -> string {
	if ns_str == nil {
		return ""
	}
	c_str := msg_cstring0(ns_str, sel_registerName("UTF8String"))
	if c_str == nil {
		return ""
	}
	return strings.clone_from_cstring(c_str, allocator)
}

darwin_copy_to_clipboard :: proc(text: string) {
	if len(text) == 0 {
		return
	}
	pb := msg_id0(objc_getClass("NSPasteboard"), sel_registerName("generalPasteboard"))
	if pb == nil {
		return
	}
	_ = msg_id0(pb, sel_registerName("clearContents"))
	pb_type := nspasteboard_type_string()
	if pb_type == nil {
		pb_type = nsstring("public.utf8-plain-text")
	}
	_ = msg_bool_id2(pb, sel_registerName("setString:forType:"), nsstring(text), pb_type)
}

// darwin_attributed_two_line builds an NSMutableAttributedString for an NSMenuItem:
// primary line in native 13pt menu font (adapts to highlight/theme automatically),
// optional secondary line in 11pt menu font with secondaryLabelColor.
darwin_attributed_two_line :: proc(primary: string, secondary: string) -> Id {
	font_key := nsfont_attribute_name()
	color_key := nsforeground_color_attribute_name()
	if font_key == nil {
		return nil
	}
	primary_font := msg_id_f64(objc_getClass("NSFont"), sel_registerName("menuFontOfSize:"), 13.0)
	if primary_font == nil {
		return nil
	}
	primary_attrs := msg_id_id2(
		objc_getClass("NSDictionary"),
		sel_registerName("dictionaryWithObject:forKey:"),
		primary_font,
		font_key,
	)
	mut_alloc := msg_id0(objc_getClass("NSMutableAttributedString"), sel_registerName("alloc"))
	result := msg_id_id2(
		mut_alloc,
		sel_registerName("initWithString:attributes:"),
		nsstring(primary),
		primary_attrs,
	)
	if result == nil || len(secondary) == 0 {
		return result
	}

	secondary_font := msg_id_f64(objc_getClass("NSFont"), sel_registerName("menuFontOfSize:"), 11.0)
	secondary_color := msg_id0(objc_getClass("NSColor"), sel_registerName("secondaryLabelColor"))
	secondary_attrs := msg_id0(objc_getClass("NSMutableDictionary"), sel_registerName("dictionary"))
	if secondary_attrs != nil {
		if secondary_font != nil {
			msg_void_id_id_id_or_2 :: proc(dict, val, key: Id) {
				send := cast(proc "c" (Id, Sel, Id, Id))objc_send_address
				send(dict, sel_registerName("setObject:forKey:"), val, key)
			}
			msg_void_id_id_id_or_2(secondary_attrs, secondary_font, font_key)
			if color_key != nil && secondary_color != nil {
				msg_void_id_id_id_or_2(secondary_attrs, secondary_color, color_key)
			}
		}
	}

	line2_text := strings.concatenate({"\n", secondary}, context.temp_allocator)
	line2_alloc := msg_id0(objc_getClass("NSAttributedString"), sel_registerName("alloc"))
	line2 := msg_id_id2(
		line2_alloc,
		sel_registerName("initWithString:attributes:"),
		nsstring(line2_text),
		secondary_attrs,
	)
	if line2 != nil {
		msg_void_id(result, sel_registerName("appendAttributedString:"), line2)
	}
	return result
}
