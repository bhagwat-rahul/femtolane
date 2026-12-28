package render

import "../../profile"

// Top-left origin, framebuffer pixels. Bounds are [left, top, right, bottom].
Bounds :: distinct [4]f32
Color :: distinct [4]f32

// Five consecutive float4 attributes, in framebuffer pixels and straight RGBA.
RectInstance :: struct {
	bounds, visible: Bounds,
	top, bottom: Color,
	style: [4]f32, // radius and stroke (or negative glyph origin), pixel-to-NDC scale
}
#assert(size_of(RectInstance) == 80)

// An R8 image and the subregion to copy, with the full image width as row stride.
Atlas_Update :: struct {
	data: []byte,
	size: [2]int,
	dirty: [4]int,
}

// The single UI pass borrows CPU storage until submit returns.
Frame :: struct {
	pixels: [2]i32,
	clear: Color,
	rects: []RectInstance,
	atlas: Atlas_Update,
}

init :: proc() -> string {
	if err := backend_init(); err != "" {
		backend_destroy()
		return err
	}
	return ""
}

destroy :: proc{backend_destroy}

when profile.ENABLED { draw_calls: int }

submit :: proc(frame: Frame) -> string {
	profile.scope(#procedure)
	when profile.ENABLED { draw_calls = 0 }
	if frame.atlas.data != nil {
		profile.scope("Upload font atlas")
		if err := upload_atlas(frame.atlas); err != "" { return err }
	}
	return backend_submit(frame)
}

// Shared by MSL, GLSL and HLSL. Each backend only supplies stage inputs and outputs.
@(private)
RECT_SHADER :: `
float4 rect_position(float2 p, float4 style) {
    return float4(p * style.zw + float2(-1.0, 1.0), 0.0, 1.0);
}
float4 rect_local(float2 p, float4 bounds) {
    float2 extent = (bounds.zw - bounds.xy) * 0.5;
    return float4(p - bounds.xy - extent, extent);
}
float4 rect_color(float4 a, float4 b, float4 local_pos) {
    return a + (b - a) * (0.5 + 0.5 * local_pos.y / local_pos.w);
}
float2 rect_style(float2 p, float4 bounds, float4 style) {
    return style.x < 0.0 ? style.xy - (p - bounds.xy) : style.xy;
}
float4 shade_rect(float4 color, float4 local_pos, float2 style) {
    float2 d = abs(local_pos.xy) - local_pos.zw + style.x;
    float dist = length(max(d, float2(0.0, 0.0))) + min(max(d.x, d.y), 0.0) - style.x;
    float coverage = clamp(0.5 - dist, 0.0, 1.0);
    if (style.y > 0.0) coverage -= clamp(0.5 - dist - style.y, 0.0, 1.0);
    return float4(color.rgb, color.a * coverage);
}
`
