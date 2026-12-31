package developer_overlay

@(require) import "core:fmt"
@(require) import "core:mem/virtual"
@(require) import "core:time"
@(require) import "../../gpu"
@(require) import ui "../../gui"
@(require) import "../../gui/draw"
@(require) import "../../gui/render"
import profile ".."

when profile.ENABLED {
	Dev_Section :: enum { Profiler, Performance, Rendering, Memory, Inspector, Debug }

	State :: struct {
		open, toggle_capture, capture_error, refresh, lag: bool,
		expanded: [Dev_Section]bool,
		scroll: ui.Scroll,
		ui_stats: ui.Metrics,
		heatmap, focus, clips: bool,
		storage, scratch: ^virtual.Arena,
		history: [64]time.Duration,
		graph_scale: time.Duration,
		next: int,
		build, layout, paint, submit: time.Duration,
		instances, calls, uploads, boxes: int,
		used, peak, persistent: uint,
	}

	init :: proc(controls: ^ui.UI, storage, scratch: ^virtual.Arena) -> ^State {
		d := new(State)
		d.storage, d.scratch = storage, scratch
		d.expanded = {.Profiler = true, .Performance = true, .Rendering = true, .Memory = true, .Inspector = false, .Debug = false}
		d.ui_stats = {inspect = draw_diagnostics, data = d}
		controls.metrics = &d.ui_stats
		return d
	}

	// Change capture only after the frame's last profiling scope has ended.
	apply_capture :: proc(d: ^State, controls: ^ui.UI) {
		if !d.toggle_capture { return }
		d.toggle_capture, d.capture_error = false, false
		controls.deadline = time.tick_now()
		if profile.capturing() {
			profile.stop()
			fmt.eprintln("Stopped capture:", profile.TRACE_PATH)
		} else if profile.start(profile.TRACE_PATH) {
			fmt.eprintln("Recording:", profile.TRACE_PATH)
		} else {
			d.capture_error = true
			fmt.eprintln("Cannot open", profile.TRACE_PATH)
		}
	}

	begin_frame :: proc(d: ^State, redrawing: bool) -> time.Tick {
		// Keep simulated lag out of the build timing and native resize callbacks.
		if d.lag && !redrawing {
			profile.scope("Simulated lag")
			time.sleep(300 * time.Millisecond)
		}
		return time.tick_now()
	}

	// Snapshot a completed frame before the scratch arena is rewound. The pane
	// reads only the previous sample, including the cost of drawing the pane itself.
	record_frame :: proc(d: ^State, batch: render.Frame, start, submit: time.Tick) {
		end := time.tick_now()
		d.history[d.next] = time.tick_diff(start, end)
		d.next = (d.next + 1) % len(d.history)
		s := &d.ui_stats
		d.layout, d.paint, d.boxes = s.layout, s.paint, s.boxes
		s.layout, s.paint, s.boxes = 0, 0, 0
		d.build = time.tick_diff(start, submit) - d.layout - d.paint
		d.submit = time.tick_diff(submit, end)
		d.instances, d.calls = len(batch.rects), gpu.draw_calls
		if batch.atlas.data != nil { d.uploads += 1 }
		d.used = virtual.arena_total_used(d.scratch)
		d.peak = max(d.peak, d.used)
		d.persistent = virtual.arena_total_used(d.storage)
	}

	@(private)
	draw_history :: proc(r: draw.Bounds, _: ui.Signal, data: rawptr) {
		d := cast(^State)data
		draw.rect(r, ui.color(.Background), 3)
		step := (r.z-r.x)/len(d.history)
		for i in 0..<len(d.history) {
			t := d.history[(d.next+i)%len(d.history)]
			if t == 0 { continue }
			x := r.x + f32(i)*step
			h := max(1, (r.w-r.y)*f32(t)/f32(d.graph_scale))
			draw.rect({x,r.w-h,x+step-1,r.w}, ui.color(.Accent))
		}
	}

	@(private)
	dev_value :: proc(label, value: string) {
		ui.row(ui.fill(), ui.px(21))
		ui.label(label)
		ui.spacer()
		ui.label(value, ui.color(.Accent))
	}

	developer_menu :: proc(d: ^State, size: ui.Vec, bar_height: f32, p: ^ui.Panel) {
		defer if d.refresh { ui.request_frame() }
		if !d.open { return }
		profile.scope(#procedure)
		x, y := max(0, size.x-366), min(bar_height+12, size.y/4)
		width, height := min(354, size.x), max(0, min(606, size.y-y-12))
		ui.pane({x,y,x+width,y+height}, ui.color(.PanelAlt), name = "###developer_pane")
		ui.id_scope(0x646576)
		st := ui.style()
		st.font_size, st.padding, st.radius = 14, {9,4}, 3
		ui.style_scope(st)
		{
			ui.row(ui.fill(), ui.px(42), padding = {12,0}, background = ui.color(.Toolbar))
			ui.label("Developer", ui.color(.Accent), 18)
			ui.spacer()
			if ui.button("Close").clicked { ui.queue_command({id = .ToggleDevMenu}) }
		}
		ui.scroll_container("sections", &d.scroll, {width,max(0,height-42)})
		ui.column(ui.fill(), padding = {10,8}, gap = 4, align = .Start)
		names := [Dev_Section]string{
			.Profiler = "Profiler", .Performance = "Performance", .Rendering = "Rendering",
			.Memory = "Memory", .Inspector = "UI inspector", .Debug = "Debug toggles",
		}
		for name, section in names {
			{
				header := st
				header.width = ui.fill()
				ui.style_scope(header)
				ui.tree_node(name, &d.expanded[section])
			}
			if !d.expanded[section] { continue }
			ui.column(ui.fill(), padding = {8,3}, align = .Start)
			switch section {
			case .Profiler:
				ui.row(ui.fill(), ui.px(32))
				if ui.button("Stop capture###capture" if profile.capturing() else "Start capture###capture").clicked {
					ui.queue_command({id = .ToggleCapture})
				}
				ui.spacer()
				ui.label("Open failed" if d.capture_error else profile.TRACE_PATH, ui.color(.Accent))
			case .Performance:
				last := d.history[(d.next+len(d.history)-1)%len(d.history)]
				dev_value("CPU frame", fmt.tprintf("%.3f ms", f64(last)/1e6))
				d.graph_scale = time.Millisecond
				for t in d.history { d.graph_scale = max(d.graph_scale, t) }
				dev_value("Last 64 frames", fmt.tprintf("0 - %.2f ms", f64(d.graph_scale)/1e6))
				ui.canvas("64 frames", draw_history, d, height = ui.px(44))
				dev_value("Build", fmt.tprintf("%.1f us", f64(d.build)/1e3))
				dev_value("Layout", fmt.tprintf("%.1f us", f64(d.layout)/1e3))
				dev_value("Paint", fmt.tprintf("%.1f us", f64(d.paint)/1e3))
				dev_value("Submit", fmt.tprintf("%.1f us", f64(d.submit)/1e3))
			case .Rendering:
				dev_value("Rectangle instances", fmt.tprint(d.instances))
				dev_value("Draw calls", fmt.tprint(d.calls))
				dev_value("Atlas uploads (session)", fmt.tprint(d.uploads))
			case .Memory:
				dev_value("Frame arena", fmt.tprintf("%.1f KiB", f64(d.used)/1024))
				dev_value("Frame peak", fmt.tprintf("%.1f KiB", f64(d.peak)/1024))
				dev_value("GUI arena", fmt.tprintf("%.1f KiB", f64(d.persistent)/1024))
			case .Inspector:
				dev_value("UI boxes", fmt.tprint(d.boxes))
				dev_value("Hovered", fmt.tprintf("%016x", ui.hovered_key()))
				dev_value("Active", fmt.tprintf("%016x", ui.active_key()))
				dev_value("Focused", fmt.tprintf("%016x", ui.focused_key()))
				dev_value("Panel / tab", fmt.tprintf("%d / %d", p.id, p.tabs[p.active].id if len(p.tabs) != 0 else 0))
			case .Debug:
				st.width = ui.fill()
				ui.style_scope(st)
				ui.checkbox("Continuous refresh", &d.refresh)
				ui.checkbox("Simulate lag (300 ms)", &d.lag)
				ui.checkbox("Box heatmap", &d.heatmap)
				ui.checkbox("Focus visualization", &d.focus)
				ui.checkbox("Clipping bounds", &d.clips)
			}
		}
	}
}
