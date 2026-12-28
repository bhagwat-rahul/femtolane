package gui

import "core:hash"
import "core:strings"
import "core:time"
import "../profile"
import "draw"
import "../platform"

Vec :: [2]f32
Key :: distinct u64
Cursor :: platform.Cursor
Icon :: draw.Icon

@(private)
Mouse :: enum u8 { MouseLeft, MouseRight, MouseMiddle }

@(private)
Interaction :: bit_set[enum { Focusable, Scrollable, Editable, Query, Disabled, Default, Menu_Head, Branch, Dropdown, Command, Pane }; u16]

Signal :: struct {
	key: Key,
	mods: platform.Modifiers,
	right_pressed, right_released, right_clicked: bool,
	middle_pressed, middle_released, middle_clicked: bool,
	hovered, focused, active: bool,
	pressed, released, clicked, double_clicked, dragging, changed: bool,
	drag_delta: Vec,
	press_bounds: draw.Bounds,
}

// Only hit regions survive the frame. Never retain labels, draw data or box pointers.
@(private)
Region :: struct {
	key, scope: Key,
	bounds, original: draw.Bounds,
	flags: Interaction,
	cursor: Cursor,
}

Metrics :: struct {
	layout, paint: time.Duration,
	boxes: int,
	inspect: proc(data: rawptr, count: int),
	data: rawptr,
}

@(private)
Metrics_Ref :: ^Metrics when profile.ENABLED else struct {}

UI :: struct {
	metrics: Metrics_Ref,
	cursor: Cursor,
	deadline: time.Tick,
	scale_steps: int,
	wheel_remainder: f32,
	keys: ^Keymap,
	shortcuts: ^Shortcut_Cache,
	app: rawptr,
	on_command: proc(app: rawptr, id: Command_ID) -> (relayout: bool),
	regions: [dynamic]Region,
	first_pane: int, // One-based region index, zero if no floating panes.
	commands: [dynamic]Command,
	pending: [dynamic]platform.Event,
	pending_batch: int,
	resume_menu: Maybe(Key), // nil: keep routing; zero: resume in the window after a command
	menu: Context_Menu,
	menu_ui: ^UI,
	tip_key: Key,
	tip_due: time.Tick,
	box_capacity: int,
	active: [Mouse]Key,
	focus, last_click: Key,
	active_bounds: draw.Bounds,
	origin, click_pos: Vec,
	click_time: time.Tick,
}

Style :: struct {
	font_size, radius: f32,
	padding: Vec,
	width, height: Size,
}

DEFAULT_FONT_SIZE :: 17

@(private)
Input :: struct {
	using action: Action,
	key: Mouse, // only meaningful for Press and Release
	mods: platform.Modifiers,
	pos, delta: Vec,
	codepoint: rune,
	target: Key,
	claimed_by: ^int,
	using payload: struct #raw_union {
		bounds: draw.Bounds, // Press and Release
		paste: string,       // Paste, owned by the frame
	},
	origin: Vec,
	clicked, double_clicked: bool,
}

@(private)
Frame :: struct {
	ui: ^UI,
	theme: ^Theme,
	overrides: ^Color_Override,
	tags: Tags,
	now: time.Tick,
	boxes: [dynamic]Box,
	parent: int,
	seed: u64,
	table: Table_State,
	style: Style,
	mouse: Vec,
	hot, initial_focus: Key,
	focus_scope: Key,
	disabled, command_control: bool,
	events: [dynamic]Input,
	popup, owner: ^Frame,
	popup_built: bool,
	cancel_pending, invalid_form: bool,
	tip: ^Frame,
	truncated: ^Box,
	tip_key: Key,
	blurred: bool,
	input_wait: enum u8 { None, Copy, Paste }, // Copy finishes during build, async paste in the platform pump.
	dock: ^Dock,
	dock_bounds: draw.Bounds,
	preview, redrawing: bool,
	seen: map[Key]bool,
}

@(private)
@thread_local frame: ^Frame

hovered_key :: proc() -> Key { return frame.hot }
active_key :: proc() -> Key { return frame.ui.active[.MouseLeft] }
focused_key :: proc() -> Key { return frame.ui.focus }

// Inspect the current layout during Metrics.inspect without exposing mutable boxes.
box_geometry :: #force_inline proc(index: int) -> (key: Key, bounds, clip: draw.Bounds) {
	b := &frame.boxes[index]
	return b.key, b.bounds, b.clip
}

// Custom view builders must leave application state untouched in drag previews.
is_preview :: proc() -> bool { return frame.preview }

is_interactive :: proc() -> bool { return !frame.disabled && !frame.preview }

