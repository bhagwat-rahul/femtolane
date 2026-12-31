#+private
package gui

import "core:math/linalg"
import "core:mem/virtual"
import "core:slice"
import "core:testing"
import "core:time"
import "../command"
import "draw"
import "../platform"

@(test)
test_theme :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	presets: Theme_Settings
	mode, problem := configure_theme(&presets, `{"Base":"Light","Text":"#ff0080","Selection":"#11223344"}`)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, mode, Theme_Mode.Light)
	testing.expect(t, presets.custom[.Dark] == nil)
	testing.expect_value(t, active_theme(presets).colors[.Button], themes[.Light].colors[.Button])
	testing.expect_value(t, active_theme(presets).colors[.Selection], draw.Color{17,34,51,68}/255)
	before := presets
	invalid := [?]string{`[]`, `{"Base":"invalid"}`, `{"Text":"#ffffff","Typo":"#abcdef"}`, `{"Text":"#ff_000"}`, `{"Text":42}`}
	for bad in invalid {
		_, err := configure_theme(&presets, bad)
		testing.expect(t, err != "")
		testing.expect_value(t, presets, before)
	}
	u: UI
	w := platform.Window{scale = 1, focused = true}
	begin_frame(&u, {100, 40}, &w, active_theme(presets))
	presets.mode = .Dark
	{
		tooltip_scope()
		testing.expect_value(t, color(.Text), draw.Color{255,0,128,255}/255)
	}
	end_frame()
	begin_frame(&u, {100, 40}, &w, active_theme(presets))
	testing.expect_value(t, color(.Text), themes[.Dark].colors[.Text])
	end_frame()
}

@(test)
test_dark_highlight_contrast :: proc(t: ^testing.T) {
	luminance :: proc(rgb: [3]f32) -> f32 {
		linear := linalg.vector3_srgb_to_linear_f32(rgb)
		return 0.2126*linear.r + 0.7152*linear.g + 0.0722*linear.b
	}
	context.allocator = context.temp_allocator
	u: UI
	w := platform.Window{scale = 1}
	begin_frame(&u, {100, 40}, &w)
	defer end_frame()
	backgrounds := [?]Color_Role{.Selected, .PanelAlt, .Border, .Button}
	for bg in backgrounds {
		edit := bg == .Button
		base := color(bg, {.Hover} if edit else {})
		overlay := color(.Selection if edit else .Match)
		text := color(.Text if edit else .TextWeak)
		back := base.rgb + (overlay.rgb-base.rgb)*overlay.a
		testing.expect(t, (luminance(text.rgb)+0.05)/(luminance(back)+0.05) >= 4.5)
	}
}

@(test)
test_contextual_theme :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	test_draw_scope()
	presets: Theme_Settings
	_, problem := configure_theme(&presets, `{"Colors":{
		"Toolbar Text":"#ffffff", "Toolbar Bad Border":"#ffff00",
		"Bad Text":"#ff0000", "Pop Text":"#00ff00", "Pop Bad Text":"#0000ff",
		"Bad Pop Tooltip Text":"#00ffff", "Toolbar Button Selected Background":"#ff00ff"
	}}`)
	testing.expect_value(t, problem, "")
	before := presets
	invalid := [?]string{`{"Colors":[]}`, `{"Colors":{"Typo Text":"#ffffff"}}`,
	                    `{"Colors":{"Pop Pop Text":"#ffffff"}}`,
	                    `{"Colors":{"Bad Pop Text":"#000000","Pop Bad Text":"#ffffff"}}`}
	for bad in invalid {
		_, err := configure_theme(&presets, bad)
		testing.expect(t, err != "")
		testing.expect_value(t, presets, before)
	}
	u: UI
	w := platform.Window{scale = 1, focused = true}
	begin_frame(&u, {400, 200}, &w, active_theme(presets))
	menu_button("Menu")
	end_frame()
	pt := center(u.regions[0].bounds)
	w.events = events(press(.MouseLeft, pt), release(pt))
	draw.begin_frame({400, 200}, 1, {})
	painted: draw.Color
	begin_frame(&u, {400, 200}, &w, active_theme(presets))
	{
		tag_scope({.Toolbar, .Bad})
		testing.expect_value(t, color(.Text), draw.Color{1,0,0,1})
		{
			tag_scope({.Pop}, reset = true)
			testing.expect_value(t, color(.Text), draw.Color{0,1,0,1})
		}
		if key := menu_button("Menu"); key != 0 {
			context_menu(key)
			label("problem")
			{
				tooltip_scope()
				testing.expect_value(t, color(.Text), draw.Color{0,1,1,1})
			}
			testing.expect_value(t, color(.Text), draw.Color{0,0,1,1})
			color_scope(.Text, {1,1,0,1})
			tag_scope({.Tooltip}, reset = true)
			tag_scope({.Pop, .Bad})
			label("override")
		}
		canvas("preview", proc(_: draw.Bounds, _: Signal, data: rawptr) {
			(cast(^draw.Color)data)^ = color(.Border)
		}, &painted)
	}
	testing.expect_value(t, color(.Text), themes[.Dark].colors[.Text])
	end_frame()
	testing.expect_value(t, painted, draw.Color{1,1,0,1})
	anchor, popup, override := false, false, false
	for r in draw.end_frame().rects {
		anchor |= r.top == draw.Color{1,0,1,1}
		popup |= r.top == draw.Color{0,0,1,1}
		override |= r.top == draw.Color{1,1,0,1}
	}
	testing.expect(t, anchor)
	testing.expect(t, popup)
	testing.expect(t, override)
}

