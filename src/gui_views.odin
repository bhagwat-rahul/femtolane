// TODO(rahul): Rewrite COMPLETELY (can reuse per tab state mgmt)
package main

import "core:fmt"
import ui "gui"
import "gui/draw"
import "profile"

View_State :: union {^ui.Scroll, ^Settings_State, ^Sample_State}

View_States :: struct {
	live: map[u64]View_State,
	design: [dynamic]^ui.Scroll,
	settings: [dynamic]^Settings_State,
	sample: [dynamic]^Sample_State,
}

Settings_State :: struct {
	scroll: ui.Scroll,
	presets_closed: bool,
	edit: ui.Line_Edit,
	draft: [128]byte,
}

Sample_State :: struct {
	scroll: ui.Scroll,
	edit: ui.Line_Edit,
	draft: [128]byte,
	prefix: [dynamic; 128]byte,
	shares: [3]f32,
	selection: ui.Selection,
}

// Paint borrows editor pointers until end_frame, including across map growth.
view_state :: proc(s: ^View_States, id: u64, pool: ^[dynamic]^$T, preview := false) -> ^T {
	p := s.live[id].(^T) or_else nil
	if preview { return new_clone(p^, context.temp_allocator) if p != nil else new(T, context.temp_allocator) }
	if p == nil {
		if len(pool) != 0 { p = pop(pool); p^ = {} } else { p = new(T) }
		s.live[id] = p
	}
	return p
}

// Process duplicates before any subsequent close of their source. Editors
// rebind their buffer to the destination's own draft when built.
prepare_views :: proc(s: ^View_States, events: []ui.Dock_Event) {
	for e in events {
		switch e.kind {
		case .Duplicate:
			switch p in s.live[e.source] {
			case ^ui.Scroll: view_state(s, e.tab, &s.design)^ = p^
			case ^Settings_State: view_state(s, e.tab, &s.settings)^ = p^
			case ^Sample_State: view_state(s, e.tab, &s.sample)^ = p^
			}
		case .Close:
			recycle_view(s, s.live[e.tab])
			delete_key(&s.live, e.tab)
		}
	}
}

recycle_view :: proc(s: ^View_States, value: View_State) {
	switch p in value {
	case ^ui.Scroll: append(&s.design, p)
	case ^Settings_State: append(&s.settings, p)
	case ^Sample_State: append(&s.sample, p)
	}
}

build_view :: proc(ws: ^Workspace, tab: ui.Dock_Tab, viewport: ui.Vec) {
	profile.scope(view_names[View(tab.kind)])
	s := &ws.views
	switch View(tab.kind) {
	case .Layout: ui.canvas("Workspace", draw_canvas, rawptr(ws))
	case .Design: design_counts(ws, view_state(s, tab.id, &s.design, ui.is_preview()), viewport)
	case .View: view_settings(ws, view_state(s, tab.id, &s.settings, ui.is_preview()), viewport)
	case .Sample: sample_view(view_state(s, tab.id, &s.sample, ui.is_preview()), viewport)
	}
}

sample_view :: proc(state: ^Sample_State, size: ui.Vec) {
	if state.shares == {} {
		state.shares = {0.18, 0.52, 0.30}
		append(&state.prefix, "sample_")
	}
	ui.column(ui.fill(), ui.fill(), align = .Start)
	st := ui.style()
	{
		ui.row(ui.fill(), ui.px(48), padding = {10, 0}, gap = 10)
		ui.label("Row prefix")
		{
			st.width = ui.fill()
			ui.style_scope(st)
			state.edit.buffer = state.draft[:]
			prefixes := [?]string{"sample_", "item_", "row_"}
			edit := ui.combo_box("prefix", &state.edit, string(state.prefix[:]), prefixes[:])
			if edit.committed {
				clear(&state.prefix)
				append(&state.prefix, edit.value)
			}
		}
		if size.x > 490 {
			ui.label("Enter to apply   Esc to cancel" if state.edit.editing else "100,000 sample rows", size = 15)
		}
	}
	ui.divider()
	count :: 100_000
	height := max(0, size.y - 48 - 1 - 28)
	width := max(0, size.x - ui.SCROLL_BAR)
	titles := [?]string{"  Row", "  Name", "  Group"}
	ui.table("sample", state.shares[:], width)
	ui.table_header(titles[:], 28)
	rows := ui.scroll_list("rows", &state.scroll, {size.x, height}, count, 26, &state.selection)
	lo, hi := min(state.selection.cursor, state.selection.mark), max(state.selection.cursor, state.selection.mark)
	for i in rows.first..<rows.end {
		selected := i >= lo && i <= hi
		ui.tag_scope({.Selected} if selected else {})
		bg := ui.color(.PanelAlt) if i%2 == 0 else draw.Color{}
		if selected { bg = ui.color(.Selected) }
		ui.table_row(u64(i), background = bg)
		cells := [?]string{fmt.tprintf("  %d", i+1), fmt.tprintf("  %s%d", string(state.prefix[:]), i+1), fmt.tprintf("  %d", i/100+1)}
		for text in cells {
			ui.table_cell()
			ui.label(text)
		}
	}
}