@(private)
root_frame :: proc() -> ^Frame {
	f := frame
	for f.owner != nil { f = f.owner }
	return f
}

mouse_position :: proc() -> Vec { return frame.mouse }

// All widgets share one monotonic sample. Requests expire on the next build;
// a widget still waiting then requests the remaining interval again.
frame_time :: proc() -> time.Tick { return frame.now }

request_frame :: proc(after: time.Duration = 0) {
	if frame.preview { return }
	f := root_frame()
	deadline := time.tick_add(f.now, max(0, after))
	if f.ui.deadline == {} || time.tick_diff(deadline, f.ui.deadline) > 0 { f.ui.deadline = deadline }
}

// User magnification is independent of the window's backing pixel density.
ui_scale :: proc(u: ^UI) -> f32 { return 1 + f32(u.scale_steps) / 8 }

@(private)
region_for :: proc(u: ^UI, key: Key) -> Region {
	if key == 0 { return {} }
	for r in u.regions {
		if r.key == key { return r }
	}
	return {}
}

@(private)
hit :: proc(regions: []Region, pos: Vec, scrolling := false) -> Region {
	#reverse for r in regions {
		if scrolling && .Scrollable not_in r.flags { continue }
		if inside(r.bounds, pos) {
			if .Disabled in r.flags { return {} }
			return r
		}
	}
	return {}
}

@(private)
start_frame :: proc(ui: ^UI, size, mouse: Vec, event_count: int, preview := false, owner: ^Frame = nil, theme: ^Theme = nil) {
	assert(frame == owner)
	frame = new(Frame, context.temp_allocator)
	capacity := max(ui.box_capacity, 32 if owner == nil else 8)
	frame^ = {ui = ui, owner = owner, seed = 0xcbf29ce484222325, mouse = mouse, preview = preview,
	          boxes = make([dynamic]Box, 0, capacity, context.temp_allocator),
	          events = make([dynamic]Input, 0, event_count, context.temp_allocator)}
	// Commands can change the next frame's palette while this one is still being built.
	frame.theme = owner.theme if owner != nil else theme
	if frame.theme == nil { frame.theme = &themes[.Dark] }
	frame.style = {font_size = DEFAULT_FONT_SIZE, radius = 5, padding = {11, 6}}
	if owner != nil { frame.tags, frame.overrides = owner.tags, owner.overrides }
	when ODIN_DEBUG { frame.seen = make(map[Key]bool, context.temp_allocator) }
	append(&frame.boxes, Box{axis = .Y, bounds = {0, 0, size.x, size.y}})
	frame.now = owner.now if owner != nil else time.tick_now()
	ui.deadline, ui.cursor = {}, .Arrow
	frame.initial_focus = ui.focus
	if ui.menu.key == 0 { frame.hot = hit(ui.regions[:], mouse).key }
}

@(private)
default_target :: proc(u: ^UI) -> Key {
	for r in u.regions { if .Default in r.flags && .Disabled not_in r.flags { return r.key } }
	return 0
}

