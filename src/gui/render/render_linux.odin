#+private
package render

import "../../platform"
import "../../profile"
import gl "vendor:OpenGL"
import "vendor:egl"
import "vendor:x11/xlib"

gpu: struct {
	display: egl.Display,
	surface: egl.Surface,
	ctx: egl.Context,
	atlas_size: [2]int,
}

GLSL :: `#version 330 core
#define float2 vec2
#define float4 vec4
` + RECT_SHADER

VERTEX :: GLSL + `
layout(location=0) in vec4 bounds;
layout(location=1) in vec4 visible;
layout(location=2) in vec4 top;
layout(location=3) in vec4 bottom;
layout(location=4) in vec4 style;
out vec4 local_pos, color;
out vec2 shape;
void main() {
    vec2 p = vec2((gl_VertexID & 1) != 0 ? visible.z : visible.x,
                  (gl_VertexID & 2) != 0 ? visible.w : visible.y);
    gl_Position = rect_position(p, style);
    local_pos = rect_local(p, bounds);
    color = rect_color(top, bottom, local_pos);
    shape = rect_style(p, bounds, style);
}
`

FRAGMENT :: GLSL + `
in vec4 local_pos, color;
in vec2 shape;
uniform sampler2D atlas;
out vec4 result;
void main() {
    if (shape.x < 0.0) result = vec4(color.rgb, color.a * texelFetch(atlas, ivec2(-shape), 0).r);
    else result = shade_rect(color, local_pos, shape);
}
`

backend_init :: proc() -> string {
	native := platform.state.native
	d := egl.GetDisplay(egl.NativeDisplayType(native.display))
	if d == nil || !egl.Initialize(d, nil, nil) { return "Could not initialize EGL on X11" }
	gpu.display = d
	if !egl.BindAPI(egl.OPENGL_API) { return "EGL does not support desktop OpenGL" }

	// CreateSimpleWindow inherits the root visual. EGL must use that same visual.
	attrs := [?]i32{egl.SURFACE_TYPE, egl.WINDOW_BIT, egl.RENDERABLE_TYPE, egl.OPENGL_BIT,
	                egl.RED_SIZE, 8, egl.GREEN_SIZE, 8, egl.BLUE_SIZE, 8, egl.NONE}
	count: i32
	if !egl.ChooseConfig(d, &attrs[0], nil, 0, &count) || count == 0 { return "No EGL window configurations" }
	configs := make([]egl.Config, count, context.temp_allocator)
	if !egl.ChooseConfig(d, &attrs[0], raw_data(configs), count, &count) { return "Could not query EGL configurations" }
	visual := xlib.DefaultVisual(native.display, xlib.DefaultScreen(native.display))
	config: egl.Config
	for candidate in configs[:count] {
		id: i32
		if egl.GetConfigAttrib(d, candidate, egl.NATIVE_VISUAL_ID, &id) && id == i32(visual.visualid) {
			config = candidate
			break
		}
	}
	if config == nil { return "No OpenGL configuration matches the X11 window visual" }
	ctx_attrs := [?]i32{egl.CONTEXT_MAJOR_VERSION, 3, egl.CONTEXT_MINOR_VERSION, 3,
	                    egl.CONTEXT_OPENGL_PROFILE_MASK, egl.CONTEXT_OPENGL_CORE_PROFILE_BIT, egl.NONE}
	gpu.ctx = egl.CreateContext(d, config, nil, &ctx_attrs[0])
	if gpu.ctx == nil { return "The GUI requires OpenGL 3.3 Core" }
	gpu.surface = egl.CreateWindowSurface(d, config, egl.NativeWindowType(uintptr(native.window)), nil)
	if gpu.surface == nil || !egl.MakeCurrent(d, gpu.surface, gpu.surface, gpu.ctx) { return "Could not attach EGL to the window" }
	gl.load_up_to(3, 3, egl.gl_set_proc_address)
	program, ok := gl.load_shaders_source(VERTEX, FRAGMENT)
	if !ok { return "Could not compile OpenGL GUI shaders" }
	gl.UseProgram(program)
	atlas, vao, buffer: u32
	gl.GenTextures(1, &atlas)
	gl.BindTexture(gl.TEXTURE_2D, atlas)
	gl.TexParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
	gl.GenVertexArrays(1, &vao)
	gl.BindVertexArray(vao)
	gl.GenBuffers(1, &buffer)
	gl.BindBuffer(gl.ARRAY_BUFFER, buffer)
	for i: u32 = 0; i < 5; i += 1 {
		gl.EnableVertexAttribArray(i)
		gl.VertexAttribPointer(i, 4, gl.FLOAT, false, size_of(RectInstance), uintptr(i) * 16)
		gl.VertexAttribDivisor(i, 1)
	}
	gl.Enable(gl.BLEND)
	gl.BlendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA)
	return ""
}

backend_destroy :: proc() {
	d := gpu.display
	if d == nil { return }
	// All GL objects belong to this one unshared context.
	egl.MakeCurrent(d, nil, nil, nil)
	if gpu.surface != nil { egl.DestroySurface(d, gpu.surface) }
	if gpu.ctx != nil { egl.DestroyContext(d, gpu.ctx) }
	egl.Terminate(d)
	gpu = {}
}

upload_atlas :: proc(atlas: Atlas_Update) -> string {
	if gpu.atlas_size != atlas.size {
		gl.TexImage2D(gl.TEXTURE_2D, 0, gl.R8, i32(atlas.size.x), i32(atlas.size.y), 0, gl.RED, gl.UNSIGNED_BYTE, nil)
		gpu.atlas_size = atlas.size
	}
	r := atlas.dirty
	gl.PixelStorei(gl.UNPACK_ROW_LENGTH, i32(atlas.size.x))
	gl.TexSubImage2D(gl.TEXTURE_2D, 0, i32(r.x), i32(r.y), i32(r.z - r.x), i32(r.w - r.y),
	                 gl.RED, gl.UNSIGNED_BYTE, &atlas.data[r.y * atlas.size.x + r.x])
	gl.PixelStorei(gl.UNPACK_ROW_LENGTH, 0)
	if gl.GetError() != gl.NO_ERROR { return "Could not upload OpenGL font atlas" }
	return ""
}

backend_submit :: proc(frame: Frame) -> string {
	rects := frame.rects
	gl.Viewport(0, 0, frame.pixels.x, frame.pixels.y)
	c := frame.clear
	gl.ClearColor(c.r, c.g, c.b, c.a)
	gl.Clear(gl.COLOR_BUFFER_BIT)
	if len(rects) > 0 {
		profile.scope("Upload and draw instances")
		gl.BufferData(gl.ARRAY_BUFFER, len(rects) * size_of(RectInstance), raw_data(rects), gl.STREAM_DRAW)
		gl.DrawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, i32(len(rects)))
		when profile.ENABLED { draw_calls += 1 }
	}
	profile.scope("Swap buffers")
	if !egl.SwapBuffers(gpu.display, gpu.surface) { return "EGL presentation failed" }
	return ""
}