@(test)
test_theme_interactions :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	test_draw_scope()
	settings: Theme_Settings
	_, problem := configure_theme(&settings, `{"Colors":{
		"Button Hover Background":"#ff0000", "Button Active Background":"#00ff00",
		"Button Active Focus Border":"#0000ff", "Selected Disabled Text":"#ff00ff",
		"Weak Selected Match":"#00ffff", "Panel Accent":"#ffff00"
	}}`)
	testing.expect_value(t, problem, "")
	u: UI
	w := platform.Window{scale = 1, focused = true}
	choice := new_clone(2, context.temp_allocator)
	for i in -1..<2 {
		if i == 0 { w.mouse = center(u.regions[0].bounds) }
		if i == 1 { w.events = events(press(.MouseLeft, w.mouse)) }
		draw.begin_frame({400, 200}, 1, {})
		begin_frame(&u, {400, 200}, &w, active_theme(settings))
		testing.expect_value(t, color(.Text, {.Panel, .Selected}), draw.Color{1,1,0,1})
		button("Press")
		{
			disabled_scope(true)
			radio("Option", choice, 2)
		}
		{
			tag_scope({.Selected})
			label("Hint", ranges = [][2]int{{0,2}}, tags = {.Weak})
		}
		end_frame()
		hover, active, focus, disabled, match := false, false, false, false, false
		for r in draw.end_frame().rects {
			hover |= r.top == draw.Color{1,0,0,1}
			active |= r.top == draw.Color{0,1,0,1}
			focus |= r.top == draw.Color{0,0,1,1}
			disabled |= r.top.rgb == [3]f32{1,0,1}
			match |= r.top == draw.Color{0,1,1,1}
		}
		testing.expect_value(t, hover, i == 0)
		testing.expect_value(t, active, i == 1)
		testing.expect_value(t, focus, i == 1)
		testing.expect(t, disabled && match)
	}
}

@(deferred_none=draw.destroy)
test_draw_scope :: proc() {
	draw.init()
	draw.begin_frame({1024, 720}, 1, {})
}

events :: proc(values: ..platform.Event) -> [dynamic]platform.Event {
	result := make([dynamic]platform.Event, 0, len(values), context.temp_allocator)
	append(&result, ..values)
	return result
}

press :: proc(key: platform.Button, pos: Vec = {}, mods: platform.Modifiers = {}) -> platform.Event {
	return {kind = .Press, key = key, pos = pos, mods = mods}
}

release :: proc(pos: Vec, key := platform.Button.MouseLeft) -> platform.Event {
	return {kind = .Release, key = key, pos = pos}
}

center :: proc(r: draw.Bounds) -> Vec { return (r.xy + r.zw) * 0.5 }

// Exercise the same menu with different pump boundaries. Record actions in
// order so a duplicate or a click reaching the owner cannot pass unnoticed.
Menu_Action :: enum { A, B, Other }
Menu_Test :: struct {
	ui: UI,
	scratch: virtual.Arena,
	log: [dynamic; 8]Menu_Action,
}

menu_step :: proc(m: ^Menu_Test, input: []platform.Event = nil, resize := false) {
	context.allocator = context.temp_allocator
	context.temp_allocator = virtual.arena_allocator(&m.scratch)
	defer virtual.arena_free_all(&m.scratch)
	w := platform.Window{focused = true, scale = 1, redrawing = resize, events = events(..input)}
	size := draw.begin_frame({400, 200}, 1, {})
	begin_frame(&m.ui, size, &w)
	if key := menu_button("Menu"); key != 0 {
		context_menu(key)
		if button("A").clicked { append(&m.log, .A); close_context_menu() }
		if button("B").clicked { append(&m.log, .B); close_context_menu() }
	}
	if button("Other").clicked { append(&m.log, .Other) }
	end_frame()
	draw.end_frame()
}

check_menu :: proc(t: ^testing.T, m: ^Menu_Test, expected: []Menu_Action) {
	// Follow redraw requests, never manufacture extra frames to make a test pass.
	for _ in 0..<8 {
		if m.ui.deadline == {} || time.tick_diff(time.tick_now(), m.ui.deadline) > 0 { break }
		menu_step(m)
	}
	testing.expect(t, m.ui.menu.key == 0 && m.ui.deadline == {})
	testing.expectf(t, slice.equal(m.log[:], expected), "actions: got %v, want %v", m.log[:], expected)
}

@(test)
test_menu_commands :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	w := platform.Window{focused = true, scale = 1, mouse = {390, 190}}
	steps := [?]struct { command: Command_ID, depth: int, chosen: bool }{
		{.None, 0, false}, {.FocusNext, 0, false}, {.Accept, 1, false},
		{.Right, 1, false}, {.Right, 2, false}, {.Cancel, 1, false},
		{.Right, 2, false}, {.Left, 1, false}, {.Right, 2, false}, {.Accept, 0, true},
	}
	for step in steps {
		chosen := false
		begin_frame(&u, {400, 200}, &w)
		queue_command({id = step.command})
		dispatch_commands()
		if k := menu_button("First"); k != 0 {
			context_menu(k)
			button("Other")
		}
		if k := menu_button("Second"); k != 0 {
			context_menu(k)
			if sub := menu_button("More"); sub != 0 {
				context_menu(sub)
				if button("Choose").clicked { chosen = true; close_context_menu() }
			}
		}
		end_frame()
		testing.expect_value(t, u.menu.key != 0, step.depth > 0)
		if u.menu.key != 0 { testing.expect_value(t, u.menu_ui.menu.key != 0, step.depth == 2) }
		testing.expect_value(t, chosen, step.chosen)
	}
}

