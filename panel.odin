// Role: Swiss Grid hw_interface panel surface for hw_herdr (header bar, column labels, scrollable agent/process/shell rows, inline detail drawer, and offscreen PNG renderer).
// Wiring: Mirrors hw_activity_monitor/panel.odin; driven by panel_window.odin and ui.odin, consumes Herdr_Snapshot from herdr.odin and format.odin.

package hw_herdr

import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:time"
import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"
import MTL "vendor:darwin/Metal"
import QC "vendor:darwin/QuartzCore"
import stbi "vendor:stb/image"
import devlog "devlog:."
import "hw_interface:."

PANEL_WIDTH :: f32(680)
PANEL_MIN_HEIGHT :: f32(170)
PANEL_MAX_HEIGHT :: f32(560)
PANEL_FONT_SIZE :: f32(10)

Panel_Metrics :: struct {
	font_size:       f32,
	font_header:     f32,
	font_label:      f32,
	font_sub:        f32,
	font_settings:   f32,
	unit:            f32,
	panel_width:     f32,
	min_height:      f32,
	max_height:      f32,
	header_height:   f32,
	labels_height:   f32,
	section_h:       f32,
	row_single_h:    f32,
	row_double_h:    f32,
	detail_line_h:   f32,
	detail_btn_h:    f32,
	row_gap:         f32,
	pad_x:           f32,
	pad_y:           f32,
	btn_h:           f32,
	state_w:         f32,
	time_w:          f32,
	mem_w:           f32,
	cpu_w:           f32,
	pid_w:           f32,
	settings_pad_x:  f32,
	settings_seg_w:  f32,
	settings_seg_h:  f32,
	settings_btn_h:  f32,
	settings_height: f32,
}

panel_metrics_for :: proc(font_size: f32) -> Panel_Metrics {
	fs := clamp(font_size, f32(FONT_SIZE_MIN), f32(FONT_SIZE_MAX))
	u := fs / f32(FONT_SIZE_DEFAULT)
	header_h := math.round(36 * u)
	seg_h := math.round(28 * u)
	btn_h := math.round(26 * u)
	row_sp := math.round(10 * u)
	sec_sp := math.round(16 * u)
	pad_v := math.round(12 * u)
	settings_h := header_h + pad_v + seg_h + row_sp + btn_h + sec_sp + btn_h + pad_v + max(2, math.round(3 * u))

	return {
		font_size       = fs,
		font_header     = max(9, math.round(fs * 1.15)),
		font_label      = max(8, math.round(fs * 0.90)),
		font_sub        = max(8.5, math.round(fs * 0.95 * 2) / 2),
		font_settings   = max(9, math.round(fs * 1.10)),
		unit            = u,
		panel_width     = math.round(PANEL_WIDTH * u),
		min_height      = math.round(PANEL_MIN_HEIGHT * u),
		max_height      = math.round(PANEL_MAX_HEIGHT * u),
		header_height   = header_h,
		labels_height   = math.round(20 * u),
		section_h       = math.round(20 * u),
		row_single_h    = math.round(22 * u),
		row_double_h    = math.round(30 * u),
		detail_line_h   = math.round(15 * u),
		detail_btn_h    = math.round(22 * u),
		row_gap         = max(5, math.round(8 * u)),
		pad_x           = max(6, math.round(8 * u)),
		pad_y           = max(4, math.round(6 * u)),
		btn_h           = math.round(24 * u),
		state_w         = math.round(66 * u),
		time_w          = math.round(52 * u),
		mem_w           = math.round(54 * u),
		cpu_w           = math.round(52 * u),
		pid_w           = math.round(48 * u),
		settings_pad_x  = math.round(14 * u),
		settings_seg_w  = math.round(210 * u),
		settings_seg_h  = seg_h,
		settings_btn_h  = btn_h,
		settings_height = settings_h,
	}
}

panel_font_size :: proc() -> f32 {
	raw := app_state.config.font_size
	if settings.open {
		raw = settings.draft.font_size
	}
	if raw <= 0 {
		return f32(FONT_SIZE_DEFAULT)
	}
	return f32(clamp(raw, FONT_SIZE_MIN, FONT_SIZE_MAX))
}

panel_metrics :: proc() -> Panel_Metrics {
	return panel_metrics_for(panel_font_size())
}

Panel_Control_Id :: enum u64 {
	None = 0,
	Open_Herdr,
	Copy_All,
	Dock,
	Settings,
	Toggle_Shells,
	List_Viewport,
	List_Scroll_H,
	List_Scroll_V,
	Detail_Open_Herdr,
	Detail_Copy_Dir,
	Detail_Copy_Cmd,
	Detail_Copy_Pid,
	Settings_Theme_Group,
	Settings_Theme_System,
	Settings_Theme_Light,
	Settings_Theme_Dark,
	Settings_Font_Down,
	Settings_Font_Reset,
	Settings_Font_Up,
	Settings_Cancel,
	Settings_Save,
	Row_Base = 1000,
}

LIST_SCROLL_IDS :: hw_interface.Scroll_Area_Ids{
	viewport   = hw_interface.Id(Panel_Control_Id.List_Viewport),
	horizontal = hw_interface.Id(Panel_Control_Id.List_Scroll_H),
	vertical   = hw_interface.Id(Panel_Control_Id.List_Scroll_V),
}

Panel_Columns :: struct {
	state: hw_interface.Rect,
	name:  hw_interface.Rect,
	time:  hw_interface.Rect,
	mem:   hw_interface.Rect,
	cpu:   hw_interface.Rect,
	pid:   hw_interface.Rect,
}

Panel :: struct {
	window:         ^AK.Panel,
	view:           ^AK.View,
	layer:          ^QC.MetalLayer,
	device:         ^MTL.Device,
	queue:          ^MTL.CommandQueue,
	scene:          hw_interface.Scene,
	renderer:       hw_interface.Renderer,
	scroll:         hw_interface.Scroll_Area,
	width:          f32,
	height:         f32,
	header_bar:     hw_interface.Rect,
	show_shells:    bool,
	selected_key:   string, // "<session>:<address>" of expanded row
	draw_dirty:     bool,
	drawing:        bool,
	draw_scheduled: bool,
}

panel: Panel

panel_entry_key :: proc(entry: Herdr_Terminal_Entry, allocator := context.temp_allocator) -> string {
	return fmt.aprintf("%s:%s", entry.session, entry.address, allocator = allocator)
}

panel_is_selected :: proc(entry: Herdr_Terminal_Entry) -> bool {
	if panel.selected_key == "" {
		return false
	}
	return panel.selected_key == panel_entry_key(entry, context.temp_allocator)
}

panel_toggle_selected :: proc(entry: Herdr_Terminal_Entry) {
	key := panel_entry_key(entry, context.temp_allocator)
	if panel.selected_key == key {
		delete(panel.selected_key)
		panel.selected_key = ""
	} else {
		delete(panel.selected_key)
		panel.selected_key = strings.clone(key)
	}
	panel_content_changed()
}

