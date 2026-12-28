package gui

import "core:fmt"
import "../profile"
import "draw"
import "search"

divider :: proc() {
	d := frame.boxes[frame.parent].axis
	b := Box{background = color(.Border)}
	b.spec[d], b.spec[OTHER_AXIS[d]] = px(1), fill()
	add(b)
}

// Highlight ranges borrow frame storage through painting.
label :: proc(value: string, ink: Maybe(draw.Color) = nil, size: Maybe(f32) = nil, ranges: [][2]int = nil, tags: Tags = {}) {
	tag_scope(tags)
	st := frame.style
	b := Box{run = draw.run(value, size.? or_else st.font_size), auto_ink = ink == nil, ink = ink.? or_else draw.Color{}, spec = {.X = st.width, .Y = st.height}}
	if len(ranges) != 0 {
		b.paint = new_clone(draw.Highlight{ranges, color(.Match)}, context.temp_allocator)
	}
	add(b)
}

// Cursor and mark address the filtered list. The application receives a source index.
search_list :: proc(name: string, query: ^search.Query, names: []string, hits: []int,
                    scroll: ^Scroll, selection: ^Selection, size: Vec, row_height: f32) -> int {
	profile.scope(#procedure)
	rows := scroll_list(name, scroll, size, len(hits), row_height, selection)
	st := frame.style
	for i in rows.first..<rows.end {
		tag_scope({.Selected} if i == selection.cursor else {})
		row(fill(), padding = {st.padding.x, 0}, background = color(.Selected) if i == selection.cursor else {})
		text := names[hits[i]]
		label(text, ranges = search.ranges(query, text))
	}
	if selection.cursor < 0 || selection.cursor >= len(hits) { return -1 }
	return hits[selection.cursor]
}

// A single clickable region with ordinary layout inside it. Keyboard focus stays on the query.
@(deferred_none=leave)
result_row :: proc(name: string, selected: bool) -> Signal {
	key, _ := identity(name)
	s := signal(key)
	b := Box{key = key, axis = .X, cursor = .Hand, padding = {12, 0}, gap = 10, spec = {.X = fill(), .Y = {}}}
	if selected { b.background = color(.Selected) }
	else if s.hovered { b.background = color(.Border, {.Hover}) }
	frame.parent = add(b)
	return s
}

button :: proc(name: string, default_action := false) -> Signal {
	disabled_scope(default_action && frame.invalid_form)
	key, display := identity(name)
	b := control_box(key, display, 0)
	if default_action { b.flags += {.Default} }
	add(b)
	return signal(key)
}

// Only the row participates in focus and hit testing.
menu_item :: proc(name, shortcut: string, icon: Maybe(Icon) = nil) -> Signal {
	key, display := identity(name)
	add_menu_item(key, display, shortcut, icon)
	return signal(key)
}

@(private)
add_menu_item :: proc(key: Key, display, shortcut: string, icon: Maybe(Icon) = nil) {
	tag_scope({.Button})
	b := control_box(key, "", 0)
	b.axis, b.gap = .X, 7
	frame.parent = add(b)
	defer leave()
	if glyph, ok := icon.?; ok {
		add({paint = glyph, auto_ink = true, font_size = b.font_size, extent = {b.font_size, b.font_size}})
	}
	label(display)
	if shortcut != "" {
		spacer()
		label(shortcut, size = 15, tags = {.Weak})
	}
}

icon_button :: proc(icon: Icon, name: string, compact := false) -> Signal {
	key, display := identity(name)
	if compact { display = "" }
	b := control_box(key, display, 0)
	b.paint = icon
	if display == "" {
		b.extent = {b.font_size, b.font_size}
		b.padding.x = b.padding.y
	} else { b.text_offset = b.font_size + 6 }
	add(b)
	return signal(key)
}

toggle :: proc(name: string, value: ^bool) -> Signal { return control(name, value, .Toggle) }
checkbox :: proc(name: string, value: ^bool) -> Signal { return control(name, value, .Check) }
toggle_switch :: proc(name: string, value: ^bool) -> Signal { return control(name, value, .Switch) }
tree_node :: proc(name: string, open: ^bool, depth := 0) -> Signal { return control(name, open, .Tree, depth) }

@(private)
control_box :: proc(key: Key, text: string, depth: int) -> Box {
	st := frame.style
	return {key = key, flags = {.Focusable}, tags = {.Button}, cursor = .Hand, run = draw.run(text, st.font_size), font_size = st.font_size, padding = st.padding,
	        text_offset = f32(depth) * st.font_size, auto_ink = true, radius = st.radius, spec = {.X = st.width, .Y = st.height}}
}

@(private)
control :: proc(name: string, selected: ^bool, kind: enum {Toggle, Check, Switch, Tree}, depth := 0) -> Signal {
	key, display := identity(name)
	s := signal_state(key)
	old := selected^
	i := 0
	for e in next_event(&s, &i) {
		if e.clicked { selected^ = !selected^ }
		if kind == .Tree && e.kind == .Navigate && e.unit == .Single && e.step.x != 0 {
			selected^ = e.step.x > 0
		}
	}
	s.changed = old != selected^
	on := selected^
	if kind == .Tree { display = fmt.tprintf("%s %s", "−" if on else "+", display) }
	b := control_box(key, display, depth)
	if on { b.tags += {.Selected} }
	if kind == .Switch {
		b.text_offset = 1.8 * b.font_size + 7
		b.paint = Switch_Paint{on}
	} else if kind == .Check {
		b.text_offset += b.font_size + 5
		b.paint = Check_Paint{on}
	}
	add(b)
	return s
}

// Keep the group's value alive through end_frame so all rows paint the final choice.
radio :: proc(name: string, value: ^int, option: int) -> Signal { return choice(name, value, option, true, 0) }
selectable :: proc(name: string, value: ^int, option: int, depth := 0) -> Signal { return choice(name, value, option, false, depth) }

@(private)
Choice :: struct { value: ^int, option: int, radio: bool }

@(private)
choice :: proc(name: string, value: ^int, option: int, radio_button: bool, depth: int) -> Signal {
	key, display := identity(name)
	s := signal(key)
	// Siblings build in layout order. The last activation of their shared value wins.
	if s.clicked {
		#reverse for &e in frame.events {
			if e.claimed_by == value { break }
			if e.target != key || !e.clicked || e.kind == .Release && e.key != .MouseLeft { continue }
			e.claimed_by = value
			s.changed, value^ = value^ != option, option
			break
		}
	}
	b := control_box(key, display, depth)
	if radio_button { b.text_offset += b.font_size + 5 }
	b.paint = new_clone(Choice{value, option, radio_button}, context.temp_allocator)
	add(b)
	return s
}