@(test)
test_menu_batch :: proc(t: ^testing.T) {
	test_draw_scope()
	cases := [?]struct { pumps: [][]platform.Event, expected: []Menu_Action }{
		{{{press(.Tab), press(.Enter), press(.Down), press(.Enter)}}, {.B}},
		{{{press(.Tab)}, {press(.Enter)}, {press(.Down)}, {press(.Enter)}}, {.B}},
		{{{press(.Tab), press(.Enter)}, {press(.Enter), press(.Down), press(.Enter)}}, {.A}},
	}
	for c in cases {
		m: Menu_Test
		testing.expect_value(t, virtual.arena_init_growing(&m.scratch), nil)
		defer virtual.arena_destroy(&m.scratch)
		menu_step(&m)
		for pump in c.pumps { menu_step(&m, pump) }
		check_menu(t, &m, c.expected)
	}
}

@(test)
test_menu_replay_boundary :: proc(t: ^testing.T) {
	test_draw_scope()
	cases := [?]struct { next: []platform.Event, expected: []Menu_Action }{
		{{press(.Tab), press(.Enter)}, {.A, .Other}},
		{{{kind = .Blur}}, nil},
	}
	for c in cases {
		m: Menu_Test
		testing.expect_value(t, virtual.arena_init_growing(&m.scratch), nil)
		defer virtual.arena_destroy(&m.scratch)
		menu_step(&m)
		menu_step(&m, {press(.Tab), press(.Enter), press(.Enter)})
		menu_step(&m, resize = true)
		testing.expect(t, len(m.log) == 0 && m.ui.deadline != {})
		menu_step(&m, c.next)
		check_menu(t, &m, c.expected)
	}
}

@(test)
test_menu_edit_arrows :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	w := platform.Window{focused = true, scale = 1}
	d := new(Line_Edit)
	d.buffer = make([]byte, 16)
	for i in 0..<4 {
		if i == 1 { w.events = events(press(.Tab), press(.Enter)) }
		if i == 2 { w.events = events({kind = .Text, codepoint = 'a'}, press(.Left)) }
		if i == 3 { w.events = events({kind = .Text, codepoint = 'b'}, press(.Enter)) }
		begin_frame(&u, {400, 200}, &w)
		if key := menu_button("Menu"); key != 0 {
			context_menu(key)
			s := line_edit("Query", d, "")
			if i == 3 { testing.expect(t, s.committed && s.value == "ba") }
		}
		testing.expect_value(t, menu_button("Other"), Key(0))
		end_frame()
		if i > 0 { testing.expect(t, u.menu.key != 0) }
	}
}

@(test)
test_nested_menu_capture :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	Finish :: enum { Inside, Outside, Blur }
	Step :: enum { Show, Press, Finish, Resume }
	for finish in Finish {
		u: UI
		w := platform.Window{focused = true, scale = 1}
		item: Signal
		for step in Step {
			switch step {
			case .Show:
			case .Press:
				w.mouse = center(region_for(u.menu_ui.menu_ui, item.key).bounds)
				w.events = events(press(.MouseLeft, w.mouse))
			case .Finish:
				if finish == .Outside { w.mouse = {1, 1} }
				w.focused = finish != .Blur
				w.events = events(release(w.mouse)) if w.focused else nil
			case .Resume: w.focused, w.events = true, nil
			}
			begin_frame(&u, {400, 300}, &w)
			if step == .Show { open_context_menu(100, modal = true) }
			{
				context_menu(100, 240)
				anchor := button("Options")
				if step == .Show { open_context_menu(200, anchor.key) }
				context_menu(200)
				item = button("Item")
			}
			end_frame()
			testing.expect_value(t, item.active, step == .Press)
			testing.expect_value(t, item.released, step == .Finish && finish != .Blur)
			testing.expect_value(t, item.clicked, step == .Finish && finish == .Inside)
		}
	}
}

@(test)
test_modal_dropdown_dismiss :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	w := platform.Window{focused = true, scale = 1}
	options := [?]string{"A", "B"}
	selected := 0
	submit: Signal
	Step :: enum { Show, Open, Hover, Dismiss, Submit }
	for step in Step {
		w.events = nil
		switch step {
		case .Show:
		case .Open: w.events = events(press(.Enter))
		case .Hover:
			r := region_for(u.menu_ui, submit.key).bounds
			w.mouse = center(r)
			// The dropdown covers the left part of Submit.
			w.mouse.x = (u.menu_ui.menu.bounds.z + r.z) / 2
			testing.expect(t, inside(r, w.mouse) && !inside(u.menu_ui.menu.bounds, w.mouse))
		case .Dismiss, .Submit: w.events = events(press(.MouseLeft, w.mouse), release(w.mouse))
		}
		begin_frame(&u, {400, 300}, &w)
		if step == .Show { open_context_menu(100, modal = true) }
		{
			context_menu(100, 240)
			dropdown("Choice", options[:], &selected)
			submit = button("Submit")
			testing.expect_value(t, submit.clicked, step == .Submit)
		}
		end_frame()
		testing.expect_value(t, u.menu_ui.menu.key != 0, step == .Open || step == .Hover)
	}
}

