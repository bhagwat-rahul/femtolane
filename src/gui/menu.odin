package gui

import "core:time"
import "core:fmt"
import "core:hash"
import "core:mem"
import "draw"

// Menu heads in the same focus scope form a group. Nested heads fly out sideways.
menu_button :: proc(name: string) -> Key {
	key, display := identity(name)
	branch := frame.owner != nil
	if branch { display = fmt.tprintf("%s  ▸", display) }
	b := control_box(key, display, 0)
	if branch { b.flags += {.Branch} } else { b.flags += {.Menu_Head} }
	if branch && frame.hot == key && !frame.owner.ui.menu.keyboard && !context_menu_is_open(key) {
		open_context_menu(key, key)
	}
	open := context_menu_is_open(key) && is_interactive()
	add(b)
	return key if open else 0
}

@(private)
option_menu :: proc(key: Key, label: string, options: []string, selected: int) -> int {
	trigger := control_box(key, label, 0)
	trigger.flags += {.Dropdown}
	add(trigger)
	if !is_interactive() || !context_menu_is_open(key) { return -1 }
	context_menu(key, em(7).value)
	for option, i in options {
		b := control_box(Key(i+1), option, 0)
		if i == selected { b.flags += {.Default}; b.tags += {.Selected} }
		add(b)
		if signal(b.key).clicked {
			frame.owner.ui.menu, frame.owner.popup_built = {}, false
			request_frame()
			return i
		}
	}
	return -1
}

dropdown :: proc(name: string, options: []string, selected: ^int) -> Signal {
	key, display := identity(name)
	if 0 <= selected^ && selected^ < len(options) { display = options[selected^] }
	disabled_scope(len(options) == 0)
	s := signal(key)
	if i := option_menu(key, fmt.tprintf("%s  ▾", display), options, selected^); i >= 0 { s.changed, selected^ = i != selected^, i }
	return s
}

combo_box :: proc(name: string, d: ^Line_Edit, initial: string, options: []string) -> Edit_Signal {
	row(frame.style.width, frame.style.height, gap = 2)
	s := line_edit(name, d, initial)
	id_scope(u64(s.key))
	st := frame.style
	st.width = {}
	style_scope(st)
	disabled_scope(len(options) == 0)
	key, _ := identity("▾")
	if i := option_menu(key, "▾", options, -1); i >= 0 {
		s.value, s.changed, s.committed, s.cancelled = options[i], options[i] != initial, true, false
	}
	return s
}

// Register the candidate now; end_frame rechecks the final hit and popup owner.
tooltip_active :: proc(s: Signal) -> bool {
	if !s.hovered || s.active || s.clicked || !is_interactive() { return false }
	frame.tip_key = s.key
	u := root_frame().ui
	return u.tip_key == s.key && time.tick_diff(frame.now, u.tip_due) <= 0
}

// A preview tree uses ordinary layout and paint without registering hit regions.
@(deferred_none=leave_popup)
tooltip_scope :: proc() {
	owner := frame
	start_frame(new(UI, context.temp_allocator), root_frame().boxes[0].bounds.zw, {}, 0, preview = true, owner = owner)
	owner.tip = frame
	frame.tags += {.Pop, .Tooltip}
	frame.style.font_size = 15
	root := &frame.boxes[0]
	root.padding, root.gap, root.align = {9, 6}, 5, .Start
}

tooltip :: proc(s: Signal, text: string) {
	if text != "" && tooltip_active(s) {
		tooltip_scope()
		tooltip_run(draw.run(text, frame.style.font_size))
	}
}

// A hierarchical name can be wider than the window. Slice at glyph boundaries
// and offset each line back to the origin without copying or shaping it again.
@(private)
tooltip_run :: proc(run: draw.Run) {
	root := &frame.boxes[0]
	width := min(em(40).value, root.bounds.z - 2 * root.padding.x)
	start: f32
	for first := 0; first < len(run.pieces); {
		end := first + 1
		for end < len(run.pieces) && run.pieces[end].x - start <= width { end += 1 }
		line := run
		line.pieces = run.pieces[first:end]
		line.dim.x = run.pieces[end-1].x
		add({run = line, text_offset = -start, auto_ink = true})
		first, start = end, line.dim.x
	}
}