@(private)
Switch_Paint :: struct { on: bool }

@(private)
draw_switch :: proc(b: ^Box, on: bool) {
	r := b.font_size * 0.45
	x, y := b.bounds.x + b.padding.x, (b.bounds.y+b.bounds.w)/2
	draw.rect({x,y-r,x+4*r,y+r}, color(.Accent if on else .TextWeak), r)
	x += 2*r if on else 0
	draw.rect({x+2,y-r+2,x+2*r-2,y+r-2}, color(.OnAccent) if on else color(.Panel), r)
}

@(private)
Check_Paint :: struct { checked: bool }

@(private)
draw_mark :: proc(b: ^Box, on: bool, radius: f32) {
	d := b.font_size * 0.8
	x := b.bounds.x + b.padding.x
	y := (b.bounds.y + b.bounds.w) * 0.5
	box := draw.Bounds{x, y - d/2, x + d, y + d/2}
	draw.rect(box, b.ink, radius, 1)
	if on { draw.rect(box + draw.Bounds{3, 3, -3, -3}, color(.Accent), radius) }
}

@(private)
track :: proc(r: draw.Bounds) -> (left, right: f32) {
	inset := min(9, (r.z - r.x) / 2)
	return r.x + inset, r.z - inset
}

@(private)
slide :: proc(r: draw.Bounds, x: f32, value: ^int, low, high: int) {
	left, right := track(r)
	if right > left {
		t := clamp((x - left) / (right - left), 0, 1)
		value^ = low + int(t * f32(high - low) + 0.5)
	}
}

slider :: proc(name: string, value: ^int, low, high: int) -> Signal {
	assert(low <= high)
	key, _ := identity(name)
	s := signal_state(key)
	v := clamp(value^, low, high)
	i := 0
	for e in next_event(&s, &i) {
		if e.kind == .Release { slide(e.bounds, e.pos.x, &v, low, high) }
		if e.kind != .Navigate || e.unit != .Single { continue }
		if v > low && e.step.x < e.step.y { v -= 1 }
		if v < high && e.step.x > e.step.y { v += 1 }
	}
	if s.active { slide(frame.ui.active_bounds, frame.mouse.x, &v, low, high) }
	if is_interactive() { s.changed, value^ = v != value^, v }
	st := frame.style
	fraction := f32(v - low) / f32(max(1, high - low))
	add({key = key, flags = {.Focusable}, cursor = .Resize_X, paint = Slider_Paint{fraction}, radius = st.radius,
	     ink = color(.Border), extent = {8 * st.font_size, st.font_size + 2 * st.padding.y},
	     spec = {.X = st.width, .Y = st.height}})
	return s
}

@(private)
Slider_Paint :: struct { fraction: f32 }

@(private)
draw_slider :: proc(b: ^Box, s: Signal, fraction: f32) {
	paint_box(b)
	left, right := track(b.bounds)
	x := left + (right - left) * fraction
	y := (b.bounds.y + b.bounds.w) * 0.5
	draw.rect({left, y - 2, right, y + 2}, b.ink, 2)
	accent := color(.Accent)
	draw.rect({left, y - 2, x, y + 2}, accent, 2)
	d := f32(7) if s.hovered || s.active else f32(5)
	draw.rect({x - d, y - d, x + d, y + d}, accent, d)
}

Draw :: #type proc(bounds: draw.Bounds, input: Signal, data: rawptr)
@(private)
Canvas :: struct { draw: Draw, data: rawptr, input: Signal, event_count: int }

// Runs after layout with a clipped surface. Caller data must survive through end_frame.
canvas :: proc(name: string, draw: Draw, data: rawptr = nil, width := FILL, height := FILL, cursor: Cursor = .Arrow) -> Signal {
	key, _ := identity(name)
	s := signal(key)
	b := Box{key = key, spec = {.X = width, .Y = height}, cursor = cursor}
	if draw != nil { b.paint = new_clone(Canvas{draw, data, s, len(frame.events)}, context.temp_allocator) }
	add(b)
	return s
}