@(test)
test_choices :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	w := platform.Window{focused = true, scale = 1}
	d := new(Line_Edit)
	d.buffer = make([]byte, 32)
	options := [?]string{"one", "two", "three"}
	selected := 1
	steps := [?]struct { input: []platform.Event, selection: int, commit: string }{
		{nil, 1, ""},
		{{press(.Tab), press(.Enter)}, 1, ""},
		{{press(.Down), press(.Enter)}, 2, ""},
		{{press(.Tab), {kind = .Text, codepoint = 'X'}, press(.Enter)}, 2, "X"},
		{{press(.Tab), press(.Enter)}, 2, ""},
		{{press(.Down), press(.Enter)}, 2, "two"},
	}
	for step in steps {
		before := selected
		w.events = events(..step.input)
		begin_frame(&u, {400, 200}, &w)
		s := dropdown("choice", options[:], &selected)
		edit := combo_box("prefix", d, "one", options[:])
		end_frame()
		testing.expect_value(t, selected, step.selection)
		testing.expect_value(t, s.changed, before != step.selection)
		testing.expect_value(t, edit.committed, step.commit != "")
		if step.commit != "" { testing.expect_value(t, edit.value, step.commit) }
	}
}

@(test)
test_toolbar_menu_order :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	for batched in ([?]bool{false, true}) {
		count := 0
		u := UI{app = &count, on_command = proc(app: rawptr, id: Command_ID) -> bool {
			if id == .ToggleGrid { (^int)(app)^ += 1 }
			return false
		}}
		w := platform.Window{focused = true, scale = 1}
		grid, head: Vec
		for step in 0..<4 {
			w.events = nil
			switch step {
			case 1:
				w.events = events(press(.MouseLeft, grid), release(grid))
				if batched { append(&w.events, press(.MouseLeft, head), release(head)) }
			case 2:
				if !batched { w.events = events(press(.MouseLeft, head), release(head)) }
				else if u.deadline == {} { continue }
			case 3:
				testing.expect(t, u.menu.key != 0)
				w.mouse, w.events = grid, events(press(.Escape))
			}
			begin_frame(&u, {420, 220}, &w)
			if k := menu_button("Window"); k != 0 {
				context_menu(k)
				button("Item")
			}
			s: Signal
			{
				command_scope()
				s = icon_button(.Layout, "Grid", true)
				if s.clicked { queue_command({id = .ToggleGrid}) }
				tooltip(s, "Toggle grid")
			}
			dispatch_commands()
			now := frame_time()
			end_frame()
			if step == 0 {
				grid = center(region_for(&u, s.key).bounds)
				head = center(u.regions[0].bounds)
			}
			if step == 3 { testing.expect_value(t, time.tick_diff(now, u.deadline), 500*time.Millisecond) }
		}
		testing.expect_value(t, count, 1)
	}
}

@(test)
test_menu_binding :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	w := platform.Window{focused = true, scale = 1}
	testing.expect_value(t, configure_keys(&u, `{"Ctrl+P":"None","F6":"SplitRight","Ctrl+One":"SplitRight"}`), "")
	for input in ([?][]platform.Event{nil, {press(.Tab), press(.Enter)}, {press(.Enter)}}) {
		w.events = events(..input)
		begin_frame(&u, {400, 200}, &w)
		if k := menu_button("Window"); k != 0 {
			context_menu(k)
			binding := shortcut_text(.SplitRight)
			testing.expect_value(t, binding, "F6  /  Ctrl+1")
			testing.expect_value(t, shortcut_text(.ShowLayout), "")
			if menu_item("Split right", binding, .Add).clicked { close_context_menu() }
		}
		end_frame()
		testing.expect_value(t, u.menu.key != 0, len(input) == 2)
	}
}

@(test)
test_truncated_label :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	w := platform.Window{focused = true, scale = 1, mouse = {80, 10}}
	name :: "top/cluster/logic/unit/register_42"
	start := time.tick_now()
	for ms in ([?]int{0, 499, 500, 501}) {
		draw.begin_frame({160, 160}, 1, {})
		begin_frame(&u, {160, 160}, &w)
		frame.now = time.tick_add(start, time.Duration(ms) * time.Millisecond)
		{
			column(px(60), align = .Start)
			label(name if ms < 501 else "ok")
		}
		end_frame()
		// The whole name must be visible below the source, including wrapped lines.
		glyphs := 0
		for r in draw.end_frame().rects {
			if r.style.x < 0 && f32(r.visible.y) > w.mouse.y + 20 { glyphs += 1 }
		}
		testing.expect_value(t, glyphs, len(name) if ms == 500 else 0)
		testing.expect_value(t, u.deadline != {}, ms < 500)
		testing.expect_value(t, len(u.regions), 0)
	}
}

