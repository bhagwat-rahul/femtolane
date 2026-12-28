// TODO(rahul): Rewrite partially for our GUI
package main

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:time"
import "command"
import ui "gui"
import "gui/draw"
import "platform"
import "gui/render"
import "profile"
@(require) import "profile/developer_overlay"

GUI_Loop :: struct {
	workspace: ^Workspace,
	scratch: ^virtual.Arena,
	ctx: runtime.Context,
	err: string,
}

run_gui :: proc(session: ^CommandSession) -> int {
	if err := platform.open("femtolane"); err != "" {
		fmt.eprintln(err)
		return 1
	}
	defer platform.close()

	// Keep the design database independent of the window and its draw buffers.
	storage := virtual.Arena{flags = {.Single_Thread}}
	ensure(virtual.arena_init_growing(&storage) == nil, "Cannot initialize GUI arena")
	defer virtual.arena_destroy(&storage)
	context.allocator = virtual.arena_allocator(&storage)

	scratch := virtual.Arena{flags = {.Single_Thread}}
	ensure(virtual.arena_init_growing(&scratch) == nil, "Cannot initialize GUI frame arena")
	defer virtual.arena_destroy(&scratch)
	context.temp_allocator = virtual.arena_allocator(&scratch)

	if err := render.init(); err != "" {
		fmt.eprintln(err)
		return 1
	}
	defer render.destroy()
	draw.init()
	defer draw.destroy()
	ws := workspace_init(session)
	when profile.ENABLED { ws.dev = developer_overlay.init(&ws.controls, &storage, &scratch) }
	loop := GUI_Loop{workspace = ws, scratch = &scratch, ctx = context}
	for deadline := time.tick_now(); platform.pump(deadline, redraw_during_resize, &loop); {
		deadline = {}
		defer virtual.arena_free_all(&scratch)
		if loop.err != "" { break }
		if platform.state.minimized || min(platform.state.pixels.x, platform.state.pixels.y) <= 0 { continue }
		loop.err = gui_frame(ws)
		if loop.err != "" { break }
		when profile.ENABLED { developer_overlay.apply_capture(ws.dev, &ws.controls) }
		platform.set_cursor(ws.controls.cursor)
		deadline = ws.controls.deadline
	}
	if loop.err != "" { fmt.eprintln(loop.err); return 1 }
	return 0
}

