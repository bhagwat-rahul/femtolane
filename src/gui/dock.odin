package gui

import "core:time"
import "../profile"
import "draw"
import "../platform"

@(private)
TAB_H :: 32
@(private)
GRIP :: 5

Dock_Tab :: struct {
	id: u64,
	kind: int,
	strip: draw.Bounds,
}

Panel :: struct {
	id: u64,
	parent: ^Panel,
	children: [dynamic]^Panel,
	axis: Axis,
	share: f32,
	tabs: [dynamic]Dock_Tab,
	active: int,
	bottom: bool,
	scroll, plus_x, strip_width: f32,
	shown: u64,
	rect, bar, content, grip: draw.Bounds,
}

Dock_Event :: struct {
	kind: enum { Duplicate, Close },
	tab, source: u64,
}

@(private)
Resize_Drag :: struct { source, neighbour: ^Panel, shares, origin: Vec }
@(private)
Tab_Drag :: struct { source: ^Panel, slot: int, origin: Vec, moving: bool }
@(private)
Close_Drag :: struct { source: ^Panel, slot: int, bounds: Vec }
@(private)
Middle_Drag :: struct { source: ^Panel, slot: int }

Dock :: struct {
	names: []string,
	widths: [dynamic]f32,
	title_scale: f32,
	root, focus, zoom: ^Panel,
	pool, visible: [dynamic]^Panel,
	next_id: u64,
	menu_target: u64,
	// Replay in order: a copy may itself be duplicated or closed in this pump.
	events: [dynamic]Dock_Event,
	drag: union {Resize_Drag, Tab_Drag, Close_Drag, Middle_Drag},
	last_grip: ^Panel,
	last_press: time.Tick,
}