@(test)
test_icon_tooltip :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{focused = true, scale = 1, mouse = {100, 10}}
	for i in 0..<4 {
		due := u.deadline
		begin_frame(&u, {200, 100}, &w)
		if i == 2 { frame.now = due }
		now := frame_time()
		{
			disabled_scope(i == 3)
			s := icon_button(.Layout, "Layout", compact = i > 0)
			active := tooltip_active(s)
			testing.expect_value(t, active, i == 2)
			if active {
				tooltip_scope()
				label("Show canvas")
				divider()
				testing.expect(t, !button("Preview").clicked)
			}
			testing.expect_value(t, is_preview(), false)
		}
		end_frame()
		if i == 1 { testing.expect_value(t, time.tick_diff(now, u.deadline), 500*time.Millisecond) }
		else { testing.expect(t, u.deadline == {}) }
		testing.expect_value(t, len(u.regions), 1)
	}
}

@(test)
test_cursor_capture_and_redraw :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{focused = true, scale = 1, mouse = {20, 10}}
	expected := [?]Cursor{.Resize_X, .Resize_X, .Hand, .Disabled, .Arrow}
	for cursor, i in expected {
		w.events = nil
		if i == 1 {
			w.events = events(press(.MouseLeft, w.mouse))
			w.mouse = {100, 40}
		}
		if i == 2 { w.events = events(release(w.mouse)) }
		begin_frame(&u, {200, 100}, &w)
		now := frame_time()
		canvas("grip", nil, height = px(20), cursor = .Resize_X)
		if i != 4 {
			disabled_scope(i == 3)
			button("Action")
		}
		if i == 0 {
			request_frame(time.Second)
			request_frame(15 * time.Millisecond)
			request_frame(30 * time.Millisecond)
		}
		if i == 1 { request_frame() }
		end_frame()
		testing.expect_value(t, u.cursor, cursor)
		if i == 0 { testing.expect_value(t, time.tick_diff(now, u.deadline), 15 * time.Millisecond) }
		else if i == 1 { testing.expect_value(t, u.deadline, now) }
		else { testing.expect(t, u.deadline == {}) }
	}
}

@(test)
test_caret_wakeups :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{focused = true, scale = 1, mouse = {100, 10}}
	d := new(Line_Edit, context.temp_allocator)
	d.buffer = make([]byte, 16, context.temp_allocator)
	for i in 0..<4 {
		w.events = nil
		if i == 1 { w.events = events(press(.Tab), press(.Enter)) }
		if i == 3 { w.events = events(press(.Escape)) }
		begin_frame(&u, {200, 100}, &w)
		if i == 2 { frame.now = time.tick_add(d.blink_start, 750 * time.Millisecond) }
		now := frame_time()
		line_edit("Name", d, "a")
		end_frame()
		testing.expect_value(t, u.cursor, Cursor.Text)
		if i == 1 { testing.expect_value(t, time.tick_diff(now, u.deadline), 500 * time.Millisecond) }
		else if i == 2 { testing.expect_value(t, time.tick_diff(now, u.deadline), 250 * time.Millisecond) }
		else { testing.expect(t, u.deadline == {}) }
	}
}

@(test)
test_popup_scope :: proc(t: ^testing.T) {
	test_draw_scope()
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	u: UI
	w := platform.Window{focused = true, scale = 1}
	checked := false
	anchor, grid: Key
	for i in 0..<7 {
		w.events = nil
		if i == 1 {
			pt := center(region_for(u.menu_ui, grid).bounds)
			w.events = events(press(.MouseLeft, pt), release(pt))
		}
		if i == 2 { w.events = events(press(.Tab), press(.Enter)) }
		// Same outside click: first with no popup, then with the reopened popup.
		if i >= 5 { w.events = events(press(.MouseLeft, {180, 95}), release({180, 95})) }
		begin_frame(&u, {200, 100}, &w)
		{
			x := f32(12 if i == 0 else 155)
			pane({x, 4, x + 30, 24})
			if i != 4 { anchor = canvas("anchor", nil).key }
			if i == 0 || i == 3 || i == 5 { open_context_menu(anchor, anchor) }
			if context_menu_is_open(anchor) {
				context_menu(anchor, 120)
				grid = checkbox("Grid", &checked).key
				divider()
				if button("Done").clicked { close_context_menu() }
			}
		}
		testing.expect_value(t, canvas("underneath", nil).clicked, i == 5)
		end_frame()
		if i == 0 { testing.expect_value(t, u.menu.bounds.xy, Vec{12, 24}) }
		if i == 1 { testing.expect_value(t, u.menu.bounds.z, f32(200)) }
		testing.expect_value(t, checked, i != 0)
		testing.expect_value(t, u.menu.key != 0, i == 0 || i == 1 || i == 3 || i == 5)
	}
}

@(test)
test_scoped_focus :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{focused = true, scale = 1}
	checked := false
	skip: Key
	for i in 0..<6 {
		if i == 1 { w.events = events(press(.Enter)) }
		if i == 2 { w.events = events(press(.Tab)) }
		if i == 4 { w.events = events(press(.Tab, mods = {.Shift})) }
		if i == 5 {
			// The click hit the disabled checkbox before this frame enabled it.
			pt := region_for(&u, skip).bounds.xy + Vec{2, 2}
			w.events = events(press(.MouseLeft, pt), release(pt))
		}
		begin_frame(&u, {300, 300}, &w)
		outside := button("Outside")
		{
			focus_scope("Form")
			a := button("First")
			{
				disabled_scope(i > 0 && i < 5)
				disabled_scope(false)
				b := checkbox("Skip", &checked)
				skip = b.key
				if i == 0 { request_focus(b.key) }
				testing.expect(t, !b.clicked && !checked)
			}
			c := button("Last")
			if i == 1 { request_focus(a.key) }
			testing.expect_value(t, c.focused, i == 2 || i == 4)
			testing.expect_value(t, a.focused, i == 3)
		}
		testing.expect(t, !outside.focused)
		end_frame()
	}
}