redraw_during_resize :: proc(data: rawptr) {
	profile.scope(#procedure)
	loop := cast(^GUI_Loop)data
	if loop.err != "" { return }
	// Native callbacks have their own Odin context. Borrow the GUI allocators
	// and rewind only the redraw, preserving input already queued by the pump.
	context = loop.ctx
	temp := virtual.arena_temp_begin(loop.scratch)
	defer virtual.arena_temp_end(temp)
	loop.err = gui_frame(loop.workspace)
}

gui_frame :: proc(ws: ^Workspace) -> string {
	profile.scope(#procedure)
	when profile.ENABLED { start := developer_overlay.begin_frame(ws.dev, platform.state.redrawing) }
	scale := platform.state.scale * ui.ui_scale(&ws.controls)
	size := draw.begin_frame(platform.state.pixels, scale, ui.active_theme(ws.theme).colors[.Background])
	draw_workspace(ws, size)
	batch := draw.end_frame()
	when profile.ENABLED { submit := time.tick_now() }
	err := render.submit(batch)
	when profile.ENABLED { developer_overlay.record_frame(ws.dev, batch, start, submit) }
	return err
}

View :: enum { Layout, Design, View, Sample }
view_commands :: [View]command.ID{.Layout = .ShowLayout, .Design = .ShowDesign, .View = .ShowView, .Sample = .ShowSample}
view_names: [View]string
BAR_H :: 44

default_layout :: proc(d: ^ui.Dock) {
	design := ui.reset_dock(d, slice.enumerated_array(&view_names))
	layout := ui.split_panel(d, design, .X, true)
	design.share, layout.share = 0.26, 0.74
	settings := ui.split_panel(d, design, .Y, true)
	design.share, settings.share = 0.35, 0.65
	ui.add_tab(d, design, {kind = int(View.Design)}, 0)
	ui.add_tab(d, settings, {kind = int(View.View)}, 0)
	ui.add_tab(d, layout, {kind = int(View.Layout)}, 0)
	ui.add_tab(d, layout, {kind = int(View.Sample)}, 1)
}

@(private)
Developer_State :: ^developer_overlay.State when profile.ENABLED else struct {}

Workspace :: struct {
	controls: ui.UI,
	theme: ui.Theme_Settings,
	dock: ui.Dock,
	counts: [4]string,
	views: View_States,
	palette: Palette,
	grid, center_mark: bool,
	pattern, spacing: int,
	dev: Developer_State,
}

workspace_init :: proc(s: ^CommandSession) -> ^Workspace {
	g := &s.db.netlist_data.hypergraph
	ws := new(Workspace)
	ws^ = {
		controls = {app = ws, on_command = workspace_command},
		grid = true, center_mark = true, spacing = 24,
		counts = {fmt.aprint(len(s.db.lef_data.macros)), fmt.aprint(len(s.db.liberty_data)),
		          fmt.aprint(len(g.connectivity.instance_cell)), fmt.aprint(name_count(&g.nets))},
	}
	for id, view in view_commands { view_names[view] = command.info[id].label }
	default_layout(&ws.dock)
	if path := os.get_env("FEMTOLANE_THEME", context.temp_allocator); path != "" {
		data, err := os.read_entire_file(path, context.temp_allocator)
		if err != nil {
			fmt.eprintln(path, err, "using dark theme")
		} else if _, problem := ui.configure_theme(&ws.theme, string(data)); problem != "" {
			fmt.eprintln(path, problem, "using dark theme")
		}
	}
	if path := os.get_env("FEMTOLANE_KEYMAP", context.temp_allocator); path != "" {
		data, err := os.read_entire_file(path, context.temp_allocator)
		if err != nil {
			fmt.eprintln(path, err, "using default shortcuts")
		} else if problem := ui.configure_keys(&ws.controls, string(data)); problem != "" {
			fmt.eprintln(path, problem, "using default shortcuts")
		}
	}
	return ws
}

workspace_command :: proc(app: rawptr, id: command.ID) -> bool {
	ws := cast(^Workspace)app
	when profile.ENABLED {
		if id == .ToggleCapture { ws.dev.toggle_capture = !ws.dev.toggle_capture }
		if id == .ToggleDevMenu { ws.dev.open = !ws.dev.open }
	}
	#partial switch id {
	case .OpenPalette:
		ws.palette = {}
		ws.palette.edit.buffer = ws.palette.text[:]
		ws.palette.edit.blink_start = ui.frame_time()
		ui.open_context_menu(PALETTE, modal = true)
	case .ToggleGrid: ws.grid = !ws.grid
	case .ToggleTheme:
		ws.theme.mode = .Light if ws.theme.mode == .Dark else .Dark
		ui.request_frame()
	case .ResetLayout:
		for _, value in ws.views.live { recycle_view(&ws.views, value) }
		clear(&ws.views.live)
		default_layout(&ws.dock)
		return true
	case:
		for cmd, view in view_commands {
			if cmd == id { ui.show_view(&ws.dock, int(view)); return true }
		}
	}
	return false
}

draw_workspace :: proc(ws: ^Workspace, size: ui.Vec) {
	profile.scope(#procedure)
	d := &ws.dock
	bounds := draw.Bounds{0, min(BAR_H, size.y), size.x, size.y}
	ui.begin_dock_frame(d, &ws.controls, size, &platform.state, bounds, ui.active_theme(ws.theme))
	workspace_toolbar(ws, size.x)
	ui.dispatch_commands()
	if ui.context_menu_is_open(PALETTE) {
		command_palette(&ws.palette, size)
		ui.dispatch_commands()
	}
	prepare_views(&ws.views, d.events[:])
	when profile.ENABLED {
		ui.end_dock_frame(ws, build_view, proc(app: ^Workspace, extent: ui.Vec) {
			developer_overlay.developer_menu(app.dev, extent, BAR_H, app.dock.focus)
		})
	} else {
		ui.end_dock_frame(ws, build_view)
	}
}