panel_find_selected :: proc(snapshot: Herdr_Snapshot) -> (Herdr_Terminal_Entry, bool) {
	if panel.selected_key == "" {
		return {}, false
	}
	for entry in snapshot.entries {
		if panel_entry_key(entry, context.temp_allocator) == panel.selected_key {
			return entry, true
		}
	}
	return {}, false
}

// === Section: Setup & Sizing ===

panel_setup_renderer :: proc(layer: ^QC.MetalLayer, device: ^MTL.Device, queue: ^MTL.CommandQueue) -> bool {
	if layer == nil || device == nil || queue == nil {
		return false
	}
	m := panel_metrics()
	panel.layer = layer
	panel.device = device
	panel.queue = queue
	panel.width = m.panel_width
	panel.height = m.min_height
	panel.scene.theme = panel_theme_for(panel_is_dark(), m.font_size)
	panel.scroll = hw_interface.scroll_area_init()

	if !hw_interface.renderer_init(&panel.renderer, device, .BGRA8Unorm, UI_METALLIB) {
		fmt.eprintln("[hw_herdr] hw_interface renderer_init failed")
		return false
	}
	panel_sync_layer(panel.width, panel.height)
	return true
}

panel_sync_size :: proc(force := false) {
	m := panel_metrics()
	needed_h := m.settings_height if settings.open else panel_popover_height(ui_state.snapshot, panel.show_shells, m)
	if !force && panel_window.visible {
		if abs(m.panel_width - panel.width) < 0.5 && abs(needed_h - panel.height) < 0.5 {
			return
		}
	}
	panel_set_size(m.panel_width, needed_h)
}

panel_settings_resized :: proc() {
	m := panel_metrics()
	panel_set_size(m.panel_width, m.settings_height)
	panel_draw()
}

panel_content_changed :: proc() {
	panel_sync_size(force = true)
	panel_draw()
}

panel_set_size :: proc(width, height: f32) {
	assert(width > 0 && height > 0)
	if abs(panel.width - width) < 0.5 && abs(panel.height - height) < 0.5 {
		return
	}
	panel.width = width
	panel.height = height
	panel_window_set_frame(width, height)
}

panel_sync_layer :: proc(width, height: f32) {
	if panel.layer == nil {
		return
	}
	scale := f32(1)
	if panel.window != nil {
		scale = f32(panel.window->backingScaleFactor())
	}
	panel.layer->setContentsScale(NS.Float(scale))
	panel.layer->setFrame({{0, 0}, {NS.Float(width), NS.Float(height)}})
	panel.layer->setDrawableSize({NS.Float(width * scale), NS.Float(height * scale)})
}

panel_mark_dirty :: proc() {
	if panel.drawing {
		panel.draw_dirty = true
		return
	}
	if panel.draw_scheduled {
		return
	}
	panel.draw_scheduled = true
	dispatch_async_f(&_dispatch_main_q, nil, panel_draw_deferred_c)
}

panel_draw_deferred_c :: proc "c" (data: rawptr) {
	context = devlog.callback_context()
	panel.draw_scheduled = false
	if !panel_window.visible {
		return
	}
	panel_draw()
}

// === Section: Input Routing ===

panel_point_in_header_drag_area :: proc(point: hw_interface.Point) -> bool {
	if !hw_interface.contains(panel.header_bar, point) {
		return false
	}
	for item in hw_interface.controls(&panel.scene) {
		if hw_interface.contains(item.bounds, point) {
			return false
		}
	}
	return true
}

panel_handle_scroll :: proc(point, delta: hw_interface.Point) {
	if settings.open {
		return
	}
	viewport_clip := hw_interface.Rect{0, 0, panel.width, panel.height}
	_ = hw_interface.scroll_area_wheel(&panel.scroll, viewport_clip, point, delta)
	panel_mark_dirty()
}

panel_handle_neo_event :: proc(event: hw_interface.Event, window_blurred := false) {
	if !panel_window.visible {
		return
	}
	now := panel_now_s()
	if event.kind == .Key_Down && !settings.open {
		if hw_interface.scroll_area_key(&panel.scene, &panel.scroll, LIST_SCROLL_IDS, event.key) {
			panel_mark_dirty()
			return
		}
	}
	activated := hw_interface.handle_event(&panel.scene, event, now_s = now, window_blurred = window_blurred)
	if change := hw_interface.slider_change(&panel.scene); change.id != 0 {
		_ = hw_interface.scroll_area_change(&panel.scroll, LIST_SCROLL_IDS, change.id, change.value)
	}
	if activated != 0 {
		panel_activate_control(activated)
	}
	panel_mark_dirty()
}

panel_activate_control :: proc(id: hw_interface.Id) {
	if settings_activate(id) {
		return
	}
	raw := u64(id)
	if raw >= u64(Panel_Control_Id.Row_Base) {
		idx := int(raw - u64(Panel_Control_Id.Row_Base))
		if idx >= 0 && idx < len(ui_state.snapshot.entries) {
			panel_toggle_selected(ui_state.snapshot.entries[idx])
		}
		return
	}
	#partial switch Panel_Control_Id(raw) {
	case .Open_Herdr, .Detail_Open_Herdr:
		_, _ = os.process_start({command = {"/usr/bin/open", "-a", "Herdr"}})
	case .Copy_All:
		now_sec := time.to_unix_seconds(time.now())
		darwin_copy_to_clipboard(snapshot_diagnostics_text(ui_state.snapshot, now_sec))
	case .Dock:
		panel_toggle_docked()
	case .Settings:
		settings_open()
	case .Toggle_Shells:
		panel.show_shells = !panel.show_shells
		panel_content_changed()
	case .Detail_Copy_Dir:
		if entry, ok := panel_find_selected(ui_state.snapshot); ok && entry.cwd != "" {
			darwin_copy_to_clipboard(entry.cwd)
		}
	case .Detail_Copy_Cmd:
		if entry, ok := panel_find_selected(ui_state.snapshot); ok && entry.fg_command != "" {
			darwin_copy_to_clipboard(entry.fg_command)
		}
	case .Detail_Copy_Pid:
		if entry, ok := panel_find_selected(ui_state.snapshot); ok {
			pid := entry.fg_pid if entry.fg_pid > 0 else entry.shell_pid
			if pid > 0 {
				darwin_copy_to_clipboard(fmt.tprintf("%d", pid))
			}
		}
	}
}

// === Section: Pure Layout & Height ===