@(test)
test_secondary_capture :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{focused = true, scale = 1}
	checked := false
	pt, away: Vec
	for i in 0..<3 {
		if i == 1 { w.events = events(press(.MouseRight, pt, {.Alt}), press(.MouseMiddle, pt, {.Shift})) }
		if i == 2 { w.events = events(release(pt, .MouseRight), release(away, .MouseMiddle)) }
		begin_frame(&u, {200, 100}, &w)
		s := checkbox("Check", &checked)
		other := canvas("Other", nil)
		if i == 1 { testing.expect(t, s.right_pressed && s.middle_pressed && s.mods == {.Shift, .Alt}) }
		if i == 2 {
			testing.expect(t, s.right_clicked && s.right_released && s.middle_released && !s.middle_clicked)
			testing.expect(t, !other.middle_released && !other.middle_clicked)
		}
		testing.expect(t, !s.clicked && !checked)
		end_frame()
		pt, away = center(region_for(&u, s.key).bounds), center(region_for(&u, other.key).bounds)
	}
}

@(test)
test_modal_capture :: proc(t: ^testing.T) {
	test_draw_scope()
	arena: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&arena) == nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	d := test_dock()
	u: UI
	w := platform.Window{focused = true, scale = 1}
	for i in 0..<4 {
		if i == 1 { w.events = events(press(.MouseLeft, {20, 55}), release({20, 55}), press(.T, mods = {.Ctrl}), press(.Enter)) }
		if i == 2 { w.events = events(press(.Escape)) }
		if i == 3 { w.events = events(press(.Enter)) }
		begin_dock_frame(&d, &u, {1024, 720}, &w, {0, 44, 1024, 720})
		s := button("Open")
		if i == 0 { request_focus(s.key); open_context_menu(s.key, modal = true) }
		testing.expect_value(t, context_menu_is_open(s.key), i < 2)
		if context_menu_is_open(s.key) {
			context_menu(s.key, 200)
			testing.expect(t, !button("Other").clicked)
			testing.expect_value(t, button("Apply", default_action = true).clicked, i == 1)
		}
		testing.expect_value(t, s.clicked, i == 3)
		testing.expect_value(t, s.focused, i >= 2)
		end_frame()
	}
}

@(test)
test_ui_scale :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 2, focused = true}
	scroll: Scroll
	scales := [?]f32{1, 1.25, 1.25, 1.5, 2, 0.75, 1}
	for expected, i in scales {
		pos := Vec{46, 10} * ui_scale(&u)
		w.mouse = pos * w.scale
		switch i {
		case 1: w.events = events(press(.Equal, mods = {.Alt}), press(.Equal, mods = {.Alt}))
		case 2: w.events = events({kind = .Scroll, pos = pos, mods = {.Ctrl}, delta = {0, 0.5}})
		case 3: w.events = events({kind = .Scroll, pos = pos, mods = {.Ctrl}, delta = {0, 1.5}}, press(.MouseLeft, pos), release(pos))
		case 4: w.events = events({kind = .Scroll, pos = pos, mods = {.Ctrl}, delta = {0, 12}})
		case 5: w.events = events({kind = .Scroll, pos = pos, mods = {.Ctrl}, delta = {0, -20}})
		case 6: w.events = events(press(.Zero, mods = {.Alt}), {kind = .Scroll, pos = pos, delta = {0, -1}})
		}
		begin_frame(&u, {100, 60}, &w)
		testing.expect_value(t, mouse_position(), Vec{46, 10})
		testing.expect_value(t, ui_scale(&u), expected)
		{
			scroll_container("pane", &scroll, {100, 60})
			column(fill(), padding = {40, 2}, gap = 3, align = .Start)
			s := canvas("target", nil, width = px(8), height = px(40))
			testing.expect_value(t, s.clicked, i == 3)
			spacer(px(50))
		}
		end_frame()
		testing.expect_value(t, scroll.offset, 37 if i == 6 else 0)
	}
}