// Resolve each event against the previous layout and the focus at that point in time.
@(private)
route :: proc(e: Input) {
	u := frame.ui
	i := e
	i.target = u.focus
	#partial switch e.kind {
	case .Blur:
		u.active, u.last_click = {}, 0
		set_focus(0)
		return
	case .Scale:
		if u.active[.MouseLeft] != 0 { return }
		steps := int(e.step.y)
		if e.delta.y != 0 {
			delta := u.wheel_remainder + e.delta.y
			steps = int(delta)
			u.wheel_remainder = delta - f32(steps)
			if steps == 0 { return }
		} else { u.wheel_remainder = 0 }
		previous_scale := u.scale_steps
		u.scale_steps = clamp(u.scale_steps + steps, -2, 8) if steps != 0 else 0
		if previous_scale != u.scale_steps { request_frame() }
		u.last_click = 0
		return
	case .Scroll:
		i.target = hit(u.regions[:], e.pos, true).key
	case .Edit:
		// Only the editor knows the selection. Let it write before routing later input.
		if .Copy in e.flags && .Editable in region_for(u, u.focus).flags { root_frame().input_wait = .Copy }
	case .Paste:
		if .Editable not_in region_for(u, u.focus).flags { return }
		if e.target != 0 {
			if e.target != u.focus { return }
		} else if platform.defer_paste(u64(u.focus)) {
			root_frame().input_wait = .Paste
			return
		}
		i.paste = platform.clipboard_read()
	case .Accept, .Activate:
		if e.kind == .Accept && u.focus == 0 { i.target = default_target(u) }
		i.clicked = true
	case .Focus:
		scope := region_for(u, u.focus).scope
		first: Key
		next := false
		for j in 0..<len(u.regions) {
			r := u.regions[len(u.regions) - 1 - j if e.step.x < 0 else j]
			if .Focusable not_in r.flags || .Disabled in r.flags || u.focus != 0 && r.scope != scope { continue }
			if first == 0 || next { first = r.key }
			if next { break }
			next = r.key == u.focus
		}
		set_focus(first)
		return
	case .Press:
		r := hit(u.regions[:], e.pos)
		i.target, u.active[e.key] = r.key, r.key
		if e.key == .MouseLeft {
			u.origin, u.active_bounds, i.bounds = e.pos, r.original, r.original
			if .Focusable not_in r.flags && r.key != 0 { r = hit(u.regions[:], e.pos, true) }
			if .Query not_in region_for(u, u.focus).flags { set_focus(r.key if .Focusable in r.flags else 0) }
		}
	case .Release:
		i.target, u.active[e.key] = u.active[e.key], 0
		i.clicked = i.target != 0 && i.target == hit(u.regions[:], e.pos).key
		if e.key == .MouseLeft {
			i.bounds, i.origin = u.active_bounds, u.origin
			if i.clicked {
				now := frame_time()
				d := e.pos - u.click_pos
				i.double_clicked = u.last_click == i.target && time.tick_diff(u.click_time, now) <= 500 * time.Millisecond && d.x*d.x + d.y*d.y <= 16
				u.last_click, u.click_time, u.click_pos = 0 if i.double_clicked else i.target, now, e.pos
			}
		}
	}
	if i.target == 0 { return }
	append(&frame.events, i)
	if i.clicked && (i.kind != .Release || i.key == .MouseLeft) || i.kind == .Navigate && i.unit == .Single {
		route_menu_trigger(i)
	}
}

@(private)
signal_state :: proc(key: Key) -> Signal {
	if !is_interactive() || key == 0 { return {key = key} }
	s := Signal{key = key, hovered = frame.hot == key, focused = frame.ui.menu.key == 0 && frame.ui.focus == key, active = frame.ui.active[.MouseLeft] == key}
	if s.active { s.drag_delta, s.press_bounds = frame.mouse - frame.ui.origin, frame.ui.active_bounds }
	s.dragging = s.active && s.drag_delta != Vec{}
	return s
}

// Fold secondary clicks into the signal without feeding them to primary actions.
@(private)
next_event :: proc(s: ^Signal, index: ^int, extra: Key = 0) -> (Input, bool) {
	if !is_interactive() { return {}, false }
	for index^ < len(frame.events) {
		e := frame.events[index^]
		index^ += 1
		if e.target != s.key && e.target != extra { continue }
		s.mods |= e.mods
		if e.kind == .Press || e.kind == .Release {
			switch e.key {
			case .MouseRight:
				if e.kind == .Press { s.right_pressed = true } else { s.right_released, s.right_clicked = true, s.right_clicked || e.clicked }
				continue
			case .MouseMiddle:
				if e.kind == .Press { s.middle_pressed = true } else { s.middle_released, s.middle_clicked = true, s.middle_clicked || e.clicked }
				continue
			case .MouseLeft:
				if e.kind == .Press { s.pressed = true } else {
					s.released = true
					if !s.active { s.drag_delta, s.press_bounds = e.pos - e.origin, e.bounds }
				}
			}
		}
		s.clicked, s.double_clicked = s.clicked || e.clicked, s.double_clicked || e.double_clicked
		return e, true
	}
	return {}, false
}

@(private)
signal :: proc(key: Key) -> Signal {
	s := signal_state(key)
	i := 0
	for _ in next_event(&s, &i) {}
	return s
}

@(private)
restore_disabled :: proc(previous: bool) { frame.disabled = previous }

@(deferred_out=restore_disabled)
disabled_scope :: proc(disabled := true) -> bool {
	previous := frame.disabled
	frame.disabled = previous || disabled
	return previous
}

@(private)
restore_focus_scope :: proc(previous: Key) { frame.focus_scope = previous }

@(deferred_out=restore_focus_scope)
focus_scope :: proc(name: string) -> Key {
	previous := frame.focus_scope
	frame.focus_scope, _ = identity(name)
	return previous
}

request_focus :: proc(key: Key) {
	if !is_interactive() || frame.ui.menu.key != 0 { return }
	set_focus(key)
}

@(private)
set_focus :: proc(key: Key) {
	if old := frame.ui.focus; old != 0 && old != key {
		append(&frame.events, Input{target = old, action = {kind = .Blur}})
	}
	frame.ui.focus = key
}