panel_compute_columns :: proc(bounds: hw_interface.Rect, m: Panel_Metrics) -> Panel_Columns {
	cols: Panel_Columns
	right := bounds.x + bounds.w

	right -= m.pid_w
	cols.pid = {right, bounds.y, m.pid_w, bounds.h}
	right -= m.row_gap

	right -= m.cpu_w
	cols.cpu = {right, bounds.y, m.cpu_w, bounds.h}
	right -= m.row_gap

	right -= m.mem_w
	cols.mem = {right, bounds.y, m.mem_w, bounds.h}
	right -= m.row_gap

	right -= m.time_w
	cols.time = {right, bounds.y, m.time_w, bounds.h}
	right -= m.row_gap

	cols.state = {bounds.x, bounds.y, m.state_w, bounds.h}
	name_x := cols.state.x + cols.state.w + m.row_gap
	cols.name = {name_x, bounds.y, max(40, right - name_x), bounds.h}
	return cols
}

panel_detail_height :: proc(entry: Herdr_Terminal_Entry, m: Panel_Metrics) -> f32 {
	lines := 0
	if entry.kind == .Agent && entry.message != "" {
		lines += min(3, max(1, (len(entry.message) + 79) / 80))
	}
	if entry.fg_command != "" {
		lines += 1
	}
	if entry.cwd != "" {
		lines += 1
	}
	lines += 1 // terminal / location / threads line
	return 8 + f32(lines) * m.detail_line_h + 6 + m.detail_btn_h + 8
}

panel_row_height :: proc(entry: Herdr_Terminal_Entry, m: Panel_Metrics) -> f32 {
	base: f32
	switch entry.kind {
	case .Agent, .Process:
		base = m.row_double_h
	case .Shell:
		base = m.row_single_h
	}
	if panel_is_selected(entry) {
		return base + panel_detail_height(entry, m)
	}
	return base
}

panel_measure_list_height :: proc(snapshot: Herdr_Snapshot, show_shells: bool, m: Panel_Metrics) -> f32 {
	if snapshot.sessions_running == 0 {
		return m.row_double_h
	}
	total: f32 = 0
	if snapshot.total_agents > 0 {
		total += m.section_h
		for entry in snapshot.entries {
			if entry.kind == .Agent {
				total += panel_row_height(entry, m)
			}
		}
	}
	if snapshot.process_count > 0 {
		total += m.section_h
		for entry in snapshot.entries {
			if entry.kind == .Process {
				total += panel_row_height(entry, m)
			}
		}
	}
	if show_shells && snapshot.shell_count > 0 {
		total += m.section_h
		for entry in snapshot.entries {
			if entry.kind == .Shell {
				total += panel_row_height(entry, m)
			}
		}
	}
	if total == 0 {
		return m.row_double_h
	}
	return total
}

panel_popover_height :: proc(snapshot: Herdr_Snapshot, show_shells: bool, m: Panel_Metrics) -> f32 {
	content_h := panel_measure_list_height(snapshot, show_shells, m)
	chrome := m.header_height + 4 + m.labels_height + 4 + m.pad_y + 8
	return clamp(chrome + content_h, m.min_height, m.max_height)
}

// === Section: Drawing ===

panel_draw :: proc() {
	if panel.layer == nil || panel.queue == nil {
		return
	}
	defer free_all(context.temp_allocator)
	panel.drawing = true
	defer panel.drawing = false

	panel_sync_layer(panel.width, panel.height)
	scale := f32(1)
	if panel.window != nil {
		scale = f32(panel.window->backingScaleFactor())
	}
	drawable := panel.layer->nextDrawable()
	if drawable == nil {
		return
	}

	now_s := panel_now_s()
	now_unix := time.to_unix_seconds(time.now())
	panel_compose_scene(&panel.scene, {panel.width, panel.height}, ui_state.snapshot, panel_is_dark(), now_s, now_unix, panel_font_size())

	command_buffer := panel.queue->commandBuffer()
	if command_buffer == nil {
		return
	}
	pass := MTL.RenderPassDescriptor.renderPassDescriptor()
	color_attachment := pass->colorAttachments()->object(0)
	color_attachment->setTexture(drawable->texture())
	color_attachment->setLoadAction(.Clear)
	color_attachment->setStoreAction(.Store)
	color_attachment->setClearColor({0, 0, 0, 0})

	encoder := command_buffer->renderCommandEncoderWithDescriptor(pass)
	if encoder == nil {
		return
	}
	drawable_size := panel.layer->drawableSize()
	target_px := [2]uint{max(1, uint(math.round(f64(drawable_size.width)))), max(1, uint(math.round(f64(drawable_size.height))))}
	if !hw_interface.encode(&panel.renderer, &panel.scene, encoder, scale, target_pixels = target_px) {
		fmt.eprintln("[hw_herdr] hw_interface encode failed")
	}
	encoder->endEncoding()
	command_buffer->presentDrawable(drawable)
	command_buffer->commit()
	panel.draw_dirty = false

	if hw_interface.animations_active(&panel.scene) {
		panel_window_wake_display_link()
	}
}

panel_theme_for :: proc(dark: bool, font_size: f32 = f32(FONT_SIZE_DEFAULT)) -> hw_interface.Theme {
	fs := clamp(font_size, f32(FONT_SIZE_MIN), f32(FONT_SIZE_MAX))
	theme_fs := fs * (hw_interface.DEFAULT_FONT_SIZE / hw_interface.SWISS_FONT_BODY)
	return hw_interface.theme_with_font_size(hw_interface.swiss_theme(dark), theme_fs)
}

panel_theme :: proc() -> Theme {
	if settings.open {
		return settings.draft.theme
	}
	return app_state.config.theme
}

panel_is_dark :: proc() -> bool {
	switch panel_theme() {
	case .Light:
		return false
	case .Dark:
		return true
	case .System:
		return panel_system_is_dark()
	}
	return panel_system_is_dark()
}

panel_theme_is_dark :: proc(t: hw_interface.Theme) -> bool {
	return t.canvas.r < 0.5
}

panel_rule_color :: proc(t: hw_interface.Theme, subtle := false) -> hw_interface.Color {
	base := hw_interface.swiss_rule_color(t)
	if panel_theme_is_dark(t) {
		return hw_interface.with_opacity(base, 0.30 if subtle else 0.55)
	}
	return hw_interface.with_opacity(base, 0.55) if subtle else base
}

panel_system_is_dark :: proc() -> bool {
	app := msg_id0(objc_getClass("NSApplication"), sel_registerName("sharedApplication"))
	if app == nil {
		return true
	}
	appearance := msg_id0(app, sel_registerName("effectiveAppearance"))
	if appearance == nil {
		return true
	}
	name := nsstring_to_odin(msg_id0(appearance, sel_registerName("name")), context.temp_allocator)
	return strings.contains(name, "Dark")
}

panel_button :: proc(
	scene: ^hw_interface.Scene,
	id: hw_interface.Id,
	bounds: hw_interface.Rect,
	title: string,
	fill: hw_interface.Color,
	font_size: f32,
	disabled := false,
	accent_bar := false,
	loc := #caller_location,
) {
	t := scene.theme
	if face, ok := hw_interface.button_face(scene, id, bounds, title, fill, disabled = disabled, loc = loc); ok {
		ink := t.disabled_ink if disabled else hw_interface.swiss_ink_for_fill(t, fill)
		caption := hw_interface.Rect{face.x + 4, face.y, max(1, face.w - 8), face.h}
		hw_interface.label(scene, caption, title, font_size, ink, hw_interface.control_label_weight(t), .Center, fit = true)
		if accent_bar && !disabled {
			hw_interface.rounded_rect(scene, {bounds.x, bounds.y + bounds.h - 2, bounds.w, 2}, t.accent)
		}
	}
}