@(private)
paint_tooltip :: proc() {
	window := frame
	defer frame = window
	f := window
	for f.popup_built { f = f.popup }
	u := window.ui
	key := f.tip_key
	if key == 0 && f.truncated != nil {
		// Labels have no interaction key. A scrolled-in value must wait its own delay.
		key = Key(hash.fnv64a(mem.slice_to_bytes(f.truncated.run.pieces), u64(f.truncated.key) + f.seed))
	} else if key != f.hot { key = 0 }
	if key == 0 || window.blurred || window.redrawing || f.ui.active != {} || window.dock != nil && window.dock.drag != nil {
		u.tip_key = 0
		return
	}
	if u.tip_key != key {
		u.tip_key, u.tip_due = key, time.tick_add(window.now, 500*time.Millisecond)
	}
	if wait := time.tick_diff(window.now, u.tip_due); wait > 0 { request_frame(wait); return }
	if f.tip_key == 0 {
		frame = f
		tag_scope(f.truncated.tags, reset = true)
		previous := frame.overrides
		defer frame.overrides = previous
		frame.overrides = f.truncated.overrides
		tooltip_scope()
		tooltip_run(f.truncated.run)
	}
	if f.tip == nil { return }
	frame = f.tip
	measure_children(0)
	root := &frame.boxes[0]
	size := root.extent + 2 * root.padding
	for &v, i in size { v = min(v, window.boxes[0].bounds.zw[i]) }
	limit := window.boxes[0].bounds.zw - size
	p := window.mouse + Vec{12,20}
	if p.y > limit.y { p.y = window.mouse.y - size.y - 8 }
	// Keep the other choices readable when a menu has space on either side.
	if f.owner != nil {
		menu := f.boxes[0].bounds
		if menu.z + 6 <= limit.x { p = {menu.z + 6, window.mouse.y - 12} }
		else if menu.x >= size.x + 6 { p = {menu.x - size.x - 6, window.mouse.y - 12} }
	}
	for &v, i in p { v = clamp(v, 0, limit[i]) }
	r := draw.Bounds{p.x, p.y, p.x + size.x, p.y + size.y}
	root.bounds = r
	layout()
	draw.rect(r, color(.Background), 4)
	draw.rect(r, color(.Border), 4, 1)
	paint_boxes()
}

@(private)
Context_Menu :: struct {
	key, anchor: Key,
	offset, mouse: Vec,
	bounds: draw.Bounds,
	scroll: f32,
	keyboard, modal: bool,
}

// A widget anchor follows its lower left corner. Without an anchor, offset is
// a window position (for example mouse_position() for a context click).
open_context_menu :: proc(key: Key, anchor: Key = 0, offset: Vec = {}, keyboard := false, modal := false) {
	if !is_interactive() { return }
	assert(key != 0)
	assert(!modal || anchor == 0)
	u := frame.ui
	if u.menu_ui == nil { u.menu_ui = new(UI) }
	child := u.menu_ui
	clear(&child.regions)
	child^ = {regions = child.regions, box_capacity = child.box_capacity, menu_ui = child.menu_ui}
	u.menu = {key = key, anchor = anchor, offset = offset, mouse = frame.mouse, keyboard = keyboard || modal, modal = modal}
	if modal { root_frame().ui.resume_menu = key }
	u.active, u.last_click, frame.hot = {}, 0, 0
	frame.popup, frame.popup_built = nil, false
}

context_menu_is_open :: proc(key: Key) -> bool {
	return key != 0 && frame.ui.menu.key == key
}

close_context_menu :: proc() {
	f := root_frame()
	f.ui.menu = {}
	f.popup_built = false
	f.hot = hit(f.ui.regions[:], f.mouse).key
}

// A floating root shares the window and command queue, but has its own widget
// IDs, regions, focus and input. Only its UI state survives the frame arena.
@(private)
enter_popup :: proc() {
	if frame.popup != nil { frame = frame.popup; return }
	outer := frame
	start_frame(outer.ui.menu_ui, root_frame().boxes[0].bounds.zw, outer.mouse, 0, owner = outer)
	outer.popup = frame
	frame.seed = u64(outer.ui.menu.key)
}

@(private)
leave_popup :: proc() { frame = frame.owner }

@(private)
@(deferred_none=leave_popup)
popup_scope :: proc() { enter_popup() }

