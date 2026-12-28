#+private
package gui

import "core:mem/virtual"
import "core:testing"
import "draw"
import "../platform"

test_titles := [?]string{"First", "Second", "Third"}

test_dock :: proc() -> Dock {
	d: Dock
	left := reset_dock(&d, test_titles[:])
	append(&d.widths, 50, 60, 50)
	right := split_panel(&d, left, .X, true)
	left.share, right.share = 0.26, 0.74
	bottom := split_panel(&d, left, .Y, true)
	left.share, bottom.share = 0.35, 0.65
	add_tab(&d, left, {kind = 0}, 0)
	add_tab(&d, bottom, {kind = 1}, 0)
	add_tab(&d, right, {kind = 2}, 0)
	return d
}

test_input :: proc(d: ^Dock, w: ^platform.Window, bounds: draw.Bounds) {
	u: UI
	begin_dock_frame(d, &u, bounds.zw, w, bounds)
	end_frame()
}

@(test)
test_active_tab_visibility :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	d: Dock
	p := reset_dock(&d, test_titles[:])
	for i in 0..<6 { add_tab(&d, p, {kind = 0}, i) }
	w := platform.Window{focused = true, scale = 1}
	test_input(&d, &w, {0, 44, 900, 240})
	narrow := draw.Bounds{0, 44, 240, 240}
	test_input(&d, &w, narrow)
	active := p.tabs[5].strip
	testing.expect(t, active.x >= p.bar.x && active.z <= strip_end(p, true))
	// The same tab wraps to the opposite end without changing the strip width.
	id := p.tabs[5].id
	for key in ([]platform.Button{.PageDown, .PageUp}) {
		w.events = events(press(key, mods = {.Ctrl, .Shift}))
		test_input(&d, &w, narrow)
		testing.expect_value(t, p.active, 0 if key == .PageDown else 5)
		tab := p.tabs[p.active]
		testing.expect(t, tab.id == id && tab.strip.x >= p.bar.x && tab.strip.z <= strip_end(p, true))
	}
	// Scrolling back to earlier tabs must survive the next layout.
	w.events = events({kind = .Scroll, pos = {40, 55}, delta = {0, 20}})
	test_input(&d, &w, narrow)
	w.events = nil
	test_input(&d, &w, narrow)
	testing.expect_value(t, p.tabs[0].strip.x, p.bar.x)
}

@(test)
test_view_command_lifetime :: proc(t: ^testing.T) {
	test_draw_scope()
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	d := test_dock()
	w := platform.Window{focused = true, scale = 1}
	u: UI
	for i := 0; i < 4; i += 1 {
		// A resize inside the pump must leave the previous view's command queued.
		w.redrawing = i == 1
		begin_dock_frame(&d, &u, {1024, 720}, &w, {0, 44, 1024, 720})
		testing.expect_value(t, len(d.focus.tabs), 1 if i <= 1 else 0)
		dispatch_commands()
		end_dock_frame(&i, proc(step: ^int, tab: Dock_Tab, _: Vec) {
			if step^ == 0 && tab.kind == 2 { queue_command({id = .CloseTab}) }
		})
		testing.expect_value(t, u.deadline != {}, i <= 1)
	}
}

@(test)
test_pane_capture :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	d: Dock
	p := reset_dock(&d, test_titles[:])
	for i in 0..<6 { add_tab(&d, p, {kind = 0}, i) }
	p.active = 0
	u: UI
	point, gap := Vec{40, 55}, Vec{6, 55}
	w := platform.Window{focused = true, scale = 1, mouse = gap}
	clicked := false
	Step :: enum { Show, Gap, Release, Wheel, Click, Hide, Scroll_Tab, Drag }
	for step in Step {
		w.events = nil
		switch step {
		case .Show, .Hide:
		case .Gap: w.events = events(press(.MouseLeft, gap))
		case .Release: w.events = events(release(gap))
		case .Wheel, .Scroll_Tab: w.events = events({kind = .Scroll, pos = gap, delta = {0, -1}})
		case .Click: w.events = events(press(.MouseLeft, point), release(point))
		case .Drag: w.events = events(press(.MouseLeft, point))
		}
		begin_dock_frame(&d, &u, {320,240}, &w, {0,44,320,240})
		testing.expect_value(t, d.drag != nil, step == .Drag)
		testing.expect_value(t, p.scroll > 0, step >= .Scroll_Tab)
		end_dock_frame(&clicked, proc(_: ^bool, _: Dock_Tab, _: Vec) {}, proc(hit: ^bool, _: Vec) {
			if hit^ { return }
			pane({0,44,120,150}, name = "Tools")
			row(fill(), px(40), padding = {12, 0})
			hit^ = button("Capture").clicked
		})
		testing.expect_value(t, clicked, step >= .Click)
		if step == .Show { testing.expect_value(t, u.cursor, .Arrow) }
		if step == .Hide { testing.expect_value(t, u.cursor, .Hand) }
		testing.expect(t, u.deadline == {})
	}
}