panel_draw_scrollbar_track :: proc(scene: ^hw_interface.Scene, bounds: hw_interface.Rect, state: hw_interface.Scrollbar_Draw_State, data: rawptr) {
	t := scene.theme
	fill := hw_interface.mix_color(t.canvas, t.track, 0.45)
	outline := panel_rule_color(t, subtle = true)
	hw_interface.rounded_rect(scene, bounds, fill, state.radius, outline, state.border)
}

panel_draw_scrollbar_thumb :: proc(scene: ^hw_interface.Scene, bounds: hw_interface.Rect, state: hw_interface.Scrollbar_Draw_State, data: rawptr) {
	t := scene.theme
	resting := hw_interface.mix_color(t.canvas, t.outline, 0.40)
	drag := max(state.press, f32(1) if state.dragging else f32(0))
	fill := hw_interface.mix_color(hw_interface.mix_color(resting, t.muted, 0.55 * state.hover), t.muted, 0.85 * drag)
	hw_interface.rounded_rect(scene, bounds, fill, state.radius)
}

panel_compose_scene :: proc(
	scene: ^hw_interface.Scene,
	size: hw_interface.Point,
	snapshot: Herdr_Snapshot,
	dark: bool,
	now_s: f64,
	now_unix: i64,
	font_size: f32 = f32(FONT_SIZE_DEFAULT),
) {
	m := panel_metrics_for(font_size)
	scene.theme = panel_theme_for(dark, m.font_size)
	t := scene.theme
	hw_interface.begin_frame(scene, size, {0, 0, 0, 0}, animation_time_s = now_s)

	// Outer Swiss Grid frame: sharp 0-radius surface with 1px hairline border.
	card := hw_interface.Rect{0, 0, max(1, size.x), max(1, size.y)}
	hw_interface.panel(scene, card, t.canvas, raised = false)

	if settings.open {
		{
			hw_interface.dev_scope(scene, "settings", "Settings")
			panel_draw_settings_view(scene, card, m)
		}
		_ = hw_interface.end_frame(scene)
		return
	}

	{
		hw_interface.dev_scope(scene, "header", "Header")
		panel_draw_header_bar(scene, card, snapshot_summary_text(snapshot), snapshot, show_controls = true, m = m)
	}

	labels_y := card.y + m.header_height + 4
	list_bounds := hw_interface.Rect{
		card.x + m.pad_x,
		labels_y + m.labels_height + 4,
		max(44, card.w - m.pad_x * 2),
		max(44, card.y + card.h - (labels_y + m.labels_height + 4) - m.pad_y),
	}

	content_height := panel_measure_list_height(snapshot, panel.show_shells, m)
	hw_interface.scroll_area_layout(scene, &panel.scroll, list_bounds, {0, content_height}, scrollbars = .Auto)

	// Column labels strip matching hw_activity_monitor.
	{
		hw_interface.dev_scope(scene, "column-labels", "Column Labels")
		labels_strip := hw_interface.Rect{panel.scroll.viewport.x, labels_y, panel.scroll.viewport.w, m.labels_height}
		hw_interface.rounded_rect(scene, labels_strip, t.track)
		hw_interface.swiss_rule_hairline(scene, labels_strip.x, labels_strip.y + labels_strip.h - 1, labels_strip.w, panel_rule_color(t))
		inner_labels := hw_interface.Rect{labels_strip.x + 8, labels_strip.y, max(1, labels_strip.w - 16), labels_strip.h}
		cols := panel_compute_columns(inner_labels, m)
		hw_interface.label(scene, cols.state, hw_interface.swiss_upper_string(scene, "State"), m.font_label, t.muted, .Bold, .Left, tracking = 0.09)
		hw_interface.label(scene, cols.name, hw_interface.swiss_upper_string(scene, "Workspace / Process"), m.font_label, t.muted, .Bold, .Left, tracking = 0.09)
		hw_interface.label(scene, cols.time, hw_interface.swiss_upper_string(scene, "Time"), m.font_label, t.muted, .Bold, .Right, tracking = 0.09)
		hw_interface.label(scene, cols.mem, hw_interface.swiss_upper_string(scene, "Memory"), m.font_label, t.muted, .Bold, .Right, tracking = 0.09)
		hw_interface.label(scene, cols.cpu, hw_interface.swiss_upper_string(scene, "CPU"), m.font_label, t.muted, .Bold, .Right, tracking = 0.09)
		hw_interface.label(scene, cols.pid, hw_interface.swiss_upper_string(scene, "PID"), m.font_label, t.muted, .Bold, .Right, tracking = 0.09)
	}

	{
		hw_interface.dev_scope(scene, "rows", "Rows")
		scroll_appearance := hw_interface.Scroll_Area_Appearance{
			scrollbar = {
				draw_track = panel_draw_scrollbar_track,
				draw_thumb = panel_draw_scrollbar_thumb,
			},
		}
		hw_interface.scroll_area_surface(scene, &panel.scroll, LIST_SCROLL_IDS, "Herdr processes", now_s = now_s, appearance = scroll_appearance)
		hw_interface.begin_clip(scene, panel.scroll.viewport)
		panel_draw_rows(scene, panel.scroll.viewport, panel.scroll.offset.y, snapshot, now_unix, m)
		hw_interface.end_clip(scene)
	}

	_ = hw_interface.end_frame(scene)
}