// Call inside an is-open guard. Ordinary row/column scopes may be active in
// the owner; the popup never contributes to their measurement or clipping.
@(deferred_out=finish_menu)
context_menu :: proc(key: Key, min_width: f32 = 0, position: Vec = {}) -> Vec {
	assert(context_menu_is_open(key) && !frame.popup_built)
	frame.popup_built = true
	enter_popup()
	m := &frame.owner.ui.menu
	if m.mouse != frame.mouse {
		m.mouse, m.keyboard = frame.mouse, false
		if .Branch in region_for(frame.ui, frame.ui.menu.anchor).flags && !menu_contains(frame.ui, frame.mouse) {
			hover := hit(frame.ui.regions[:], frame.mouse).key
			if hover != 0 && hover != frame.ui.menu.anchor { frame.ui.menu, frame.hot = {}, hover }
		}
	}
	frame.style = frame.owner.style
	frame.tags, frame.overrides = frame.owner.tags + {.Pop}, frame.owner.overrides
	frame.style.width, frame.style.height = {}, {}
	root := &frame.boxes[0]
	root.tags = frame.tags
	root.background, root.overflow = color(.Button), true
	root.spec[.X].minimum = min_width
	return position
}

@(private)
finish_menu :: proc(position: Vec) {
	assert(frame.parent == 0)
	if frame.cancel_pending {
		leave_popup()
		frame.ui.menu, frame.popup_built = {}, false
		if frame.owner != nil { frame.owner.ui.menu.keyboard = true }
		return
	}
	measure_children(0)
	root := &frame.boxes[0]
	root.extent.x = max(root.extent.x, root.spec[.X].minimum)
	// Measure natural widths before stretching controls across the popup.
	for i := root.first; i != 0; i = frame.boxes[i].next {
		b := &frame.boxes[i]
		if b.spec[.X].kind == .Content { b.spec[.X] = fill() }
	}
	leave_popup()
	if frame.popup_built && frame.ui.menu.anchor == 0 { place_menu(position) }
}

@(private)
place_menu :: proc(anchor: Vec) {
	m := &frame.ui.menu
	size := root_frame().boxes[0].bounds.zw
	parent := frame.boxes[0].bounds
	popup_scope()
	root := &frame.boxes[0]
	pos := anchor + m.offset
	extent := root.extent
	if frame.owner.owner != nil && anchor.x == parent.z && pos.x + extent.x > size.x { pos.x = parent.x - extent.x }
	if m.modal { pos = (size - extent) / 2 }
	for &v, axis in extent {
		v = min(v, size[axis])
		pos[axis] = clamp(pos[axis], 0, size[axis] - v)
	}
	m.bounds = {pos.x, pos.y, pos.x + extent.x, pos.y + extent.y}
	root.bounds = m.bounds
	m.scroll = clamp(m.scroll, 0, root.extent.y - extent.y)
	root.offset = m.scroll
	resolve_layout()
	if m.keyboard && frame.ui.focus == 0 {
		set_focus(default_target(frame.ui))
		if frame.ui.focus == 0 { route({action = {kind = .Focus, step = {1, 0}}}) }
	}
	if m.keyboard { reveal_focus(m); frame.hot = 0 }
}

// Dock buttons already have geometry during dispatch. For menus built later
// in the frame, place_menu applies the pending offset to the new layout.
@(private)
scroll_menu :: proc(m: ^Context_Menu, delta: f32) {
	m.scroll = max(0, m.scroll + delta)
	if !frame.owner.popup_built { return }
	root := &frame.boxes[0]
	m.scroll = min(m.scroll, max(0, root.extent.y - (m.bounds.w - m.bounds.y)))
	if root.offset == m.scroll { return }
	root.offset = m.scroll
	resolve_layout()
}

@(private)
reveal_focus :: proc(m: ^Context_Menu) {
	r := region_for(frame.ui, frame.ui.focus)
	if r.key == 0 { return }
	delta := min(0, r.original.y - m.bounds.y) + max(0, r.original.w - m.bounds.w)
	if delta != 0 { scroll_menu(m, delta) }
}

@(private)
menu_contains :: proc(u: ^UI, p: Vec) -> bool {
	for node := u; node.menu.key != 0; node = node.menu_ui {
		if inside(node.menu.bounds, p) { return true }
	}
	return false
}