design_counts :: proc(ws: ^Workspace, scroll: ^ui.Scroll, size: ui.Vec) {
	names := [?]string{"LEF macros", "Liberty libraries", "Instances", "Nets"}
	if size.x < 200 { names = {"Macros", "Libs", "Insts", "Nets"} }
	ui.scroll_container("counts", scroll, size)
	ui.column(ui.fill(), {minimum = size.y}, padding = {10, 14}, gap = 11, background = ui.color(.PanelAlt))
	for name, i in names {
		ui.row(ui.fill())
		ui.label(name, size = 16, tags = {.Weak})
		ui.spacer()
		ui.label(ws.counts[i])
	}
}

view_settings :: proc(ws: ^Workspace, state: ^Settings_State, size: ui.Vec) {
	st := ui.style()
	narrow := size.x < 220
	if narrow { st.padding.x = 4 }
	presets := !state.presets_closed
	ui.scroll_container("settings", &state.scroll, size)
	ui.column(ui.fill(), {minimum = size.y}, padding = {4 if narrow else 12, 14}, gap = 6, align = .Start, background = ui.color(.PanelAlt))
	st.width = ui.fill()
	ui.style_scope(st)
	ui.label("Workspace")
	mark := ui.toggle_switch("Center###mark" if narrow else "Center mark###mark", &ws.center_mark)
	ui.tooltip(mark, "Show the center mark on the layout canvas")
	ui.spacer(ui.px(4))
	ui.label("Grid pattern")
	if narrow {
		patterns := [?]string{"Dots", "Lines"}
		ui.dropdown("pattern", patterns[:], &ws.pattern)
	} else {
		ui.row(ui.fill(), gap = 6)
		ui.radio("Dots", &ws.pattern, 0)
		ui.radio("Lines", &ws.pattern, 1)
	}
	ui.spacer(ui.px(4))
	if ui.tree_node("Presets###presets" if narrow else "Spacing presets###presets", &presets).changed { state.presets_closed = !presets }
	if presets {
		names := [?]string{"Fine", "Normal", "Coarse"}
		for name, i in names {
			value := 12 << uint(i)
			label := fmt.tprintf("%d px###%s", value, name) if narrow else fmt.tprintf("%-9s %d px###%s", name, value, name)
			ui.selectable(label, &ws.spacing, value, depth = 1)
		}
	}
	ui.slider("Spacing", &ws.spacing, 12, 60)
	state.edit.buffer = state.draft[:]
	if ui.number_field("Spacing (px)###spacing_value", &state.edit, &ws.spacing, 12, 60).committed { ui.request_frame() }
}

draw_canvas :: proc(r: draw.Bounds, input: ui.Signal, data: rawptr) {
	ws := cast(^Workspace)data
	mouse := ui.mouse_position()
	step := f32(ws.spacing)
	line := ui.color(.TextWeak)
	line.a *= 0.22
	if ws.grid && ws.pattern == 1 {
		for x := r.x + step/2; x < r.z; x += step { draw.rect({x, r.y, x+1, r.w}, line) }
	}
	for y := r.y + step/2; ws.grid && y < r.w; y += step {
		if ws.pattern == 1 {
			draw.rect({r.x, y, r.z, y+1}, line)
			continue
		}
		for x := r.x + step/2; x < r.z; x += step {
			d := [2]f32{x, y} - mouse
			light := max(0, 1 - (d.x * d.x + d.y * d.y) / (120 * 120))
			dot := line
			dot.a *= 1 + 2 * light
			draw.rect({x - 1, y - 1, x + 1, y + 1}, dot, 1)
		}
	}

	if ws.center_mark { draw_center_mark((r.xy + r.zw) * 0.5) }
	if input.active {
		anchor := mouse - input.drag_delta
		box := draw.Bounds{min(anchor.x, mouse.x), min(anchor.y, mouse.y), max(anchor.x, mouse.x), max(anchor.y, mouse.y)}
		draw.rect(box, ui.color(.Drop))
		draw.rect(box, ui.color(.Accent), stroke = 1)
	}
}

draw_center_mark :: proc(center: ui.Vec) {
	x, y := center.x - 48, center.y - 69
	draw.rect({x, y, x + 96, y + 96}, ui.color(.Button), 22, bottom = ui.color(.PanelAlt))
	draw.rect({x, y, x + 96, y + 96}, ui.color(.Border), 22, 1)
	for i in 0..<3 {
		top := y + 22 + f32(i) * 20
		draw.rect({x + 22, top, x + 74 - f32(i) * 17, top + 12}, ui.color(.Accent), 3, bottom = ui.color(.Focus))
	}

	label := draw.run("femtolane", 26)
	draw.text({center.x - label.dim.x * 0.5, y + 112}, label, ui.color(.Text))
}