@(test)
test_keymap :: proc(t: ^testing.T) {
	u: UI
	for b in command.DEFAULT_BINDINGS {
		testing.expect_value(t, command_for(&u, {b.key, b.mods}).id, b.id)
	}
	config :: `{"Ctrl+A":"None","F5":"SelectAll","Ctrl+J":"WordLeft","Ctrl+K":"WordRight","Ctrl+Shift+Left":"None"}`
	testing.expect_value(t, configure_keys(&u, config), "")
	defer free(u.keys)
	testing.expect(t, command_for(&u, {.A, {.Ctrl}}).id == .None)
	testing.expect(t, command_for(&u, {.Left, {.Ctrl, .Shift}}).id == .None)
	testing.expect_value(t, command_for(&u, {.J, {.Ctrl, .Shift}}), Command{.WordLeft, true})
	testing.expect_value(t, command_for(&u, {.K, {.Ctrl}}).id, .WordRight)
	// An explicit palette shortcut takes precedence over extending the navigation binding.
	shifted_k := Command{.WordRight, true} when ODIN_OS == .Darwin else Command{id = .OpenPalette}
	testing.expect_value(t, command_for(&u, {.K, {.Ctrl, .Shift}}), shifted_k)
	testing.expect(t, command_for(&u, {.F5, {.Shift}}).id == .None)
	testing.expect_value(t, command_for(&u, {.F5, {}}).id, .SelectAll)
	testing.expect_value(t, command_for(&u, {.A, {.Command}}).id, .SelectAll)
	invalid := [?]string{`{"G":"Unknown"}`, `{"Ctrl+Ctrl+A":"Cut"}`, `{"Shift+Ctrl+K":"Copy","Ctrl+Shift+K":"Cut"}`, `[]`, `{"MouseLeft":"Copy"}`}
	for bad in invalid {
		testing.expect(t, configure_keys(&u, bad) != "")
		testing.expect(t, command_for(&u, {.F5, {}}).id == .SelectAll)
	}
}

@(test)
test_event_order :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 1, focused = true}
	checked: bool
	value := 0
	for i in 0..<2 {
		if i == 1 {
			w.events = events(press(.Tab), press(.Space), press(.Space), press(.Tab),
			                  press(.Left), press(.Right), press(.Right), press(.Tab, mods = {.Shift}),
			                  {kind = .Text, codepoint = 'Ω'})
		}
		begin_frame(&u, {200, 100}, &w)
		a := checkbox("###toggle", &checked)
		slider("range", &value, 0, 10)
		button("###third") // Reverse traversal must differ from forward traversal.
		if i == 1 {
			testing.expect(t, a.clicked && a.focused && !checked)
			testing.expect_value(t, value, 2)
			text: [dynamic; 4]rune
			index := 0
			for {
				e, ok := next_event(&a, &index)
				if !ok { break }
				if e.kind == .Text { append(&text, e.codepoint) }
			}
			testing.expect(t, len(text) == 1 && text[0] == 'Ω')
		}
		end_frame()
	}
}

@(test)
test_choice_click_order :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 1, focused = true}
	value := new(int, context.temp_allocator)
	for i in 0..<2 {
		if i == 1 {
			w.events = events(press(.Tab), press(.Tab), press(.Space), press(.Tab), press(.Space))
		}
		begin_frame(&u, {200, 100}, &w)
		radio("###first", value, 1)
		radio("###second", value, 2)
		end_frame()
	}
	testing.expect_value(t, value^, 1)
}

@(test)
test_table_drag :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 1, focused = true}
	titles := [?]string{"", "", ""}
	shares := [?]f32{0.5, 0.25, 0.25}
	clicked := -1
	for i in 0..<5 {
		switch i {
		case 1: w.events, w.mouse = events(press(.MouseLeft, {198, 12})), {230, 12}
		case 2: w.events, w.mouse = {}, {240, 12}
		case 3: w.events = events(release({248, 12}))
		case 4: w.events = events(press(.MouseLeft, {255, 38}), release({255, 38}))
		}
		begin_frame(&u, {400, 100}, &w)
		{
			table("table", shares[:], 400)
			table_header(titles[:])
			table_row(42)
			for _, j in titles {
				table_cell()
				if button("Go").clicked { clicked = j }
			}
		}
		end_frame()
	}
	testing.expect(t, abs(shares[0] - 0.625) < 0.00001 && abs(shares[1] - 0.125) < 0.00001 && shares[2] == 0.25)
	testing.expect_value(t, clicked, 1)
}

@(test)
test_table_cell_identity :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 1, focused = true}
	shares := [?]f32{0.25, 0.75}
	inner := [?]f32{1}
	ids := [?]u64{73, 19}
	clicked: u64
	for step in 0..<2 {
		if step == 1 {
			// Events refer to the old order, even if the data changed before drawing.
			w.events = events(press(.MouseLeft, {105, 20}), release({105, 20}))
			ids[0], ids[1] = ids[1], ids[0]
		}
		begin_frame(&u, {400, 100}, &w)
		{
			table("outer", shares[:], 400)
			for id in ids {
				table_row(id, px(40))
				{
					table_cell()
					table("inner", inner[:], 100)
					table_row(1)
					table_cell()
					button("Go")
				}
				{
					table_cell()
					if button("Go").clicked { clicked = id }
				}
			}
		}
		end_frame()
	}
	testing.expect_value(t, clicked, 73)
}