@(private)
identity :: proc(name: string) -> (key: Key, display: string) {
	part := name
	if i := strings.index(name, "###"); i >= 0 { part = name[i:] }
	display = name
	if i := strings.index(name, "##"); i >= 0 { display = name[:i] }
	key = Key(hash.fnv64a(transmute([]byte)part, frame.seed))
	when ODIN_DEBUG {
		assert(!frame.seen[key], "duplicate UI ID: use id_scope or a ## suffix")
		frame.seen[key] = true
	}
	return
}

@(private)
restore_id :: proc(seed: u64) { frame.seed = seed }

@(private)
push_id :: proc(id: u64) -> u64 {
	old := frame.seed
	bytes := transmute([8]byte)id
	frame.seed = hash.fnv64a(bytes[:], old)
	return old
}

@(deferred_out=restore_id)
id_scope :: proc(id: u64) -> u64 { return push_id(id) }

style :: proc() -> Style { return frame.style }

@(private)
restore_style :: proc(previous: Style) { frame.style = previous }

@(deferred_out=restore_style)
style_scope :: proc(value: Style) -> Style {
	previous := frame.style
	frame.style = value
	return previous
}

end_frame :: proc() {
	assert(frame.parent == 0, "close layout scopes before end_frame")
	defer frame = nil
	resolve_layout()
	// Dismissal invalidates the rest of that batch, not the next pump's input.
	root_ui := frame.ui
	if frame.input_wait != .Paste && len(root_ui.pending) != 0 {
		u := root_ui
		for u.menu.key != 0 && u.menu_ui.menu.key != 0 { u = u.menu_ui }
		if key, ok := root_ui.resume_menu.?; ok && u.menu.key != key {
			remove_range(&root_ui.pending, 0, root_ui.pending_batch)
			root_ui.pending_batch = len(root_ui.pending)
			root_ui.resume_menu = nil
		}
		if len(root_ui.pending) != 0 { request_frame() }
	}
	paint_boxes()
	root := frame
	for frame.popup_built {
		if frame.ui.menu.modal { draw.rect(frame.boxes[0].bounds, color(.Scrim)) }
		enter_popup()
		paint_boxes()
		root.ui.cursor = frame.ui.cursor
	}
	frame = root
	paint_tooltip()
	// A view may queue a layout change while we are traversing the dock.
	if frame.input_wait != .Paste && len(root_ui.commands) != 0 { request_frame() }
}

// Inline small values; larger payloads live in the frame arena or belong to the caller.
@(private)
Paint :: union {Icon, Check_Paint, Switch_Paint, Slider_Paint, Edit_Paint, ^Choice, ^Thumb, ^Canvas, Dock_Paint, ^draw.Highlight}

