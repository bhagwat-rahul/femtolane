#+build darwin:default
package gpu

import "../platform"
import "../profile"
import "core:fmt"
import CF "core:sys/darwin/CoreFoundation"
import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"
import CA "vendor:darwin/QuartzCore"

Buffer :: ^MTL.Buffer
Pipeline :: struct {
	state: ^MTL.RenderPipelineState,
	primitive: MTL.PrimitiveType,
}

@(private)
metal: struct {
	device: ^MTL.Device,
	layer: ^CA.MetalLayer,
	queue: ^MTL.CommandQueue,
}

init :: proc() -> string {
	NS.scoped_autoreleasepool()
	metal.device = MTL.CreateSystemDefaultDevice()
	if metal.device == nil { return "No Metal device available" }
	metal.queue = metal.device->newCommandQueue()
	if metal.queue == nil { return "Could not create Metal command queue" }
	metal.layer = CA.MetalLayer.alloc()->init()
	metal.layer->setDevice(metal.device)
	metal.layer->setPixelFormat(.BGRA8Unorm)
	platform.set_window_layer(metal.layer)
	return ""
}

wait_idle :: proc() {
	NS.scoped_autoreleasepool()
	cmd := metal.queue->commandBuffer()
	cmd->commit()
	cmd->waitUntilCompleted()
}

destroy :: proc() {
	NS.scoped_autoreleasepool()
	if metal.layer != nil {
		platform.set_window_layer(nil)
		metal.layer->release()
	}
	if metal.queue != nil { metal.queue->release() }
	if metal.device != nil { metal.device->release() }
	metal = {}
}

@(private)
load_stage :: proc(s: Shader) -> (^MTL.Function, string) {
	data := CF.dispatch_data_create(raw_data(s.code), auto_cast len(s.code), nil, nil)
	defer CF.dispatch_release({_ddata = data})
	lib, err := metal.device->newLibraryWithData(data)
	if err != nil { return nil, fmt.tprint(err->localizedDescription()->odinString()) }
	defer lib->release()
	stage := lib->newFunctionWithName(NS.String.stringWithUTF8String(s.entry))
	if stage == nil { return nil, "Missing Metal shader entry point" }
	return stage, ""
}

create_pipeline :: proc(desc: Pipeline_Desc) -> (Pipeline, string) {
	NS.scoped_autoreleasepool()
	vs, vs_err := load_stage(desc.vertex)
	if vs_err != "" { return {}, vs_err }
	defer vs->release()
	ps, ps_err := load_stage(desc.fragment)
	if ps_err != "" { return {}, ps_err }
	defer ps->release()
	p := MTL.RenderPipelineDescriptor.alloc()->init()
	defer p->release()
	p->setVertexFunction(vs)
	p->setFragmentFunction(ps)
	target := p->colorAttachments()->object(0)
	target->setPixelFormat(.BGRA8Unorm)
	target->setBlendingEnabled(desc.blend)
	target->setSourceRGBBlendFactor(.SourceAlpha)
	target->setDestinationRGBBlendFactor(.OneMinusSourceAlpha)
	target->setDestinationAlphaBlendFactor(.OneMinusSourceAlpha)
	state, err := metal.device->newRenderPipelineStateWithDescriptor(p)
	if err != nil { return {}, fmt.tprint(err->localizedDescription()->odinString()) }
	return {state, .TriangleStrip if desc.topology == .Triangle_Strip else .Triangle}, ""
}

destroy_pipeline :: proc(p: Pipeline) { p.state->release() }

destroy_buffer :: proc(b: ^Buffer) {
	if b^ != nil { b^->release() }
	b^ = nil
}

@(private)
update_buffer :: proc(u: Upload) -> string {
	size := NS.UInteger(len(u.data))
	if u.dst^ == nil || u.dst^->length() != size {
		destroy_buffer(u.dst)
		u.dst^ = metal.device->newBufferWithSlice(u.data, {})
		if u.dst^ == nil { return "Could not allocate Metal buffer" }
		return ""
	}
	buf := metal.device->newBufferWithSlice(u.data[u.offset:u.offset+u.size], {})
	if buf == nil { return "Could not stage Metal upload" }
	defer buf->release()
	cmd := metal.queue->commandBuffer()
	blit := cmd->blitCommandEncoder()
	blit->copyFromBuffer(buf, 0, u.dst^, NS.UInteger(u.offset), buf->length())
	blit->endEncoding()
	cmd->commit()
	return ""
}

submit :: proc(q: ^Queue) -> string {
	NS.scoped_autoreleasepool()
	drawable: ^CA.MetalDrawable
	cmd: ^MTL.CommandBuffer
	enc: ^MTL.RenderCommandEncoder
	for &command in q.commands {
		switch &c in command {
		case Upload:
			if err := update_buffer(c); err != "" { return err }
		case Begin:
			metal.layer->setDrawableSize({NS.Float(q.pixels.x), NS.Float(q.pixels.y)})
			drawable = metal.layer->nextDrawable()
			if drawable == nil { return "" }
			pass := MTL.RenderPassDescriptor.renderPassDescriptor()
			target := pass->colorAttachments()->object(0)
			target->setTexture(drawable->texture())
			target->setLoadAction(.Clear)
			target->setStoreAction(.Store)
			target->setClearColor({f64(c.clear.r), f64(c.clear.g), f64(c.clear.b), f64(c.clear.a)})
			cmd = metal.queue->commandBuffer()
			enc = cmd->renderCommandEncoderWithDescriptor(pass)
			if len(c.vertex_data) > 0 {
				buf := metal.device->newBufferWithSlice(c.vertex_data, {})
				if buf == nil { enc->endEncoding(); return "Could not allocate Metal vertex data" }
				defer buf->release()
				enc->setVertexBuffer(buf, 0, 1)
				enc->setFragmentBuffer(c.fragment_buffer^ if c.fragment_buffer != nil && c.fragment_buffer^ != nil else buf, 0, 2)
			}
		case Draw:
			enc->setRenderPipelineState(c.pipeline.state)
			if len(c.constants) > 0 {
				enc->setVertexBytes(c.constants, 0)
				enc->setFragmentBytes(c.constants, 0)
			}
			enc->drawPrimitives(c.pipeline.primitive, 0, NS.UInteger(c.vertices), NS.UInteger(c.instances), NS.UInteger(c.first_instance))
			when profile.ENABLED { draw_calls += 1 }
		}
	}
	assert(enc != nil)
	enc->endEncoding()
	profile.scope("Present and commit")
	cmd->presentDrawable(drawable)
	cmd->commit()
	return ""
}
