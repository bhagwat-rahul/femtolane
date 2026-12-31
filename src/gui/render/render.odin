package render

import "core:mem"
import "../../gpu"
import "../../profile"

// Top-left origin, framebuffer pixels. Bounds are [left, top, right, bottom].
Bounds :: distinct [4]f32
Color :: distinct [4]f32

// Matches Rect in rect.bento. The shader reads the four pixel edges as two packed words.
RectInstance :: struct {
	bounds: Bounds,
	top, bottom: Color,
	style: [2]f32, // radius and stroke, or negative glyph origin
	visible: [4]u16,
}
#assert(size_of(RectInstance) == 64)

Atlas_Update :: struct {
	data: []byte,
	stride, offset, size: int,
}

@(private)
Params :: struct {projection: [2]f32, stride: u32}

Grid :: struct {
	clip: Bounds,
	color: Color,
	origin, mouse, projection: [2]f32,
	step, scale: f32,
	columns: u32,
}
#assert(size_of(Grid) == 68)

GridDraw :: struct {params: Grid, first, count: u32}

@(private)
ui: struct {
	queue: gpu.Queue,
	pipeline, grid: gpu.Pipeline,
	atlas: gpu.Buffer,
	stride: u32,
}

// The single UI pass borrows CPU storage until submit returns.
Frame :: struct {
	pixels: [2]i32,
	clear: Color,
	rects: []RectInstance,
	grids: []GridDraw,
	atlas: Atlas_Update,
}

init :: proc() -> string {
	if err := gpu.init(); err != "" { gpu.destroy(); return err }
	pipeline, err := gpu.create_pipeline({
		vertex = {#load("../../../build/rect.vs", gpu.ShaderCode), "vs"},
		fragment = {#load("../../../build/rect.ps", gpu.ShaderCode), "ps"},
		topology = .Triangle_Strip, blend = true,
	})
	if err != "" { gpu.destroy(); return err }
	grid, grid_err := gpu.create_pipeline({
		vertex = {#load("../../../build/grid.vs", gpu.ShaderCode), "vs"},
		fragment = {#load("../../../build/grid.ps", gpu.ShaderCode), "ps"},
		topology = .Triangle_Strip, blend = true,
	})
	if grid_err != "" { gpu.destroy_pipeline(pipeline); gpu.destroy(); return grid_err }
	ui.grid = grid
	ui.pipeline = pipeline
	return ""
}

destroy :: proc() {
	gpu.wait_idle()
	gpu.destroy_pipeline(ui.grid)
	gpu.destroy_buffer(&ui.atlas)
	gpu.destroy_pipeline(ui.pipeline)
	delete(ui.queue.commands)
	ui = {}
	gpu.destroy()
}

submit :: proc(frame: Frame) -> string {
	profile.scope(#procedure)
	q := &ui.queue
	gpu.reset(q, frame.pixels)
	if a := frame.atlas; a.data != nil {
		ui.stride = u32(a.stride)
		gpu.upload(q, {&ui.atlas, a.data, a.offset, a.size})
	}
	gpu.begin_render(q, {([4]f32)(frame.clear), mem.slice_to_bytes(frame.rects), &ui.atlas})
	params := Params{{2/f32(frame.pixels.x), -2/f32(frame.pixels.y)}, ui.stride}
	first: u32
	for &g in frame.grids {
		if g.first > first {
			gpu.draw(q, {pipeline = ui.pipeline, vertices = 4, instances = g.first-first, first_instance = first, constants = mem.ptr_to_bytes(&params)})
		}
		g.params.projection = params.projection
		gpu.draw(q, {pipeline = ui.grid, vertices = 4, instances = g.count, constants = mem.ptr_to_bytes(&g.params)})
		first = g.first
	}
	if first < u32(len(frame.rects)) {
		gpu.draw(q, {pipeline = ui.pipeline, vertices = 4, instances = u32(len(frame.rects))-first, first_instance = first, constants = mem.ptr_to_bytes(&params)})
	}
	return gpu.submit(q)
}
