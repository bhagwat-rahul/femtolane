#+private
package main

import "core:testing"
import ui "gui"
import "gui/draw"
import "platform"
import "profile"

@(test)
test_view_duplicate_and_close :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	ws := new(Workspace)
	d := &ws.dock
	p := ui.reset_dock(d, nil)
	s := &ws.views
	ui.add_tab(d, p, {kind = int(View.Sample)}, 0)
	first := p.tabs[0].id
	original := view_state(s, first, &s.sample)
	original.draft[0] = 'a'
	ui.add_tab(d, p, p.tabs[0], 1)
	ui.add_tab(d, p, p.tabs[1], 2)
	append(&d.events, ui.Dock_Event{kind = .Close, tab = first})
	prepare_views(s, d.events[:])
	second, third := p.tabs[1].id, p.tabs[2].id
	view_state(s, second, &s.sample).draft[0] = 'b'
	view_state(s, third, &s.sample, true).draft[0] = 'c'
	testing.expect(t, first not_in s.live && view_state(s, third, &s.sample).draft[0] == 'a')
	fresh := view_state(s, third+1, &s.sample)
	testing.expect(t, fresh == original && fresh.draft[0] == 0)
	workspace_command(ws, .ResetLayout)
	testing.expect_value(t, len(s.live), 0)
}

@(test)
test_profile_build :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	enabled :: ODIN_DEBUG && #config(FEMTOLANE_PROFILE, false)
	probe :: proc(called: ^bool) -> string {
		called^ = true
		return "probe"
	}
	called := false
	profile.scope(probe(&called))
	testing.expect_value(t, called, enabled)
	u: ui.UI
	bindings := [?]string{`{"F8":"ToggleCapture"}`, `{"F8":"ToggleDevMenu"}`}
	for data in bindings {
		testing.expect_value(t, ui.configure_keys(&u, data) == "", enabled)
	}
}

@(test)
test_command_palette :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	draw.init()
	defer draw.destroy()
	ws := new(Workspace)
	ws.grid = true
	u := &ws.controls
	u.app, u.on_command = ws, workspace_command
	testing.expect_value(t, ui.configure_keys(u, `{"F8":"ToggleGrid"}`), "")
	w := platform.Window{scale = 1, focused = true}
	steps := [?]struct { before: []platform.Button, text: string, after: []platform.Button, grid: bool, scale: int, open: bool }{
		{{.F1}, "grid", {.Enter}, false, 0, false},
		{{.F1}, "F8", {.Enter}, true, 0, false},
		{{.F1}, "zoom", {.Down, .Enter}, true, -1, false},
		{{.F1}, "missing", {.Enter}, true, -1, true},
		{nil, "", {.Escape}, true, -1, false},
		{{.F1}, "grid", {.Escape}, true, -1, false},
		{{.F1, .Down}, "zoom", {.Enter}, true, 0, false},
		{{.F1}, "dots", {.Enter}, false, 0, false},
		{{.F1}, "grid", nil, false, 0, true},
		{nil, "", {.MouseLeft}, true, 0, false},
	}
	for step in steps {
		clear(&w.events)
		for k in step.before { append(&w.events, platform.Event{kind = .Press, key = k}) }
		for c in step.text { append(&w.events, platform.Event{kind = .Text, codepoint = c}) }
		for k in step.after {
			if k == .MouseLeft {
				// Use the sole result's actual bounds, independent of layout and scale.
				for r in u.menu_ui.regions {
					if r.cursor != .Hand { continue }
					w.mouse = (r.bounds.xy + r.bounds.zw) / 2
					append(&w.events, platform.Event{kind = .Press, key = k, pos = w.mouse},
					       platform.Event{kind = .Release, key = k, pos = w.mouse})
				}
			} else { append(&w.events, platform.Event{kind = .Press, key = k}) }
		}
		for _ in 0..<5 {
			size := draw.begin_frame({800,600}, 1, {})
			ui.begin_frame(u, size, &w)
			if ui.context_menu_is_open(PALETTE) { command_palette(&ws.palette, size); ui.dispatch_commands() }
			ui.end_frame()
			draw.end_frame()
			clear(&w.events)
			if len(u.pending) == 0 { break }
		}
		testing.expect_value(t, ws.grid, step.grid)
		testing.expect_value(t, u.scale_steps, step.scale)
		testing.expect_value(t, u.menu.key == PALETTE, step.open)
	}
}