panel_draw_header_bar :: proc(scene: ^hw_interface.Scene, card: hw_interface.Rect, title: string, snapshot: Herdr_Snapshot, show_controls: bool, m: Panel_Metrics) {
	t := scene.theme
	border := hw_interface.theme_border(t)
	bar := hw_interface.Rect{card.x + border, card.y + border, max(1, card.w - border * 2), max(1, m.header_height - border - 1)}
	panel.header_bar = bar

	hw_interface.rounded_rect(scene, bar, t.canvas)
	hw_interface.swiss_rule_hairline(scene, card.x + border, card.y + m.header_height - 1, max(1, card.w - border * 2), panel_rule_color(t))

	btn_h := m.btn_h
	btn_y := bar.y + (bar.h - btn_h) / 2
	gap := max(4, math.round(5 * m.unit))
	right := bar.x + bar.w - m.pad_x

	if show_controls {
		settings_w := math.round(62 * m.unit)
		right -= settings_w
		panel_button(scene, hw_interface.Id(Panel_Control_Id.Settings), {right, btn_y, settings_w, btn_h}, "Settings", t.paper, m.font_size)
		right -= gap

		dock_w := math.round(56 * m.unit)
		right -= dock_w
		dock_label := "Docked" if panel_docked else "Dock"
		dock_fill := t.inverted_fill if panel_docked else t.paper
		panel_button(scene, hw_interface.Id(Panel_Control_Id.Dock), {right, btn_y, dock_w, btn_h}, dock_label, dock_fill, m.font_size, accent_bar = panel_docked)
		right -= gap

		if snapshot.shell_count > 0 {
			shells_label := fmt.tprintf("Shells %d", snapshot.shell_count)
			shells_w := math.round(66 * m.unit)
			right -= shells_w
			shells_fill := t.inverted_fill if panel.show_shells else t.paper
			panel_button(scene, hw_interface.Id(Panel_Control_Id.Toggle_Shells), {right, btn_y, shells_w, btn_h}, shells_label, shells_fill, m.font_size, accent_bar = panel.show_shells)
			right -= gap
		}

		copy_w := math.round(46 * m.unit)
		right -= copy_w
		panel_button(scene, hw_interface.Id(Panel_Control_Id.Copy_All), {right, btn_y, copy_w, btn_h}, "Copy", t.paper, m.font_size)
		right -= gap

		if snapshot.sessions_running > 0 {
			open_w := math.round(54 * m.unit)
			right -= open_w
			panel_button(scene, hw_interface.Id(Panel_Control_Id.Open_Herdr), {right, btn_y, open_w, btn_h}, "Herdr", t.paper, m.font_size)
			right -= gap
		}
	}

	title_rect := hw_interface.Rect{bar.x + m.pad_x, bar.y, max(60, right - (bar.x + m.pad_x)), bar.h}
	hw_interface.label(scene, title_rect, title, m.font_header, t.ink, .Bold, .Left, fit = true)
}

panel_draw_settings_view :: proc(scene: ^hw_interface.Scene, card: hw_interface.Rect, m: Panel_Metrics) {
	t := scene.theme
	empty_snapshot: Herdr_Snapshot
	panel_draw_header_bar(scene, card, "Settings", empty_snapshot, show_controls = false, m = m)

	x := card.x + m.settings_pad_x
	w := max(1, card.w - m.settings_pad_x * 2)
	row_sp := math.round(10 * m.unit)
	pad_v := math.round(12 * m.unit)
	y := card.y + m.header_height + pad_v

	// Theme segmented control (System | Light | Dark)
	hw_interface.label(scene, {x, y, w - m.settings_seg_w - 10, m.settings_seg_h}, "Theme", m.font_settings, t.ink, .Semibold, .Left)
	theme_options := [3]hw_interface.Segment{
		{id = hw_interface.Id(Panel_Control_Id.Settings_Theme_System), title = "System"},
		{id = hw_interface.Id(Panel_Control_Id.Settings_Theme_Light), title = "Light"},
		{id = hw_interface.Id(Panel_Control_Id.Settings_Theme_Dark), title = "Dark"},
	}
	selected_theme_id := hw_interface.Id(Panel_Control_Id.Settings_Theme_System)
	switch settings.draft.theme {
	case .System: selected_theme_id = hw_interface.Id(Panel_Control_Id.Settings_Theme_System)
	case .Light:  selected_theme_id = hw_interface.Id(Panel_Control_Id.Settings_Theme_Light)
	case .Dark:   selected_theme_id = hw_interface.Id(Panel_Control_Id.Settings_Theme_Dark)
	}
	hw_interface.segmented(
		scene,
		hw_interface.Id(Panel_Control_Id.Settings_Theme_Group),
		{x + w - m.settings_seg_w, y, m.settings_seg_w, m.settings_seg_h},
		theme_options[:],
		selected_theme_id,
		motion = &settings.theme_motion,
		config = {title = "Theme"},
	)
	y += m.settings_seg_h + row_sp

	// Font size control (− | 10 pt | +)
	step_w := math.round(28 * m.unit)
	val_w := math.round(62 * m.unit)
	step_gap := max(4, math.round(5 * m.unit))
	font_total_w := step_w * 2 + val_w + step_gap * 2
	font_x := x + w - font_total_w
	hw_interface.label(scene, {x, y, w - font_total_w - 10, m.settings_btn_h}, "Font size", m.font_settings, t.ink, .Semibold, .Left)
	panel_button(
		scene,
		hw_interface.Id(Panel_Control_Id.Settings_Font_Down),
		{font_x, y, step_w, m.settings_btn_h},
		"−",
		t.paper,
		m.font_settings,
		disabled = m.font_size <= f32(FONT_SIZE_MIN) + 0.01,
	)
	panel_button(
		scene,
		hw_interface.Id(Panel_Control_Id.Settings_Font_Reset),
		{font_x + step_w + step_gap, y, val_w, m.settings_btn_h},
		fmt.tprintf("%.0f pt", math.round(f64(m.font_size))),
		t.paper,
		m.font_settings,
	)
	panel_button(
		scene,
		hw_interface.Id(Panel_Control_Id.Settings_Font_Up),
		{font_x + step_w + val_w + step_gap * 2, y, step_w, m.settings_btn_h},
		"+",
		t.paper,
		m.font_settings,
		disabled = m.font_size >= f32(FONT_SIZE_MAX) - 0.01,
	)

	// Footer: hairline divider + status message + Cancel / Save buttons
	save_w := math.round(70 * m.unit)
	cancel_w := math.round(70 * m.unit)
	btn_y := card.y + card.h - m.settings_btn_h - pad_v
	hw_interface.swiss_rule_hairline(scene, x, btn_y - math.round(6 * m.unit), w, panel_rule_color(t))
	save_rect := hw_interface.Rect{x + w - save_w, btn_y, save_w, m.settings_btn_h}
	cancel_rect := hw_interface.Rect{save_rect.x - cancel_w - 8, btn_y, cancel_w, m.settings_btn_h}
	msg_rect := hw_interface.Rect{x, btn_y, max(40, cancel_rect.x - x - 10), m.settings_btn_h}
	if settings.message != "" {
		msg_color := t.invalid if settings.message_is_error else t.muted
		hw_interface.label(scene, msg_rect, settings.message, m.font_size, msg_color, .Semibold, .Left, fit = true)
	}
	panel_button(scene, hw_interface.Id(Panel_Control_Id.Settings_Cancel), cancel_rect, "Cancel", t.paper, m.font_settings)
	panel_button(scene, hw_interface.Id(Panel_Control_Id.Settings_Save), save_rect, "Save", t.accent, m.font_settings)
}

panel_draw_section_header :: proc(scene: ^hw_interface.Scene, rect: hw_interface.Rect, title: string, m: Panel_Metrics) {
	t := scene.theme
	hw_interface.rounded_rect(scene, rect, t.canvas)
	hw_interface.swiss_rule_hairline(scene, rect.x, rect.y + rect.h - 1, rect.w, panel_rule_color(t, subtle = true))
	inner := hw_interface.Rect{rect.x + 8, rect.y, max(1, rect.w - 16), rect.h}
	hw_interface.label(scene, inner, hw_interface.swiss_upper_string(scene, title), m.font_label, t.muted, .Bold, .Left, tracking = 0.09)
}