@(test)
test_dock_menu_shortcuts :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	d := test_dock()
	u: UI
	w := platform.Window{focused = true, scale = 1}
	width: f32
	for binding, i in ([?]string{`{}`, `{"Ctrl+Shift+F6":"CloseTab"}`, `{"Ctrl+Shift+F6":"ClosePanel"}`}) {
		testing.expect_value(t, configure_keys(&u, binding), "")
		w.events = events(press(.T, mods = {.Ctrl, .Alt}))
		begin_dock_frame(&d, &u, {1024,720}, &w, {0,44,1024,720})
		end_frame()
		measured := u.menu.bounds.z - u.menu.bounds.x
		if i == 0 { width = measured } else { testing.expect(t, measured > width) }
		w.events = events(press(.Escape))
		begin_dock_frame(&d, &u, {1024,720}, &w, {0,44,1024,720})
		end_frame()
	}
}

@(test)
test_dock_menu_lifetime :: proc(t: ^testing.T) {
	test_draw_scope()
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	d := test_dock()
	u: UI
	w := platform.Window{focused = true, scale = 1}
	bounds := draw.Bounds{0, 44, 1024, 720}
	p := d.focus
	w.events = events(press(.T, mods = {.Ctrl}), press(.Down))
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	x := u.menu.bounds.x
	testing.expect(t, x == p.plus_x && u.menu.bounds.y == p.bar.w)
	end_frame()
	bounds.z = 800
	w.events = nil
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	testing.expect(t, u.menu.bounds.x == p.plus_x && p.plus_x != x)
	end_frame()
	w.events = events(press(.Enter))
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	end_frame()
	testing.expect(t, len(p.tabs) == 2 && p.tabs[p.active].kind == 1)
	// An outside press dismisses without starting a drag on a different tab.
	outside := center(d.root.children[0].children[0].tabs[0].strip)
	w.events = events(press(.T, mods = {.Ctrl}), press(.MouseLeft, outside))
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	end_frame()
	testing.expect(t, u.menu.key == 0 && d.drag == nil && d.focus == p)
	w.events = events(press(.T, mods = {.Ctrl, .Alt}))
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	end_frame()
	close_tab(&d, p, p.active)
	w.events = events(press(.Enter))
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	end_frame()
	testing.expect(t, u.menu.key == 0 && len(p.tabs) == 1 && len(d.events) == 0)
	// Duplicate the copy, then close its source before the workspace sees the batch.
	original := p.tabs[0].id
	menu := press(.T, mods = {.Ctrl, .Alt})
	w.events = events(menu, press(.Enter), menu, press(.Enter), press(.Tab, mods = {.Ctrl, .Shift}), press(.W, mods = {.Ctrl}))
	test_input(&d, &w, bounds)
	testing.expect_value(t, len(p.tabs), 2)
	testing.expect_value(t, len(d.events), 3)
	if len(d.events) != 3 || len(p.tabs) != 2 { return }
	middle := d.events[0].tab
	testing.expect_value(t, d.events[0], Dock_Event{.Duplicate, middle, original})
	testing.expect_value(t, d.events[1], Dock_Event{.Duplicate, p.tabs[1].id, middle})
	testing.expect_value(t, d.events[2], Dock_Event{.Close, middle, 0})
	// Only two rows fit. End must reveal the final action before a mouse press.
	bounds.w = 64
	w.events = events(menu, press(.End))
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	end_frame()
	testing.expect(t, u.menu.bounds.y == 0 && u.menu.bounds.w == 64)
	last := center(region_for(u.menu_ui, u.menu_ui.focus).bounds)
	testing.expect(t, inside(u.menu.bounds, last))
	w.events = events(press(.MouseLeft, last), release(last))
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	end_frame()
	testing.expect(t, u.menu.key == 0 && len(d.events) == 2 && d.focus != p)
}