@(test)
test_scoped_controls :: proc(t: ^testing.T) {
	test_draw_scope()
	scratch: virtual.Arena
	testing.expect(t, virtual.arena_init_growing(&scratch) == nil)
	defer virtual.arena_destroy(&scratch)
	context.temp_allocator = virtual.arena_allocator(&scratch)
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 2, focused = true, mouse = {110, 20}}
	selected: [2]bool
	for step in 0..<5 {
		defer virtual.arena_free_all(&scratch)
		switch step {
		case 0:
		case 1, 2: w.events = events(press(.MouseLeft, {55, 10}), release({55, 10}))
		case 3: w.events = events(press(.Tab), press(.Space))
		case 4: w.events = events(press(.MouseLeft, {55, 10}))
		}
		begin_frame(&u, {100, 40}, &w)
		initial := style()
		{
			row(fill())
			st := style()
			st.width, st.height = px(50), px(20)
			style_scope(st)
			for i in 0..<2 {
				id_scope(u64(i))
				s := toggle("###same", &selected[i])
				testing.expect_value(t, s.clicked, (step == 1 || step == 2) && i == 1 || step == 3 && i == 0)
				testing.expect_value(t, s.double_clicked, step == 2 && i == 1)
			}
		}
		testing.expect_value(t, style(), initial)
		rest := canvas("rest", nil)
		end_frame()
		testing.expect_value(t, region_for(&u, rest.key).bounds, draw.Bounds{0, 20, 100, 40})
	}
	testing.expect_value(t, selected, [2]bool{true, false})
	testing.expect(t, u.focus != 0 && u.active[.MouseLeft] != 0)
	w.events = {}
	begin_frame(&u, {100, 40}, &w)
	end_frame()
	testing.expect(t, u.focus == 0 && u.active == {} && len(u.regions) == 0)
}

@(test)
test_canvas_layout_and_capture :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	w := platform.Window{scale = 1, focused = true}
	left, middle, right: Key
	begin_frame(&u, {220, 60}, &w)
	{
		row(fill(), fill(), padding = {10, 5}, gap = 5, align = .End)
		left = canvas("left", nil, width = pct(0.25), height = px(20)).key
		middle = canvas("middle", nil, width = fill(1, 20)).key
		right = canvas("right", nil, width = fill(2)).key
	}
	end_frame()
	testing.expect_value(t, region_for(&u, left).bounds, draw.Bounds{10, 35, 60, 55})
	testing.expect_value(t, region_for(&u, middle).bounds, draw.Bounds{65, 5, 125, 55})
	testing.expect_value(t, region_for(&u, right).bounds, draw.Bounds{130, 5, 210, 55})
	painted: Signal
	capture :: proc(_: draw.Bounds, input: Signal, data: rawptr) { (cast(^Signal)data)^ = input }
	w.events, w.mouse = events(press(.MouseLeft, {70, 10}, {.Shift})), {140, 30}
	begin_frame(&u, {220, 60}, &w)
	s := canvas("middle", capture, &painted, width = px(80))
	testing.expect(t, s.pressed && s.dragging && !s.hovered && .Shift in s.mods)
	testing.expect_value(t, s.drag_delta, Vec{70, 20})
	end_frame()
	testing.expect_value(t, region_for(&u, middle).bounds, draw.Bounds{70, 0, 150, 60})
	s.hovered = true // The new bounds moved under the pointer after input was routed.
	testing.expect_value(t, painted, s)
	// Release on the excluded right edge, then move back inside before the pump ends.
	w.events = events(release({150, 30}))
	begin_frame(&u, {220, 60}, &w)
	s = canvas("middle", capture, &painted)
	testing.expect(t, s.released && !s.clicked && !s.active)
	end_frame()
	testing.expect_value(t, painted, s)
	testing.expect_value(t, painted.drag_delta, Vec{80, 20})
	// A popup opened later in the build cancels capture before painting.
	w.events = events(press(.MouseLeft, {100, 20}))
	begin_frame(&u, {220, 60}, &w)
	testing.expect(t, canvas("middle", capture, &painted).dragging)
	open_context_menu(100)
	end_frame()
	testing.expect(t, painted.pressed && !painted.active && !painted.dragging && painted.drag_delta == {})
}

@(test)
test_slider_capture_and_keyboard :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 2, focused = true}
	value := 0
	values := [?]int{0, 5, 15, -4, -5, -5}
	for expected, i in values {
		w.events = {}
		switch i {
		case 1: w.events, w.mouse = events(press(.MouseLeft, {59, 10})), {118, 20}
		case 2: w.mouse = {300, 100}
		case 3: w.mouse, w.events = {-10, 100}, events(release({-5, 50}), press(.Right))
		case 4, 5: w.events = events(press(.Left))
		}
		begin_frame(&u, {118, 40}, &w)
		s := slider("range", &value, -5, 15)
		testing.expect_value(t, value, expected)
		testing.expect_value(t, s.changed, i > 0 && i < 5)
		end_frame()
	}
}

@(test)
test_choice_activation :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{scale = 1, focused = true}
	defer delete(u.commands)
	choice_value := new(int, context.temp_allocator)
	checked: bool
	steps := [?]struct { commands: []Command_ID, checked: bool, value: int, changed: [3]bool }{
		{nil, false, 0, {}},
		{{.FocusNext, .Activate}, true, 0, {true, false, false}},
		{{.FocusNext, .Activate}, true, 12, {false, true, false}},
		{{.Accept}, true, 12, {}},
		{{.FocusNext, .Activate}, true, 48, {false, false, true}},
	}
	for step in steps {
		begin_frame(&u, {200, 100}, &w)
		for id in step.commands { queue_command({id = id}) }
		dispatch_commands()
		a := checkbox("###visible", &checked)
		b := radio("###dots", choice_value, 12)
		c := selectable("###coarse", choice_value, 48, depth = 1)
		end_frame()
		testing.expect_value(t, checked, step.checked)
		testing.expect_value(t, [3]bool{a.changed, b.changed, c.changed}, step.changed)
		testing.expect_value(t, choice_value^, step.value)
	}
}
