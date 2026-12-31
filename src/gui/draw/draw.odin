package draw

import "core:math"
import "../render"

// Top-left origin, logical window units. Bounds are [left, top, right, bottom].
Bounds :: render.Bounds
Color :: render.Color

@(private)
Frame :: struct {
	rects: [dynamic]render.RectInstance,
	grids: [dynamic]render.GridDraw,
	clips: [dynamic]Bounds, // framebuffer pixels
	scale, opacity: f32,
	pixels: [2]i32,
	clear: Color,
}

@(private)
@thread_local frame: ^Frame

init :: proc() {
	frame = new(Frame)
	init_font()
	// Reuse the GUI arena's backing storage instead of zeroing the whole batch every frame.
	frame.clips = make([dynamic]Bounds, 0, 8)
	frame.rects = make([dynamic]render.RectInstance, 0, 2048)
}

destroy :: proc() {
	destroy_font()
	delete(frame.clips)
	delete(frame.grids)
	delete(frame.rects)
	free(frame)
	frame = nil
}

begin_frame :: proc(pixels: [2]i32, scale: f32, background: Color) -> [2]f32 {
	assert(pixels.x <= 65535 && pixels.y <= 65535, "GUI clip edges must fit in u16")
	clear(&frame.rects)
	clear(&frame.grids)
	clear(&frame.clips)
	frame.clear = background
	frame.opacity = 1
	if frame.scale != 0 && frame.scale != scale { reset_glyphs() }
	frame.scale = scale
	frame.pixels = pixels
	size := [2]f32{f32(pixels.x), f32(pixels.y)}
	append(&frame.clips, Bounds{0, 0, size.x, size.y})
	return size / scale
}

end_frame :: proc() -> render.Frame {
	assert(len(frame.clips) == 1, "unbalanced GUI clip stack")
	return {pixels = frame.pixels, clear = frame.clear, rects = frame.rects[:], grids = frame.grids[:], atlas = atlas_update()}
}

dot_grid :: proc(bounds: Bounds, mouse: [2]f32, step: f32, color: Color) {
	assert(step > 0)
	f := frame
	origin := bounds.xy + step/2
	if origin.x >= bounds.z || origin.y >= bounds.w { return }
	columns := u32(math.ceil((bounds.z-origin.x)/step))
	rows := u32(math.ceil((bounds.w-origin.y)/step))
	clip := intersect_clip(f, bounds*f.scale)
	if clip.x >= clip.z || clip.y >= clip.w { return }
	append(&f.grids, render.GridDraw{
		params = {clip = clip, color = {color.r, color.g, color.b, color.a*f.opacity}, origin = origin, mouse = mouse, step = step, scale = f.scale, columns = columns},
		first = u32(len(f.rects)), count = columns*rows,
	})
}

@(private)
intersect_clip :: proc(f: ^Frame, b: Bounds) -> Bounds {
	c := f.clips[len(f.clips) - 1]
	return {max(b.x, c.x), max(b.y, c.y), min(b.z, c.z), min(b.w, c.w)}
}

push_clip :: proc(bounds: Bounds) {
	f := frame
	append(&f.clips, intersect_clip(f, bounds * f.scale))
}

pop_clip :: proc() {
	assert(len(frame.clips) > 1, "no GUI clip to pop")
	pop(&frame.clips)
}

@(private)
restore_opacity :: proc(previous: f32) { frame.opacity = previous }

@(deferred_out=restore_opacity)
opacity_scope :: proc(alpha: f32) -> f32 {
	previous := frame.opacity
	frame.opacity *= alpha
	return previous
}

// Keep the original bounds for shading: clipping must not move corners or restart a gradient.
rect :: proc(bounds: Bounds, color: Color, radius: f32 = 0, stroke: f32 = 0, bottom: Maybe(Color) = nil) {
	r := clamp(radius, 0, 0.5 * min(bounds.z - bounds.x, bounds.w - bounds.y))
	f := frame
	push_rect(f, bounds * f.scale, color, bottom.? or_else color, r * f.scale, max(stroke, 0) * f.scale)
}

@(private)
push_rect :: proc(f: ^Frame, bounds: Bounds, top, bottom: Color, a, b: f32) {
	visible := intersect_clip(f, bounds)
	if visible.x >= visible.z || visible.y >= visible.w { return }
	// A pixel is inside [lo, hi) if its center at i + 0.5 is inside.
	clip: [4]u16
	for edge, i in visible { clip[i] = u16(math.ceil(edge - 0.5)) }
	if clip.x == clip.z || clip.y == clip.w { return }
	append(&f.rects, render.RectInstance{
		bounds = bounds, visible = clip,
		top = {top.r, top.g, top.b, top.a * f.opacity},
		bottom = {bottom.r, bottom.g, bottom.b, bottom.a * f.opacity},
		style = {a, b},
	})
}