@(test)
test_dock_event_capture :: proc(t: ^testing.T) {
	test_draw_scope()
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	d := test_dock()
	u: UI
	w := platform.Window{focused = true, scale = 1}
	bounds := draw.Bounds{0, 44, 1024, 720}
	value := 0
	for i in 0..<2 {
		if i == 1 {
			tab := center(d.focus.tabs[0].strip)
			first := tab + Vec{10, DEFAULT_FONT_SIZE}
			w.events = events(press(.MouseRight, tab), press(.Tab), press(.Right),
			                  press(.MouseLeft, first), release(first),
			                  press(.Tab, mods = {.Ctrl}), press(.Tab), press(.Right), press(.Right))
		}
		begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
		slider("range", &value, 0, 10)
		end_frame()
	}
	testing.expect_value(t, value, 2)
	testing.expect(t, u.menu.key == 0 && len(d.focus.tabs) == 2 && d.focus.active == 0)
	testing.expect(t, len(d.events) == 1 && d.events[0] == Dock_Event{.Duplicate, d.focus.tabs[1].id, d.focus.tabs[0].id})
	// Only the arrow following Escape should reach the previously focused slider.
	w.events = events(press(.T, mods = {.Ctrl}), press(.Right), press(.Escape), press(.Right))
	begin_dock_frame(&d, &u, bounds.zw, &w, bounds)
	slider("range", &value, 0, 10)
	end_frame()
	testing.expect_value(t, value, 3)
	first := d.focus.tabs[0].id
	w.events = events(press(.PageDown, mods = {.Ctrl, .Shift}), press(.W, mods = {.Command}))
	test_input(&d, &w, bounds)
	testing.expect(t, len(d.focus.tabs) == 2 && d.focus.active == 1 && d.focus.tabs[1].id == first)
	// With two tabs forward and backward traversal are indistinguishable.
	add_tab(&d, d.focus, {kind = 1}, 2)
	w.events = events(press(.Tab, mods = {.Ctrl, .Shift}))
	test_input(&d, &w, bounds)
	testing.expect(t, d.focus.active == 1 && d.focus.tabs[1].id == first)
	// The settings button moves to the clicked panel in the same frame.
	previous, next := d.focus, d.root.children[0].children[1]
	previous_x, next_x := previous.plus_x, next.plus_x
	pt := center(next.content)
	w.events = events(press(.MouseLeft, pt), release(pt))
	test_input(&d, &w, bounds)
	testing.expect(t, d.focus == next && previous.plus_x < previous_x && next.plus_x > next_x)
	toggle_zoom(&d)
	reset_dock(&d, test_titles[:])
	testing.expect(t, d.zoom == nil && d.root == d.focus && len(d.pool) == 4)
}

@(test)
test_dock_siblings :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	d := test_dock()
	left, right := d.root.children[0], d.focus
	middle := split_panel(&d, right, .X, false)
	testing.expect(t, len(d.root.children) == 3 && d.root.children[1] == middle)
	testing.expect(t, abs(left.share-0.17333333) < 0.00001 && abs(right.share-0.49333333) < 0.00001)
	bottom := split_panel(&d, middle, .Y, true)
	testing.expect(t, middle.share == 0.5 && bottom.share == 0.5)
	inner := split_panel(&d, bottom, .X, true)
	close_panel(&d, middle)
	testing.expect(t, len(d.root.children) == 4 && inner.parent == d.root && d.root.children[2] == inner)
	testing.expect(t, abs(inner.share-1.0/6.0) < 0.00001)
	toggle_zoom(&d)
	split_panel(&d, inner, .Y, true)
	toggle_zoom(&d)
	testing.expect(t, d.zoom == nil)
}