panel_status_style :: proc(entry: Herdr_Terminal_Entry, t: hw_interface.Theme) -> (label: string, highlight_color: hw_interface.Color, row_fill: hw_interface.Color, highlighted: bool) {
	if entry.kind == .Process {
		return "PROC", t.muted, t.paper, false
	}
	if entry.kind == .Shell {
		return "SHELL", t.muted, t.canvas, false
	}
	switch entry.status {
	case "blocked":
		return "BLOCKED", t.accent, t.track, true
	case "error":
		return "ERROR", t.accent, t.track, true
	case "done":
		return "DONE", t.orange, t.track, true
	case "idle":
		return "IDLE", t.orange, t.track, true
	case "working":
		return "WORKING", t.ink, t.paper, false
	case:
		return strings.to_upper(entry.status, context.temp_allocator), t.muted, t.paper, false
	}
}

panel_draw_rows :: proc(
	scene: ^hw_interface.Scene,
	viewport: hw_interface.Rect,
	scroll_y: f32,
	snapshot: Herdr_Snapshot,
	now_unix: i64,
	m: Panel_Metrics,
) {
	t := scene.theme
	y := viewport.y - scroll_y

	if snapshot.sessions_running == 0 {
		empty := hw_interface.Rect{viewport.x + 8, y, max(1, viewport.w - 16), m.row_double_h}
		hw_interface.label(scene, empty, "No running Herdr sessions found.", m.font_size, t.muted, .Regular, .Left)
		return
	}

	if snapshot.total_agents > 0 {
		sec := hw_interface.Rect{viewport.x, y, viewport.w, m.section_h}
		y += m.section_h
		if sec.y + sec.h >= viewport.y && sec.y <= viewport.y + viewport.h {
			panel_draw_section_header(scene, sec, fmt.tprintf("Agents (%d)", snapshot.total_agents), m)
		}
		for entry, idx in snapshot.entries {
			if entry.kind != .Agent {
				continue
			}
			h := panel_row_height(entry, m)
			row_rect := hw_interface.Rect{viewport.x, y, viewport.w, h}
			y += h
			if row_rect.y + row_rect.h < viewport.y || row_rect.y > viewport.y + viewport.h {
				continue
			}
			panel_draw_entry_row(scene, row_rect, entry, idx, now_unix, m)
		}
	}

	if snapshot.process_count > 0 {
		sec := hw_interface.Rect{viewport.x, y, viewport.w, m.section_h}
		y += m.section_h
		if sec.y + sec.h >= viewport.y && sec.y <= viewport.y + viewport.h {
			panel_draw_section_header(scene, sec, fmt.tprintf("Running Processes (%d)", snapshot.process_count), m)
		}
		for entry, idx in snapshot.entries {
			if entry.kind != .Process {
				continue
			}
			h := panel_row_height(entry, m)
			row_rect := hw_interface.Rect{viewport.x, y, viewport.w, h}
			y += h
			if row_rect.y + row_rect.h < viewport.y || row_rect.y > viewport.y + viewport.h {
				continue
			}
			panel_draw_entry_row(scene, row_rect, entry, idx, now_unix, m)
		}
	}

	if panel.show_shells && snapshot.shell_count > 0 {
		sec := hw_interface.Rect{viewport.x, y, viewport.w, m.section_h}
		y += m.section_h
		if sec.y + sec.h >= viewport.y && sec.y <= viewport.y + viewport.h {
			panel_draw_section_header(scene, sec, fmt.tprintf("Idle Shells (%d)", snapshot.shell_count), m)
		}
		for entry, idx in snapshot.entries {
			if entry.kind != .Shell {
				continue
			}
			h := panel_row_height(entry, m)
			row_rect := hw_interface.Rect{viewport.x, y, viewport.w, h}
			y += h
			if row_rect.y + row_rect.h < viewport.y || row_rect.y > viewport.y + viewport.h {
				continue
			}
			panel_draw_entry_row(scene, row_rect, entry, idx, now_unix, m)
		}
	}
}

panel_elide_to_width :: proc(
	scene: ^hw_interface.Scene,
	text: string,
	font_size: f32,
	weight: hw_interface.Weight,
	max_width: f32,
) -> string {
	if text == "" || max_width <= 8 {
		return text
	}
	measure_size := hw_interface.swiss_font_size(scene.theme, font_size) if hw_interface.is_swiss(scene.theme) else font_size
	if full_w, ok := hw_interface.label_advance(scene, text, measure_size, weight).?; ok && full_w <= max_width {
		return text
	}
	ellipsis_w := hw_interface.label_advance(scene, "…", measure_size, weight).? or_else (measure_size * 0.6)
	budget := max(0, max_width - ellipsis_w)

	// Collect UTF-8 rune start byte offsets so binary search cuts on valid boundaries.
	offsets := make([dynamic]int, 0, len(text), context.temp_allocator)
	for _, idx in text {
		append(&offsets, idx)
	}
	lo := 0
	hi := len(offsets)
	best := 0
	for lo <= hi {
		mid := (lo + hi) / 2
		end_byte := len(text) if mid == len(offsets) else offsets[mid]
		w := hw_interface.label_advance(scene, text[:end_byte], measure_size, weight).? or_else (f32(mid) * measure_size * 0.6)
		if w <= budget {
			best = end_byte
			lo = mid + 1
		} else {
			hi = mid - 1
		}
	}
	trimmed := strings.trim_right_space(text[:best])
	if trimmed == "" {
		return "…"
	}
	return strings.concatenate({trimmed, "…"}, context.temp_allocator)
}

