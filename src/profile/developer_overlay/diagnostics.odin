package developer_overlay

@(require) import ui "../../gui"
@(require) import "../../gui/draw"
import profile ".."

when profile.ENABLED {
	@(private)
	draw_diagnostics :: proc(data: rawptr, count: int) {
		d := cast(^State)data
		if !(d.heatmap || d.focus || d.clips) { return }
		// Count workspace box centers, never the inspector itself.
		CELL :: 32
		_, window, _ := ui.box_geometry(0)
		size := window.zw
		cols, rows := int(size.x)/CELL+1, int(size.y)/CELL+1
		bins: []int
		if d.heatmap { bins = make([]int, cols*rows, context.temp_allocator) }
		hot, focus, active := ui.hovered_key(), ui.focused_key(), ui.active_key()
		for index in 1..<count {
			key, bounds, r := ui.box_geometry(index)
			if r.x >= r.z || r.y >= r.w { continue }
			if d.heatmap {
				p := (bounds.xy + bounds.zw) / 2
				if ui.inside(r, p) && ui.inside(window, p) { bins[int(p.y)/CELL*cols + int(p.x)/CELL] += 1 }
			}
			if d.clips { draw.rect(r, ui.color(.Warning), 0, 1) }
			if d.focus && key != 0 {
				if key == hot { draw.rect(r, ui.color(.Info), 2, 2) }
				if key == focus { draw.rect(r, ui.color(.Success), 2, 2) }
				if key == active { draw.rect(r, ui.color(.Error), 2, 2) }
			}
		}
		for density, i in bins {
			if density == 0 { continue }
			x, y := f32(i%cols*CELL), f32(i/cols*CELL)
			t := min(1, f32(density)/10)
			tint := ui.color(.Info) * (1-t) + ui.color(.Error) * t
			tint.a *= 0.38
			draw.rect({x,y,x+CELL,y+CELL}, tint)
		}
	}
}