begin_dock_frame :: proc(d: ^Dock, controls: ^UI, size: Vec, w: ^platform.Window, bounds: draw.Bounds, theme: ^Theme = nil) {
	profile.scope(#procedure)
	scale := w.scale * ui_scale(controls)
	if d.title_scale != 0 && d.title_scale != scale { clear(&d.widths) }
	d.title_scale = scale
	start_frame(controls, size, w.mouse / scale, len(w.events), theme = theme)
	frame.redrawing = w.redrawing
	frame.dock, frame.dock_bounds = d, bounds
	clear(&d.events)
	layout_dock(d, bounds)
	if context_menu_is_open(DOCK_MENU) { build_dock_menu(d) }
	if w.redrawing { return }
	route_events(w)
	if d.drag != nil {
		drag_dock(d, frame.mouse, false)
		if _, resizing := d.drag.(Resize_Drag); resizing { layout_dock(d, bounds) }
	}
}

// The application supplies the tab titles and builds its starting layout from the root.
reset_dock :: proc(d: ^Dock, names: []string) -> ^Panel {
	if d.root != nil { recycle_tree(d, d.root) }
	clear(&d.visible)
	clear(&d.events)
	clear(&d.widths)
	d^ = {names = names, pool = d.pool, visible = d.visible, events = d.events, next_id = d.next_id, widths = d.widths}
	d.root = new_panel(d)
	d.focus = d.root
	return d.root
}

// Nodes live in the workspace arena. Reuse their tab and child buffers on removal.
@(private)
new_panel :: proc(d: ^Dock) -> ^Panel {
	p := pop(&d.pool) if len(d.pool) > 0 else new(Panel)
	d.next_id += 1
	p.id = d.next_id
	p.share = 1
	return p
}

@(private)
recycle_tree :: proc(d: ^Dock, p: ^Panel) {
	for child in p.children { recycle_tree(d, child) }
	recycle_panel(d, p)
}

@(private)
recycle_panel :: proc(d: ^Dock, p: ^Panel) {
	if d.last_grip == p { d.last_grip = nil }
	clear(&p.tabs)
	clear(&p.children)
	p^ = {tabs = p.tabs, children = p.children}
	append(&d.pool, p)
}

add_tab :: proc(d: ^Dock, p: ^Panel, tab: Dock_Tab, slot: int) {
	d.next_id += 1
	t := tab
	t.id = d.next_id
	if tab.id != 0 { append(&d.events, Dock_Event{.Duplicate, t.id, tab.id}) }
	inject_at(&p.tabs, slot, t)
	p.active, d.focus = slot, p
}

show_view :: proc(d: ^Dock, view: int) {
	for p in d.visible {
		for t, j in p.tabs {
			if t.kind == view { p.active, d.focus = j, p; return }
		}
	}
	add_tab(d, d.focus, {kind = view}, len(d.focus.tabs))
}

@(private)
child_index :: proc(p: ^Panel) -> int {
	for c, i in p.parent.children { if c == p { return i } }
	panic("detached panel")
}

@(private)
replace_panel :: proc(d: ^Dock, old, replacement: ^Panel) {
	if old == d.root { d.root = replacement }
	else { old.parent.children[child_index(old)] = replacement }
	if d.zoom == old { d.zoom = replacement }
	replacement.parent, replacement.share = old.parent, old.share
}

// RAD SplitPanel: an insertion shares the whole row; only a perpendicular split halves a pane.
split_panel :: proc(d: ^Dock, target: ^Panel, axis: Axis, after: bool) -> ^Panel {
	p := new_panel(d)
	p.bottom = target.bottom && axis == .X
	group := target.parent
	if group == nil || group.axis != axis || target == d.zoom {
		group = new_panel(d)
		group.axis = axis
		replace_panel(d, target, group)
		target.parent, target.share = group, 1
		append(&group.children, target)
	}
	n := f32(len(group.children))
	for c in group.children { c.share *= n/(n+1) }
	p.parent, p.share = group, 1/(n+1)
	inject_at(&group.children, child_index(target) + int(after), p)
	d.focus = p
	return p
}

@(private)
close_panel :: proc(d: ^Dock, p: ^Panel) {
	group := p.parent
	if group == nil { return }
	for t in p.tabs { append(&d.events, Dock_Event{kind = .Close, tab = t.id}) }
	if d.zoom == p { d.zoom = nil }
	i := child_index(p)
	ordered_remove(&group.children, i)
	if d.focus == p {
		d.focus = group.children[max(0, i-1)]
		for len(d.focus.children) > 0 { d.focus = d.focus.children[0] }
	}
	if len(group.children) == 1 {
		keep := group.children[0]
		outer := group.parent
		// Collapse adjacent runs on the same axis without changing their pixel proportions.
		if outer != nil && len(keep.children) > 0 && outer.axis == keep.axis && d.zoom != group && d.zoom != keep {
			at := child_index(group)
			ordered_remove(&outer.children, at)
			for c, j in keep.children {
				c.parent, c.share = outer, group.share*c.share
				inject_at(&outer.children, at+j, c)
			}
			recycle_panel(d, keep)
		} else { replace_panel(d, group, keep) }
		recycle_panel(d, group)
	} else {
		total: f32
		for c in group.children { total += c.share }
		for c in group.children { c.share /= total }
	}
	recycle_panel(d, p)
}

@(private)
close_tab :: proc(d: ^Dock, p: ^Panel, slot: int) {
	append(&d.events, Dock_Event{kind = .Close, tab = p.tabs[slot].id})
	detach_tab(p, slot)
}

@(private)
detach_tab :: proc(p: ^Panel, slot: int) {
	ordered_remove(&p.tabs, slot)
	if slot < p.active { p.active -= 1 }
	p.active = clamp(p.active, 0, max(0, len(p.tabs)-1))
}

@(private)
Drop :: struct {
	target: ^Panel,
	slot: int,
	axis: Axis,
	split, after, insert, boundary: bool,
	rect: draw.Bounds,
}

@(private)
move_tab :: proc(d: ^Dock, src: ^Panel, old: int, drop: Drop) {
	dst, slot := drop.target, drop.slot
	if dst == nil { return }
	if drop.split {
		dst = split_panel(d, dst, drop.axis, drop.after)
		slot = 0
	} else if src == dst {
		if slot > old { slot -= 1 }
		if slot == old { return }
		dst.shown = 0 // Reordering moves the active tab without changing its ID.
	}
	t := src.tabs[old]
	detach_tab(src, old)
	inject_at(&dst.tabs, slot, t)
	dst.active, d.focus = slot, dst
	if src != dst {
		src.active = 0
		if len(src.tabs) == 0 && src != drop.target { close_panel(d, src) }
	}
}

@(private)
layout_panel :: proc(d: ^Dock, p: ^Panel, r: draw.Bounds) {
	append(&d.visible, p)
	p.rect, p.bar, p.content, p.grip = r, r, r, {}
	if p.bottom { p.bar.y = max(r.y, r.w-TAB_H); p.content.w = p.bar.y }
	else { p.bar.w = min(r.w, r.y+TAB_H); p.content.y = p.bar.w }
	if len(p.children) == 0 { layout_strip(d, p); return }
	a := int(p.axis)
	pos := r[a]
	span := max(0, r[a+2]-pos - GRIP*f32(len(p.children)-1))
	for c, j in p.children {
		last := j == len(p.children)-1
		cr := r
		cr[a] = pos
		cr[a+2] = r[a+2] if last else min(r[a+2], pos+span*c.share)
		layout_panel(d, c, cr)
		if !last {
			pos = min(r[a+2], cr[a+2]+GRIP)
			c.grip = r
			c.grip[a], c.grip[a+2] = cr[a+2], pos
		}
	}
}

@(private)
layout_dock :: proc(d: ^Dock, bounds: draw.Bounds) {
	if len(d.widths) == 0 {
		for title in d.names { append(&d.widths, draw.run(title, DEFAULT_FONT_SIZE).dim.x) }
	}
	clear(&d.visible)
	layout_panel(d, d.zoom if d.zoom != nil else d.root, bounds)
}
