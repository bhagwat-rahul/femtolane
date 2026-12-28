#+private
package gui

import "core:mem/virtual"
import "core:testing"
import "draw"
import "../platform"

@(test)
test_preview_preserves_view_state :: proc(t: ^testing.T) {
	test_draw_scope()
	state := Scroll{offset = 1900}
	selection := Selection{110, 105}
	value := 120
	preview: UI
	defer delete(preview.regions)
	start_frame(&preview, {300, 400}, {}, 0, preview = true)
	{
		r := scroll_list("list", &state, {298, 367}, 100, 20, &selection)
		testing.expect_value(t, r, Row_Range{81, 100})
	}
	slider("value", &value, 0, 100)
	end_frame()
	testing.expect_value(t, state.offset, 1900)
	testing.expect_value(t, selection, Selection{110, 105})
	testing.expect_value(t, value, 120)
}

@(test)
test_scroll_window :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 1, focused = true}
	cases := [?]struct { count: int, offset: f64, expected: Row_Range }{
		{0, 75, {}}, {2, 9, {0,2}}, {100, 0, {0,40}}, {2_000_000, 0, {0,40}},
		{2_000_000, 36_000_000.5, {1_500_000,1_500_041}}, {2_000_000, 50_000_000, {1_999_960,2_000_000}},
	}
	for c in cases {
		state := Scroll{offset = c.offset}
		first, last: Key
		begin_frame(&u, {200,980}, &w)
		spacer(px(20))
		{
			r := scroll_list("list", &state, {200,960}, c.count, 24)
			testing.expect_value(t, r, c.expected)
			for i in r.first..<r.end {
				id_scope(u64(i))
				last = canvas("row", nil).key
				if i == r.first { first = last }
			}
		}
		testing.expect_value(t, frame.parent, 0)
		testing.expect(t, len(frame.boxes) <= 46)
		end_frame()
		if c.offset == 36_000_000.5 {
			testing.expect_value(t, region_for(&u, first).bounds, draw.Bounds{0,20,188,43.5})
			testing.expect_value(t, region_for(&u, last).bounds, draw.Bounds{0,979.5,188,980})
		}
	}
}

@(test)
test_scroll_navigation :: proc(t: ^testing.T) {
	test_draw_scope()
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.temp_allocator = virtual.arena_allocator(&arena)
	u: UI
	defer delete(u.regions)
	state: Scroll
	s: Selection
	blocks := [?]Row_Block{{2,1},{3,3},{1,1}}
	testing.expect_value(t, row_from_item(blocks[:],4), 8)
	testing.expect_value(t, item_from_row(blocks[:],7), 3)
	steps := [?]struct { input: []platform.Event, selection: Selection, visible: Row_Range }{
		{nil, {}, {}},
		{{press(.MouseLeft, {10,70}), release({10,70})}, {2,2}, {}},
		{{press(.Down, mods = {.Shift})}, {3,2}, {}},
		{{press(.End)}, {5,5}, {8,12}},
		{{press(.Down)}, {}, {}},
		{{press(.Up)}, {5,5}, {}},
		{{press(.Home)}, {0,0}, {}},
		{{press(.Down), press(.A, mods = {.Ctrl})}, {5,0}, {}},
		{{press(.Up, mods = {.Shift})}, {4,0}, {}},
	}
	for step in steps {
		defer virtual.arena_free_all(&arena)
		w := platform.Window{scale = 2, focused = true, mouse = {20,140}, events = events(..step.input)}
		begin_frame(&u, {200,80}, &w)
		{
			r := scroll_list("list", &state, {200,80}, 12, 20, &s, blocks[:])
			testing.expect_value(t, s, step.selection)
			if step.visible != {} { testing.expect_value(t, r, step.visible) }
		}
		end_frame()
	}
}

@(test)
test_scroll_capture :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	outer, inner: Scroll
	// One wheel step is three em, followed by a page and a drag beyond the track.
	steps := [?]struct { input: []platform.Event, mouse: Vec, offset: f64 }{
		{nil, {10,10}, 0},
		{{{kind = .Scroll, pos = {10,10}, delta = {0,-1}}}, {10,10}, 48},
		{{press(.MouseLeft, {72,80}), release({72,80})}, {72,80}, 148},
		{{press(.MouseLeft, {72,40})}, {250,200}, 400},
		{{release({250,200})}, {250,200}, 400},
	}
	for step in steps {
		w := platform.Window{scale = 1, focused = true, mouse = step.mouse, events = events(..step.input)}
		begin_frame(&u, {100,100}, &w)
		{
			st := style()
			st.font_size = 16
			style_scope(st)
			scroll_container("outer", &outer, {100,100}, 200)
			scroll_container("inner", &inner, {80,100}, 500)
		}
		end_frame()
		testing.expect_value(t, outer.offset, 0)
		testing.expect_value(t, inner.offset, step.offset)
	}
}

@(test)
test_ordered_list_input :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 1, focused = true}
	state: Scroll
	selection: Selection
	for i in 0..<2 {
		if i == 1 {
			w.events = events({kind = .Scroll, pos = {10, 10}, delta = {0, -1}},
			                  press(.MouseLeft, {10, 10}), release({10, 10}), press(.Down), press(.Down, mods = {.Shift}))
		}
		begin_frame(&u, {200, 100}, &w)
		{ scroll_list("rows", &state, {200, 100}, 100, 20, &selection) }
		end_frame()
	}
	testing.expect_value(t, selection, Selection{5, 4})
	testing.expect_value(t, state.offset, 60)
}

@(test)
test_horizontal_scroll :: proc(t: ^testing.T) {
	test_draw_scope()
	left, right: Key
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 1, focused = true, mouse = {22,10}}
	state: Scroll
	for i in 0..<2 {
		if i == 1 { w.events = events({kind = .Scroll, pos = w.mouse, delta = {1, 0}}) }
		begin_frame(&u, {120,52}, &w)
		{
			st := style()
			st.font_size = 16
			style_scope(st)
			scroll_container("strip", &state, {120,52}, 240, axis = .X)
			left = canvas("left", nil, width = px(60)).key
			right = canvas("right", nil, width = px(180)).key
		}
		end_frame()
	}
	testing.expect_value(t, region_for(&u, left).bounds, draw.Bounds{0,0,12,40})
	testing.expect_value(t, region_for(&u, right).bounds, draw.Bounds{12,0,120,40})
}