panel_draw_entry_row :: proc(
	scene: ^hw_interface.Scene,
	row_rect: hw_interface.Rect,
	entry: Herdr_Terminal_Entry,
	entry_idx: int,
	now_unix: i64,
	m: Panel_Metrics,
) {
	t := scene.theme
	selected := panel_is_selected(entry)
	base_h := m.row_single_h if entry.kind == .Shell else m.row_double_h
	head_rect := hw_interface.Rect{row_rect.x, row_rect.y, row_rect.w, base_h}

	status_lbl, highlight_color, row_fill, highlighted := panel_status_style(entry, t)
	row_id := hw_interface.Id(u64(Panel_Control_Id.Row_Base) + u64(entry_idx))

	// Register invisible clickable control over the row header so clicking toggles the detail drawer.
	hovered := hw_interface.contains(head_rect, panel_window.pointer) && panel_window.pointer_valid
	fill := row_fill
	if selected || hovered {
		fill = hw_interface.mix_color(row_fill, t.track, 0.65)
	}
	_, _ = hw_interface.button_face(scene, row_id, head_rect, entry_location(entry), fill, stationary = true, clamp_swiss_width = false, toolbar = true)
	hw_interface.rounded_rect(scene, head_rect, fill)

	line1_y := head_rect.y if entry.kind == .Shell else head_rect.y + math.round(2 * m.unit)
	line1_h := m.row_single_h if entry.kind == .Shell else math.round(14 * m.unit)
	line1_inner := hw_interface.Rect{head_rect.x + 8, line1_y, max(1, head_rect.w - 16), line1_h}
	cols := panel_compute_columns(line1_inner, m)

	state_color := t.ink if entry.kind == .Agent else t.muted
	hw_interface.label(scene, cols.state, status_lbl, m.font_label, state_color, .Bold, .Left, tracking = 0.06)

	loc := entry_location(entry)
	suffix := ""
	switch entry.kind {
	case .Agent:
		app := entry.app if entry.app != "" else entry.fg_name
		b := strings.builder_make(context.temp_allocator)
		if app != "" {
			fmt.sbprintf(&b, "  ·  %s", app)
		}
		if entry.turn > 0 {
			fmt.sbprintf(&b, "  ·  turn %d", entry.turn)
		}
		suffix = strings.to_string(b)
	case .Process:
		suffix = fmt.tprintf("  —  %s", short_command(entry))
	case .Shell:
		shell := entry.fg_name if entry.fg_name != "" else "shell"
		suffix = fmt.tprintf("  ·  %s  ·  %s", shell, shorten_home(entry.cwd))
	}
	title_weight := hw_interface.Weight.Bold if entry.kind != .Shell else .Regular
	space_color := highlight_color if highlighted else (t.ink if entry.kind != .Shell else t.muted)
	suffix_color := t.ink if entry.kind != .Shell else t.muted

	loc_fitted := panel_elide_to_width(scene, loc, m.font_size, title_weight, cols.name.w - 2)
	hw_interface.label(scene, cols.name, loc_fitted, m.font_size, space_color, title_weight, .Left)
	if suffix != "" {
		measure_size := hw_interface.swiss_font_size(t, m.font_size) if hw_interface.is_swiss(t) else m.font_size
		loc_w := hw_interface.label_advance(scene, loc_fitted, measure_size, title_weight).? or_else 0
		rem_w := cols.name.w - loc_w - 2
		if rem_w > 12 {
			suffix_rect := hw_interface.Rect{cols.name.x + loc_w, cols.name.y, rem_w, cols.name.h}
			suffix_fitted := panel_elide_to_width(scene, suffix, m.font_size, title_weight, rem_w)
			hw_interface.label(scene, suffix_rect, suffix_fitted, m.font_size, suffix_color, title_weight, .Left)
		}
	}

	time_str := ""
	switch entry.kind {
	case .Agent:
		time_str = format_elapsed_ms(now_unix, entry.status_ms)
	case .Process:
		time_str = format_elapsed_sec(now_unix, entry.proc_start_sec)
	case .Shell:
		time_str = format_elapsed_ms(now_unix, entry.created_ms)
	}
	if time_str != "" {
		hw_interface.label(scene, cols.time, time_str, m.font_size, t.ink if entry.kind != .Shell else t.muted, .Mono, .Right)
	}
	if mem_str := format_bytes(entry.rss_bytes); mem_str != "" {
		hw_interface.label(scene, cols.mem, mem_str, m.font_size, t.ink, .Mono, .Right)
	}
	if cpu_str := format_cpu_ns(entry.cpu_ns); cpu_str != "" {
		hw_interface.label(scene, cols.cpu, cpu_str, m.font_size, t.muted, .Mono, .Right)
	}
	target_pid := entry.fg_pid if entry.fg_pid > 0 else entry.shell_pid
	if target_pid > 0 {
		hw_interface.label(scene, cols.pid, fmt.tprintf("%d", target_pid), m.font_size, t.muted, .Mono, .Right)
	}

	// Second compact line for Agents and Running Processes: OSC 7501 status message or cwd/command,
	// strictly constrained to cols.name.w so it never overlaps the TIME column.
	if entry.kind != .Shell {
		sub_rect := hw_interface.Rect{cols.name.x, head_rect.y + math.round(15 * m.unit), cols.name.w, math.round(12 * m.unit)}
		sub_text := ""
		sub_weight := hw_interface.Weight.Regular
		if entry.kind == .Agent && entry.message != "" {
			sub_text = collapse_whitespace(entry.message)
		} else {
			b := strings.builder_make(context.temp_allocator)
			if entry.cwd != "" {
				strings.write_string(&b, shorten_home(entry.cwd))
			}
			if entry.fg_command != "" {
				if strings.builder_len(b) > 0 do strings.write_string(&b, "  ·  ")
				strings.write_string(&b, collapse_whitespace(entry.fg_command))
			}
			sub_text = strings.to_string(b)
			sub_weight = .Mono
		}
		if sub_text != "" {
			sub_fitted := panel_elide_to_width(scene, sub_text, m.font_sub, sub_weight, sub_rect.w - 2)
			hw_interface.label(scene, sub_rect, sub_fitted, m.font_sub, t.muted, sub_weight, .Left)
		}
	}

	if selected {
		drawer := hw_interface.Rect{row_rect.x, head_rect.y + head_rect.h, row_rect.w, row_rect.h - head_rect.h}
		{
			hw_interface.dev_scope(scene, "detail-drawer", "Detail Drawer")
			panel_draw_detail_drawer(scene, drawer, entry, now_unix, m)
		}
	}

	hw_interface.swiss_rule_hairline(
		scene,
		row_rect.x,
		row_rect.y + row_rect.h - 1,
		row_rect.w,
		panel_rule_color(t, subtle = entry.kind == .Shell),
	)
}