@(private)
paint_boxes :: proc() {
	profile.scope(#procedure)
	when profile.ENABLED {
		start := time.tick_now()
		defer if d := root_frame().ui.metrics; d != nil {
			d.boxes += len(frame.boxes)
			d.paint += time.tick_since(start)
		}
	}
	for &b, index in frame.boxes {
		_ = index // Only the developer inspector needs the box index.
		r := b.clip
		if r.x >= r.z || r.y >= r.w { continue }
		if b.background.a == 0 && len(b.run.pieces) == 0 && b.paint == nil && .Focusable not_in b.flags { continue }
		previous, overrides := frame.tags, frame.overrides
		defer frame.tags, frame.overrides = previous, overrides
		// Selection, focus and hit testing can change after a control is built.
		if c, ok := b.paint.(^Choice); ok && c.value^ == c.option { b.tags += {.Selected} }
		if .Disabled in b.flags { b.tags += {.Disabled} }
		else if .Focusable in b.flags {
			if frame.ui.active[.MouseLeft] == b.key { b.tags += {.Active} }
			else if frame.hot == b.key { b.tags += {.Hover} }
			if frame.ui.menu.key == 0 && frame.ui.focus == b.key { b.tags += {.Focus} }
			if b.key == frame.ui.menu.anchor && (.Menu_Head in b.flags || .Branch in b.flags) { b.tags += {.Selected} }
		} else if b.auto_ink && .Focusable in frame.boxes[b.parent].flags {
			b.tags += frame.boxes[b.parent].tags & {.Hover, .Active, .Focus, .Selected}
		}
		frame.tags, frame.overrides = b.tags, b.overrides
		if b.auto_ink { b.ink = color(.Text) }
		draw.push_clip(r)
		defer draw.pop_clip()
		disabled_scope(.Disabled in b.flags)
		draw.opacity_scope(0.45 if frame.disabled else 1)
		switch p in b.paint {
		case nil: paint_box(&b)
		case ^draw.Highlight: paint_box(&b, p)
		case Icon:
			paint_box(&b)
			center := (b.bounds.xy + b.bounds.zw)/2
			if len(b.run.pieces) > 0 { center.x = b.bounds.x + b.padding.x + b.font_size/2 }
			draw.icon(p, center, b.font_size, b.ink)
		case Switch_Paint:
			paint_box(&b)
			draw_switch(&b, p.on)
		case Check_Paint:
			paint_box(&b)
			draw_mark(&b, p.checked, 3)
		case Slider_Paint: draw_slider(&b, signal_state(b.key), p.fraction)
		case Edit_Paint: draw_edit(&b, signal_state(b.key), p.draft)
		case ^Choice:
			paint_box(&b)
			if p.radio { draw_mark(&b, p.value^ == p.option, b.font_size * 0.4) }
		case ^Thumb: draw_thumb(&b, signal_state(b.key), p)
		case ^Canvas:
			// Layout changes hover and focus. Only later input or lost capture invalidates the event fold.
			state := signal_state(b.key)
			if state.active == p.input.active && p.event_count == len(frame.events) {
				p.input.hovered, p.input.focused = state.hovered, state.focused
			} else { p.input = signal(b.key) }
			p.draw(b.bounds, p.input, p.data)
		case Dock_Paint:
			draw_dock()
			when profile.ENABLED {
				// Include the dock itself, but not the floating panes above it.
				if m := frame.ui.metrics; m != nil && m.inspect != nil { m.inspect(m.data, index+1) }
			}
		}
	}
}

@(private)
resolve_layout :: proc() {
	profile.scope(#procedure)
	when profile.ENABLED {
		// A parent pass already includes its anchored menus. Keep earlier independent passes.
		d := root_frame().ui.metrics
		previous := d.layout if d != nil else time.Duration(0)
		start := time.tick_now()
		defer if d != nil { d.layout = previous + time.tick_since(start) }
	}
	layout()
	u := frame.ui
	u.box_capacity = cap(frame.boxes)
	if frame.preview { return }
	clear(&u.regions)
	u.first_pane = 0
	focus := u.focus
	u.focus, u.cursor = 0, .Arrow
	hot: Key
	for &b in frame.boxes {
		r := b.clip
		if b.key == 0 { continue }
		if (r.x >= r.z || r.y >= r.w) && !(frame.owner != nil && .Focusable in b.flags) { continue }
		append(&u.regions, Region{b.key, b.scope, r, b.bounds, b.flags, b.cursor})
		if .Pane in b.flags && u.first_pane == 0 { u.first_pane = len(u.regions) }
		if inside(r, frame.mouse) {
			hot, u.cursor = b.key, b.cursor
			if .Disabled in b.flags { hot, u.cursor = 0, .Disabled }
		}
		if b.key == focus && .Focusable in b.flags && .Disabled not_in b.flags { u.focus = focus }
	}
	for &key, button in u.active {
		if key == 0 { continue }
		r := region_for(u, key)
		if .Disabled in r.flags || r.key == 0 { key = 0 }
		else if button == .MouseLeft { u.cursor = r.cursor }
	}
	if u.menu.key != 0 {
		if !frame.popup_built { u.menu = {} }
		else if u.menu.anchor != 0 {
			r := region_for(u, u.menu.anchor)
			if r.key == 0 || .Disabled in r.flags { u.menu, frame.popup_built = {}, false }
			else if .Branch in r.flags { place_menu({r.original.z, r.original.y}) }
			else { place_menu({r.original.x, r.original.w}) }
		}
	}
	if u.menu.key == 0 { frame.hot = hot }
}

@(private)
paint_control :: proc(b: ^Box) {
	bg := b.background
	if .Focusable in b.flags && .Button in b.tags { bg = color(.Selected if .Selected in b.tags else .Button) }
	if bg.a > 0 { draw.rect(b.bounds, bg, b.radius) }
	if .Focusable in b.flags && .Focus in b.tags { draw.rect(b.bounds, color(.Border), b.radius, 1) }
}

@(private)
paint_box :: proc(b: ^Box, highlight: ^draw.Highlight = nil) {
	paint_control(b)
	if len(b.run.pieces) == 0 { return }
	pos := b.bounds.xy + b.padding + Vec{b.text_offset, 0}
	if highlight != nil { draw.highlight(pos, b.run, highlight^) }
	draw.text(pos, b.run, b.ink)
	if (pos.x < b.clip.x || pos.x + b.run.dim.x > b.clip.z + 0.5) && inside(b.clip, frame.mouse) && is_interactive() {
		frame.truncated = b
	}
}