@(test)
test_dock_drag_and_close :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	context.temp_allocator = context.allocator
	d := test_dock()
	bounds := draw.Bounds{0,44,1024,720}
	right := d.focus
	w := platform.Window{focused = true, scale = 2}
	test_input(&d, &w, bounds)
	view := d.root.children[0].children[1].tabs[0]
	start := center(view.strip)
	destination := center(right.rect)
	w.events, w.mouse = events(press(.MouseLeft, start)), (start + Vec{10,0}) * w.scale
	test_input(&d, &w, bounds)
	testing.expect(t, !d.drag.(Tab_Drag).moving)
	w.events, w.mouse = {}, destination * w.scale
	test_input(&d, &w, bounds)
	testing.expect(t, d.drag.(Tab_Drag).moving)
	w.events = events(release(destination))
	test_input(&d, &w, bounds)
	testing.expect(t, d.focus == right && right.active == 1 && right.tabs[1].id == view.id)
	testing.expect(t, len(d.events) == 0)
	testing.expect(t, d.root.children[0].tabs[0].kind == 0)
	// A drop away from the explicit sites uses the nearest insertion point.
	before := right.content.xy + (right.content.zw - right.content.xy) * Vec{0.02, 0.25}
	w.events = events(press(.MouseLeft, center(right.tabs[1].strip)), release(before))
	test_input(&d, &w, bounds)
	testing.expect(t, right.tabs[0].id == view.id && right.tabs[0].kind == view.kind)
	closed := d.root.children[0].tabs[0].id
	tab := center(d.root.children[0].tabs[0].strip)
	w.events = events(press(.MouseMiddle, tab), release(tab, .MouseMiddle))
	test_input(&d, &w, bounds)
	testing.expect(t, len(d.events) == 1 && d.events[0] == Dock_Event{.Close, closed, 0})
	testing.expect(t, len(d.root.children) == 2 && len(d.focus.tabs) == 0)
	w.events = events(press(.MouseLeft, center(d.focus.content)))
	test_input(&d, &w, bounds)
	testing.expect(t, d.root == right && d.focus == right)
	add_tab(&d, right, right.tabs[0], 1)
	testing.expect(t, len(d.events) == 1 && d.events[0] == Dock_Event{.Duplicate, right.tabs[1].id, view.id} && right.tabs[1].id != view.id)
	// Focusing an inactive pane adds the settings button and shifts the close button.
	// A release at the original position must still close the pressed tab.
	d = test_dock()
	left := d.root.children[0].children[0]
	w.events = nil
	test_input(&d, &w, bounds)
	pt := center(tab_parts(left.tabs[0].strip, false).close)
	w.events = events(press(.MouseLeft, pt), release(pt, .MouseMiddle))
	test_input(&d, &w, bounds)
	testing.expect(t, d.focus == left && len(left.tabs) == 1)
	w.events = events(release(pt))
	test_input(&d, &w, bounds)
	testing.expect(t, len(left.tabs) == 0 && d.drag == nil)
}

@(test)
test_dock_resize_and_sites :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	context.temp_allocator = context.allocator
	d := test_dock()
	bounds := draw.Bounds{0,44,1024,720}
	l, r := d.root.children[0], d.focus
	w := platform.Window{focused = true, scale = 1, mouse = {1200,100}}
	test_input(&d, &w, bounds)
	w.events = events(press(.MouseLeft, center(l.grip)))
	test_input(&d, &w, bounds)
	testing.expect(t, abs(r.rect.z-r.rect.x-50) < 0.001)
	w.events = events(press(.Escape))
	test_input(&d, &w, bounds)
	testing.expect(t, l.share == 0.26 && r.share == 0.74)
	drag := Tab_Drag{source = r, moving = true}
	site, _ := drop_at(&d, center(l.grip), drag)
	testing.expect(t, site.boundary && site.target == r && site.axis == .X && !site.after)
	site, _ = drop_at(&d, {647,459}, drag)
	testing.expect(t, !site.boundary && site.split && site.target == r && site.axis == .Y && site.after)
	move_tab(&d,r,0,site)
	testing.expect(t, len(r.tabs) == 0 && r.parent == d.focus.parent && d.focus.tabs[0].kind == 2)
}