panel_draw_detail_drawer :: proc(
	scene: ^hw_interface.Scene,
	drawer: hw_interface.Rect,
	entry: Herdr_Terminal_Entry,
	now_unix: i64,
	m: Panel_Metrics,
) {
	t := scene.theme
	hw_interface.rounded_rect(scene, drawer, t.canvas)
	hw_interface.swiss_rule_hairline(scene, drawer.x + 8, drawer.y, max(1, drawer.w - 16), panel_rule_color(t, subtle = true))

	x := drawer.x + 8 + m.state_w + m.row_gap
	w := max(60, drawer.x + drawer.w - x - 8)
	y := drawer.y + 6

	if entry.kind == .Agent && entry.message != "" {
		cleaned := collapse_whitespace(entry.message)
		rem := cleaned
		for line_i := 0; line_i < 3 && len(rem) > 0; line_i += 1 {
			chunk := rem
			if len(rem) > 80 {
				if line_i == 2 {
					chunk = truncate_runes(rem, 80)
					rem = ""
				} else {
					cut := 80
					for cut > 40 && rem[cut] != ' ' {
						cut -= 1
					}
					chunk = strings.trim_space(rem[:cut])
					rem = strings.trim_space(rem[cut:])
				}
			} else {
				rem = ""
			}
			hw_interface.label(scene, {x, y, w, m.detail_line_h}, chunk, m.font_sub, t.ink, .Regular, .Left)
			y += m.detail_line_h
		}
	}

	if entry.fg_command != "" {
		hw_interface.label(scene, {x, y, w, m.detail_line_h}, fmt.tprintf("CMD   %s", truncate_runes(entry.fg_command, 78)), m.font_sub, t.muted, .Mono, .Left)
		y += m.detail_line_h
	}
	if entry.cwd != "" {
		hw_interface.label(scene, {x, y, w, m.detail_line_h}, fmt.tprintf("CWD   %s", shorten_home(entry.cwd)), m.font_sub, t.muted, .Mono, .Left)
		y += m.detail_line_h
	}

	mb := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&mb, "TERM  %s (%s)", entry.address, entry.session)
	if entry.cols > 0 && entry.rows > 0 {
		fmt.sbprintf(&mb, " · %d×%d", entry.cols, entry.rows)
	}
	if up := format_elapsed_ms(now_unix, entry.created_ms); up != "" {
		fmt.sbprintf(&mb, " · term up %s", up)
	}
	if p_up := format_elapsed_sec(now_unix, entry.proc_start_sec); p_up != "" {
		fmt.sbprintf(&mb, " · proc up %s", p_up)
	}
	if entry.thread_count > 1 {
		fmt.sbprintf(&mb, " · %d thr", entry.thread_count)
	}
	hw_interface.label(scene, {x, y, w, m.detail_line_h}, strings.to_string(mb), m.font_sub, t.muted, .Mono, .Left)
	y += m.detail_line_h + 6

	bx := x
	gap := f32(6)
	panel_button(scene, hw_interface.Id(Panel_Control_Id.Detail_Open_Herdr), {bx, y, 76, m.detail_btn_h}, "Open Herdr", t.paper, m.font_sub)
	bx += 76 + gap
	if entry.cwd != "" {
		panel_button(scene, hw_interface.Id(Panel_Control_Id.Detail_Copy_Dir), {bx, y, 66, m.detail_btn_h}, "Copy Dir", t.paper, m.font_sub)
		bx += 66 + gap
	}
	if entry.fg_command != "" {
		panel_button(scene, hw_interface.Id(Panel_Control_Id.Detail_Copy_Cmd), {bx, y, 70, m.detail_btn_h}, "Copy Cmd", t.paper, m.font_sub)
		bx += 70 + gap
	}
	if entry.fg_pid > 0 || entry.shell_pid > 0 {
		panel_button(scene, hw_interface.Id(Panel_Control_Id.Detail_Copy_Pid), {bx, y, 62, m.detail_btn_h}, "Copy PID", t.paper, m.font_sub)
	}
}

// === Section: Offscreen PNG Capture ===

panel_render_offscreen_png :: proc(out_path: string, dark: bool, expand_first := false, show_settings := false) -> bool {
	devlog.started(devlog.global(), {feature = "offscreen", operation = "render"})
	device := MTL.CreateSystemDefaultDevice()
	if device == nil {
		fmt.eprintln("[offscreen] no Metal device")
		return false
	}
	queue := device->newCommandQueue()
	if queue == nil {
		fmt.eprintln("[offscreen] no Metal command queue")
		return false
	}

	snapshot := herdr_poll_all(context.allocator, context.temp_allocator)
	defer herdr_snapshot_destroy(&snapshot)

	if show_settings {
		settings.open = true
		settings.draft = app_state.config
		settings.draft.theme = .Dark if dark else .Light
	}
	defer {
		settings.open = false
	}

	if expand_first && !show_settings && len(snapshot.entries) > 0 {
		panel.selected_key = panel_entry_key(snapshot.entries[0], context.allocator)
	}
	defer {
		delete(panel.selected_key)
		panel.selected_key = ""
	}

	m := panel_metrics()
	width := m.panel_width
	height := m.settings_height if show_settings else panel_popover_height(snapshot, panel.show_shells, m)
	scale := f32(2.0)
	px_w := uint(math.round(f64(width * scale)))
	px_h := uint(math.round(f64(height * scale)))

	renderer := new(hw_interface.Renderer, context.allocator)
	defer free(renderer)
	if !hw_interface.renderer_init(renderer, device, .BGRA8Unorm, UI_METALLIB) {
		fmt.eprintln("[offscreen] renderer_init failed")
		return false
	}
	defer hw_interface.renderer_destroy(renderer)

	desc := MTL.TextureDescriptor.texture2DDescriptorWithPixelFormat(.BGRA8Unorm, NS.UInteger(px_w), NS.UInteger(px_h), false)
	desc->setUsage({.RenderTarget})
	desc->setStorageMode(.Shared)
	tex := device->newTextureWithDescriptor(desc)
	if tex == nil {
		fmt.eprintln("[offscreen] texture creation failed")
		return false
	}
	defer tex->release()

	scene := new(hw_interface.Scene, context.allocator)
	defer free(scene)
	panel.scroll = hw_interface.scroll_area_init()
	now_unix := snapshot.polled_unix_sec
	panel_compose_scene(scene, {width, height}, snapshot, dark, 1.0, now_unix, m.font_size)

	cmd := queue->commandBuffer()
	pass := MTL.RenderPassDescriptor.renderPassDescriptor()
	att := pass->colorAttachments()->object(0)
	att->setTexture(tex)
	att->setLoadAction(.Clear)
	att->setStoreAction(.Store)
	att->setClearColor({0, 0, 0, 1})

	enc := cmd->renderCommandEncoderWithDescriptor(pass)
	ok := hw_interface.encode(renderer, scene, enc, scale, target_pixels = {px_w, px_h})
	enc->endEncoding()
	cmd->commit()
	cmd->waitUntilCompleted()
	if !ok {
		fmt.eprintln("[offscreen] encode failed")
		return false
	}

	bytes_per_row := px_w * 4
	pixels := make([]u8, bytes_per_row * px_h, context.allocator)
	defer delete(pixels)
	region := MTL.Region{origin = {0, 0, 0}, size = {NS.UInteger(px_w), NS.UInteger(px_h), 1}}
	tex->getBytes(raw_data(pixels), NS.UInteger(bytes_per_row), region, 0)

	// Swizzle BGRA -> RGBA for PNG output.
	for i := 0; i < len(pixels); i += 4 {
		b := pixels[i]
		pixels[i] = pixels[i + 2]
		pixels[i + 2] = b
	}

	c_path := strings.clone_to_cstring(out_path, context.temp_allocator)
	written := stbi.write_png(c_path, c.int(px_w), c.int(px_h), 4, raw_data(pixels), c.ptrdiff_t(bytes_per_row))
	if written == 0 {
		fmt.eprintln("[offscreen] failed to write png:", out_path)
		devlog.failed(devlog.global(), {feature = "offscreen", operation = "render"}, {reason = "write_png_failed"})
		return false
	}
	devlog.succeeded(devlog.global(), {feature = "offscreen", operation = "render"})
	return true
}
