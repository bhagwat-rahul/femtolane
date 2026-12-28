package draw

import "../render"

// Top-left origin, logical window units. Bounds are [left, top, right, bottom].
Bounds :: render.Bounds
Color :: render.Color

@(private)
Frame :: struct {
	rects: [dynamic]render.RectInstance,
	clips: [dynamic]Bounds, // framebuffer pixels
	scale, opacity: f32,
	pixels: [2]i32,
	projection: [2]f32,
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
	delete(frame.rects)
	free(frame)
	frame = nil
}

begin_frame :: proc(pixels: [2]i32, scale: f32, background: Color) -> [2]f32 {
	clear(&frame.rects)
	clear(&frame.clips)
	frame.clear = background
	frame.opacity = 1
	if frame.scale != 0 && frame.scale != scale { reset_glyphs() }
	frame.scale = scale
	frame.pixels = pixels
	size := [2]f32{f32(pixels.x), f32(pixels.y)}
	frame.projection = [2]f32{2, -2} / size
	append(&frame.clips, Bounds{0, 0, size.x, size.y})
	return size / scale
}

end_frame :: proc() -> render.Frame {
	assert(len(frame.clips) == 1, "unbalanced GUI clip stack")
	return {pixels = frame.pixels, clear = frame.clear, rects = frame.rects[:], atlas = atlas_update()}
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
	append(&f.rects, render.RectInstance{
		bounds = bounds, visible = visible,
		top = {top.r, top.g, top.b, top.a * f.opacity},
		bottom = {bottom.r, bottom.g, bottom.b, bottom.a * f.opacity},
		style = {a, b, f.projection.x, f.projection.y},
	})
}
