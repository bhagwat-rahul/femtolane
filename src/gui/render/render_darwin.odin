#+private
package render

import "../../platform"
import "../../profile"
import "core:fmt"
import NS "vendor:darwin/AppKit"
import MTL "vendor:darwin/Metal"
import CA "vendor:darwin/QuartzCore"

metal: struct {
	device: ^MTL.Device,
	layer: ^CA.MetalLayer,
	queue: ^MTL.CommandQueue,
	pipeline: ^MTL.RenderPipelineState,
	atlas: ^MTL.Texture,
}

MSL :: `
#include <metal_stdlib>
using namespace metal;
` + RECT_SHADER + `
struct Rect { float4 bounds, visible, top, bottom, style; };
struct Vertex {
    float4 position [[position]];
    float4 local_pos, color;
    float2 style;
};
vertex Vertex vs(device const Rect *rects [[buffer(0)]], uint id [[vertex_id]], uint i [[instance_id]]) {
    Rect r = rects[i];
    float2 p = float2(id & 1 ? r.visible.z : r.visible.x, id & 2 ? r.visible.w : r.visible.y);
    float4 local_pos = rect_local(p, r.bounds);
    return {rect_position(p, r.style), local_pos, rect_color(r.top, r.bottom, local_pos), rect_style(p, r.bounds, r.style)};
}
fragment float4 ps(Vertex v [[stage_in]], texture2d<float, access::read> atlas [[texture(0)]]) {
    if (v.style.x < 0.0) return float4(v.color.rgb, v.color.a * atlas.read(uint2(-v.style)).r);
    return shade_rect(v.color, v.local_pos, v.style);
}
`

backend_init :: proc() -> string {
	NS.scoped_autoreleasepool()
	metal.device = MTL.CreateSystemDefaultDevice()
	if metal.device == nil { return "No Metal device available" }
	metal.queue = metal.device->newCommandQueue()
	if metal.queue == nil { return "Could not create Metal command queue" }
	source := NS.String.alloc()->initWithOdinString(MSL)
	defer source->release()
	lib, err := metal.device->newLibraryWithSource(source, nil)
	if err != nil { return fmt.tprint(err->localizedDescription()->odinString()) }
	defer lib->release()
	vs := lib->newFunctionWithName(NS.AT("vs"))
	ps := lib->newFunctionWithName(NS.AT("ps"))
	defer vs->release()
	defer ps->release()
	desc := MTL.RenderPipelineDescriptor.alloc()->init()
	defer desc->release()
	desc->setVertexFunction(vs)
	desc->setFragmentFunction(ps)
	target := desc->colorAttachments()->object(0)
	target->setPixelFormat(.BGRA8Unorm)
	target->setBlendingEnabled(true)
	target->setSourceRGBBlendFactor(.SourceAlpha)
	target->setDestinationRGBBlendFactor(.OneMinusSourceAlpha)
	target->setDestinationAlphaBlendFactor(.OneMinusSourceAlpha)
	metal.pipeline, err = metal.device->newRenderPipelineStateWithDescriptor(desc)
	if err != nil { return fmt.tprint(err->localizedDescription()->odinString()) }

	metal.layer = CA.MetalLayer.alloc()->init()
	metal.layer->setDevice(metal.device)
	metal.layer->setPixelFormat(.BGRA8Unorm)
	view := platform.state.native.window->contentView()
	view->setLayer(metal.layer)
	view->setWantsLayer(true)
	return ""
}

backend_destroy :: proc() {
	NS.scoped_autoreleasepool()
	if metal.layer != nil {
		platform.state.native.window->contentView()->setLayer(nil)
		metal.layer->release()
	}
	if metal.atlas != nil { metal.atlas->release() }
	if metal.pipeline != nil { metal.pipeline->release() }
	if metal.queue != nil { metal.queue->release() }
	if metal.device != nil { metal.device->release() }
	metal = {}
}

upload_atlas :: proc(atlas: Atlas_Update) -> string {
	NS.scoped_autoreleasepool()
	stride, height := NS.UInteger(atlas.size.x), NS.UInteger(atlas.size.y)
	if metal.atlas == nil || metal.atlas->width() != stride || metal.atlas->height() != height {
		if metal.atlas != nil { metal.atlas->release() }
		desc := MTL.TextureDescriptor.texture2DDescriptorWithPixelFormat(.R8Unorm, stride, height, false)
		metal.atlas = metal.device->newTextureWithDescriptor(desc)
		if metal.atlas == nil { return "Could not allocate Metal font atlas" }
	}
	// Queue the copy behind any in-flight draws that still read this texture.
	r := atlas.dirty
	x, y := NS.UInteger(r.x), NS.UInteger(r.y)
	w, h := NS.UInteger(r.z - r.x), NS.UInteger(r.w - r.y)
	buf := metal.device->newBufferWithBytes(&atlas.data[r.y * atlas.size.x], stride * h, {})
	if buf == nil { return "Could not stage Metal glyphs" }
	defer buf->release()
	cmd := metal.queue->commandBuffer()
	blit := cmd->blitCommandEncoder()
	blit->copyFromBuffer(buf, x, stride, 0, {w, h, 1}, metal.atlas, 0, 0, {x, y, 0})
	blit->endEncoding()
	cmd->commit()
	return ""
}

backend_submit :: proc(frame: Frame) -> string {
	rects := frame.rects
	NS.scoped_autoreleasepool()
	metal.layer->setDrawableSize({NS.Float(frame.pixels.x), NS.Float(frame.pixels.y)})
	drawable: ^CA.MetalDrawable
	{
		profile.scope("Acquire drawable")
		drawable = metal.layer->nextDrawable()
	}
	if drawable == nil { return "" }
	pass := MTL.RenderPassDescriptor.renderPassDescriptor()
	target := pass->colorAttachments()->object(0)
	target->setTexture(drawable->texture())
	target->setLoadAction(.Clear)
	target->setStoreAction(.Store)
	c := frame.clear
	target->setClearColor({f64(c.r), f64(c.g), f64(c.b), f64(c.a)})
	cmd := metal.queue->commandBuffer()
	enc := cmd->renderCommandEncoderWithDescriptor(pass)
	if len(rects) > 0 {
		profile.scope("Upload and draw instances")
		// The command buffer retains its own snapshot while the next frame is built.
		buf := metal.device->newBufferWithBytes(raw_data(rects), NS.UInteger(len(rects) * size_of(RectInstance)), {})
		if buf == nil { enc->endEncoding(); return "Could not allocate Metal GUI buffer" }
		defer buf->release()
		enc->setRenderPipelineState(metal.pipeline)
		enc->setFragmentTexture(metal.atlas, 0)
		enc->setVertexBuffer(buf, 0, 0)
		enc->drawPrimitives(.TriangleStrip, 0, 4, NS.UInteger(len(rects)))
		when profile.ENABLED { draw_calls += 1 }
	}
	enc->endEncoding()
	profile.scope("Present and commit")
	cmd->presentDrawable(drawable)
	cmd->commit()
	return ""
}