@(private)
route_menu_trigger :: proc(i: Input) {
	flags := region_for(frame.ui, i.target).flags
	if .Menu_Head in flags && (i.clicked || i.step.y > 0) ||
	   .Branch in flags && (i.clicked || i.step.x > 0) || .Dropdown in flags && i.clicked {
		open_context_menu(i.target, i.target, keyboard = i.kind != .Release)
		root_frame().ui.resume_menu = i.target
	} else if i.clicked && frame.owner != nil && (.Editable not_in flags || .Query in flags && i.kind == .Accept) && !frame.owner.popup_built {
		// The widget may dismiss its popup during build. Dock menus already have layout.
		root_frame().ui.resume_menu = frame.owner.ui.menu.key
	} else if i.clicked && .Command in flags && frame.owner == nil {
		frame.ui.resume_menu = Key(0)
	}
}

@(private)
switch_head :: proc(r: Region, keyboard: bool) {
	if .Menu_Head not_in r.flags || .Disabled in r.flags || frame.ui.menu.anchor == r.key { return }
	set_focus(r.key)
	open_context_menu(r.key, r.key, keyboard = keyboard)
	if keyboard { frame.ui.resume_menu = r.key }
}

@(private)
capture_menu :: proc(e: Input) -> Key {
	m := &frame.ui.menu
	child := frame.ui.menu_ui
	if e.kind == .Blur {
		if !m.modal { close_context_menu(); return 0 }
		// A modal survives focus loss, but no popup keeps a pending press.
		owner := frame
		for frame.ui.menu.key != 0 {
			enter_popup()
			route(e)
		}
		frame = owner
		return 0
	}
	// Releases follow the press owner, even outside the entire menu chain.
	positioned := e.kind == .Press || e.kind == .Scroll
	if child.menu.key != 0 && !(e.kind == .Release && child.active[e.key] != 0) {
		if !positioned || menu_contains(child, e.pos) {
			popup_scope()
			capture_menu(e)
			return 0
		}
		child.menu = {}
		if inside(m.bounds, e.pos) { return 0 }
	}
	focused := region_for(child, child.focus).flags
	// Only the editor knows whether earlier events in this batch started a draft.
	// Let it consume Escape first, then dismiss the popup if it didn't.
	if e.kind == .Cancel && .Editable in focused && .Query not_in focused {
		popup_scope()
		frame.cancel_pending = true
		route(e)
		root_frame().ui.resume_menu = m.key
		return 0
	}
	horizontal := e.kind == .Navigate && e.unit == .Single && e.step.x != 0 && .Editable not_in focused
	if frame.owner != nil && (e.kind == .Cancel || horizontal && e.step.x < 0) {
		m^ = {}
		frame.owner.ui.menu.keyboard = true
		return 0
	}
	if horizontal && !(e.step.x > 0 && .Branch in focused) {
		rows := frame.ui.regions[:]
		for r, i in rows {
			if r.key != m.anchor || .Menu_Head not_in r.flags { continue }
			for j in 1..<len(rows) {
				next := rows[(i + j*int(e.step.x) + len(rows)) % len(rows)]
				if .Menu_Head in next.flags && next.scope == r.scope && .Disabled not_in next.flags {
					switch_head(next, true)
					break
				}
			}
			return 0
		}
	}
	if m.modal && positioned && !inside(m.bounds, e.pos) { return 0 }
	if e.kind == .Cancel || e.kind == .Press && !inside(m.bounds, e.pos) {
		close_context_menu()
		return 0
	}
	if e.kind == .Scale { return 0 }
	popup_scope()
	u := frame.ui
	if e.kind == .Scroll && hit(u.regions[:], e.pos, true).key == 0 {
		m.keyboard = false
		scroll_menu(m, -e.delta.y * frame.style.font_size * 2)
		return 0
	}
	i := e
	if .Query in focused && i.kind == .Focus { i.action = {kind = .Navigate, step = {0, i.step.x}} }
	if !m.modal && e.kind == .Navigate && .Editable not_in focused {
		if e.step.y != 0 { i.action = {kind = .Focus, step = {e.step.y, 0}} }
		else if e.unit == .Line || e.unit == .Whole {
			set_focus(0)
			i.action = {kind = .Focus, step = {-e.step.x, 0}}
		}
	}
	if i.kind == .Focus { m.keyboard, frame.hot = true, 0 }
	if i.kind == .Press { m.keyboard = false }
	if !m.modal && (i.kind == .Activate || i.kind == .Accept) && u.focus == 0 { set_focus(frame.hot) }
	route(i)
	if i.kind == .Focus { reveal_focus(m) }
	if i.kind == .Accept || i.kind == .Activate || i.kind == .Press && i.key == .MouseLeft { return u.focus }
	return 0
}
