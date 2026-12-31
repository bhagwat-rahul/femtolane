package gpu

import "base:runtime"
import "../profile"

when profile.ENABLED { draw_calls: int }

MAX_CONSTANTS :: 128
ShaderCode :: []byte when ODIN_OS == .Darwin else []u32
Shader :: struct {code: ShaderCode, entry: cstring}
Topology :: enum {Triangle_Strip, Triangles}
Pipeline_Desc :: struct {
	vertex, fragment: Shader,
	topology: Topology,
	blend: bool,
}

// Full contents on allocation or resize, otherwise just the dirty byte range.
Upload :: struct {
	dst: ^Buffer,
	data: []byte,
	offset, size: int,
}

// One swapchain pass. Storage slots 0 and 1 are shared by all its draws.
Begin :: struct {
	clear: [4]f32,
	vertex_data: []byte,
	fragment_buffer: ^Buffer,
}

Draw :: struct {
	pipeline: Pipeline,
	vertices, instances, first_instance: u32,
	constants: []byte,
}

// Record uploads, one begin, then draws. All slices are borrowed until submit returns.
Command :: union {Upload, Begin, Draw}
Queue :: struct {
	pixels: [2]i32,
	commands: [dynamic]Command,
}

reset :: proc(q: ^Queue, pixels: [2]i32) {
	if q.commands == nil { q.commands = make([dynamic]Command, 0, 4, runtime.heap_allocator()) }
	clear(&q.commands)
	q.pixels = pixels
	when profile.ENABLED { draw_calls = 0 }
}

@(private)
rendering :: proc(q: ^Queue) -> bool {
	if len(q.commands) == 0 { return false }
	_, is_upload := q.commands[len(q.commands)-1].(Upload)
	return !is_upload
}

upload :: proc(q: ^Queue, u: Upload) {
	assert(u.offset >= 0 && u.size > 0 && u.offset+u.size <= len(u.data) && (u.offset | u.size | len(u.data)) % 4 == 0)
	assert(!rendering(q))
	append(&q.commands, u)
}

begin_render :: proc(q: ^Queue, pass: Begin) {
	assert(!rendering(q))
	append(&q.commands, pass)
}

draw :: proc(q: ^Queue, d: Draw) {
	assert(rendering(q))
	assert(len(d.constants) <= MAX_CONSTANTS && len(d.constants)%4 == 0)
	append(&q.commands, d)
}
