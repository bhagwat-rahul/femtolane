#+build windows
#+private
package render

import "../../platform"
import "../../profile"
import "core:fmt"
import "core:mem"
import d3d "vendor:directx/d3d11"
import dxgi "vendor:directx/dxgi"
import compiler "vendor:directx/d3d_compiler"

gpu: struct {
	device: ^d3d.IDevice,
	ctx: ^d3d.IDeviceContext,
	swap: ^dxgi.ISwapChain,
	target: ^d3d.IRenderTargetView,
	size: [2]i32,
	vs: ^d3d.IVertexShader,
	ps: ^d3d.IPixelShader,
	layout: ^d3d.IInputLayout,
	blend: ^d3d.IBlendState,
	buffer: ^d3d.IBuffer,
	capacity: int,
	atlas: ^d3d.ITexture2D,
	atlas_size: [2]int,
}

HLSL: string : RECT_SHADER + `
struct Rect {
    float4 bounds : RECT0;
    float4 visible : RECT1;
    float4 top : RECT2;
    float4 bottom : RECT3;
    float4 style : RECT4;
};
struct Vertex {
    float4 position : SV_Position;
    float4 local_pos : TEXCOORD0;
    float4 color : COLOR0;
    float2 style : TEXCOORD1;
};
Vertex vs(Rect r, uint id : SV_VertexID) {
    float2 p = float2((id & 1) ? r.visible.z : r.visible.x, (id & 2) ? r.visible.w : r.visible.y);
    Vertex v;
    v.position = rect_position(p, r.style);
    v.local_pos = rect_local(p, r.bounds);
    v.color = rect_color(r.top, r.bottom, v.local_pos);
    v.style = rect_style(p, r.bounds, r.style);
    return v;
}
Texture2D<float> atlas : register(t0);
float4 ps(Vertex v) : SV_Target {
    if (v.style.x < 0.0) return float4(v.color.rgb, v.color.a * atlas.Load(int3(-v.style, 0)));
    return shade_rect(v.color, v.local_pos, v.style);
}
`

compile :: proc(entry, profile: cstring) -> (code: ^d3d.IBlob, err: string) {
	log: ^d3d.IBlob
	hr := compiler.Compile(raw_data(HLSL), len(HLSL), "gui.hlsl", nil, nil, entry, profile, 0, 0, &code, &log)
	if log != nil {
		defer log->Release()
		if hr < 0 { return nil, fmt.tprint(cstring(log->GetBufferPointer())) }
	}
	if hr < 0 { return nil, "Could not compile D3D11 GUI shader" }
	return
}

backend_init :: proc() -> string {
	desc := dxgi.SWAP_CHAIN_DESC{
		BufferDesc = {Format = .R8G8B8A8_UNORM}, SampleDesc = {Count = 1},
		BufferUsage = {.RENDER_TARGET_OUTPUT}, BufferCount = 2,
		OutputWindow = dxgi.HWND(platform.state.native.hwnd), Windowed = true, SwapEffect = .FLIP_DISCARD,
	}
	level := d3d.FEATURE_LEVEL._11_0
	if d3d.CreateDeviceAndSwapChain(nil, .HARDWARE, nil, {}, &level, 1, d3d.SDK_VERSION, &desc,
	                               &gpu.swap, &gpu.device, nil, &gpu.ctx) < 0 { return "Could not create D3D11 device" }
	vs, vs_err := compile("vs", "vs_5_0")
	if vs_err != "" { return vs_err }
	defer vs->Release()
	ps, ps_err := compile("ps", "ps_5_0")
	if ps_err != "" { return ps_err }
	defer ps->Release()
	if gpu.device->CreateVertexShader(vs->GetBufferPointer(), vs->GetBufferSize(), nil, &gpu.vs) < 0 ||
	   gpu.device->CreatePixelShader(ps->GetBufferPointer(), ps->GetBufferSize(), nil, &gpu.ps) < 0 {
		return "Could not create D3D11 shaders"
	}
	attrs: [5]d3d.INPUT_ELEMENT_DESC
	for &attr, i in attrs {
		attr = {"RECT", u32(i), .R32G32B32A32_FLOAT, 0, u32(i * 16), .INSTANCE_DATA, 1}
	}
	if gpu.device->CreateInputLayout(&attrs[0], len(attrs), vs->GetBufferPointer(), vs->GetBufferSize(), &gpu.layout) < 0 {
		return "Could not create D3D11 rectangle layout"
	}
	blend: d3d.BLEND_DESC
	blend.RenderTarget[0] = {
		BlendEnable = true, SrcBlend = .SRC_ALPHA, DestBlend = .INV_SRC_ALPHA, BlendOp = .ADD,
		SrcBlendAlpha = .ONE, DestBlendAlpha = .INV_SRC_ALPHA, BlendOpAlpha = .ADD, RenderTargetWriteMask = 0xf,
	}
	if gpu.device->CreateBlendState(&blend, &gpu.blend) < 0 { return "Could not create D3D11 blend state" }
	gpu.ctx->OMSetBlendState(gpu.blend, nil, 0xffffffff)
	gpu.ctx->IASetInputLayout(gpu.layout)
	gpu.ctx->IASetPrimitiveTopology(.TRIANGLESTRIP)
	gpu.ctx->VSSetShader(gpu.vs, nil, 0)
	gpu.ctx->PSSetShader(gpu.ps, nil, 0)
	return ""
}

backend_destroy :: proc() {
	if gpu.ctx != nil { gpu.ctx->ClearState() }
	if gpu.atlas != nil { gpu.atlas->Release() }
	if gpu.buffer != nil { gpu.buffer->Release() }
	if gpu.blend != nil { gpu.blend->Release() }
	if gpu.layout != nil { gpu.layout->Release() }
	if gpu.ps != nil { gpu.ps->Release() }
	if gpu.vs != nil { gpu.vs->Release() }
	if gpu.target != nil { gpu.target->Release() }
	if gpu.swap != nil { gpu.swap->Release() }
	if gpu.ctx != nil { gpu.ctx->Release() }
	if gpu.device != nil { gpu.device->Release() }
	gpu = {}
}

upload_atlas :: proc(atlas: Atlas_Update) -> string {
	if gpu.atlas_size != atlas.size {
		if gpu.atlas != nil { gpu.atlas->Release(); gpu.atlas = nil }
		desc := d3d.TEXTURE2D_DESC{
			Width = u32(atlas.size.x), Height = u32(atlas.size.y), MipLevels = 1, ArraySize = 1,
			Format = .R8_UNORM, SampleDesc = {Count = 1}, BindFlags = {.SHADER_RESOURCE},
		}
		if gpu.device->CreateTexture2D(&desc, nil, &gpu.atlas) < 0 { return "Could not allocate D3D11 font atlas" }
		view: ^d3d.IShaderResourceView
		if gpu.device->CreateShaderResourceView(gpu.atlas, nil, &view) < 0 { return "Could not create D3D11 atlas view" }
		gpu.ctx->PSSetShaderResources(0, 1, &view)
		view->Release()
		gpu.atlas_size = atlas.size
	}
	r := atlas.dirty
	box := d3d.BOX{u32(r.x), u32(r.y), 0, u32(r.z), u32(r.w), 1}
	gpu.ctx->UpdateSubresource(gpu.atlas, 0, &box, &atlas.data[r.y * atlas.size.x + r.x], u32(atlas.size.x), 0)
	return ""
}

backend_submit :: proc(frame: Frame) -> string {
	rects := frame.rects
	ctx := gpu.ctx
	if frame.pixels != gpu.size {
		w, h := frame.pixels.x, frame.pixels.y
		if gpu.target != nil {
			ctx->OMSetRenderTargets(0, nil, nil)
			gpu.target->Release()
			gpu.target = nil
		}
		if gpu.swap->ResizeBuffers(0, u32(w), u32(h), .UNKNOWN, {}) < 0 { return "Could not resize D3D11 swap chain" }
		back: ^d3d.ITexture2D
		if gpu.swap->GetBuffer(0, d3d.ITexture2D_UUID, (^rawptr)(&back)) < 0 { return "Missing D3D11 back buffer" }
		defer back->Release()
		if gpu.device->CreateRenderTargetView(back, nil, &gpu.target) < 0 { return "Could not create D3D11 target" }
		viewport := d3d.VIEWPORT{0, 0, f32(w), f32(h), 0, 1}
		ctx->RSSetViewports(1, &viewport)
		gpu.size = frame.pixels
	}
	ctx->OMSetRenderTargets(1, &gpu.target, nil)
	color := ([4]f32)(frame.clear)
	ctx->ClearRenderTargetView(gpu.target, &color)
	if len(rects) > gpu.capacity {
		if gpu.buffer != nil { gpu.buffer->Release(); gpu.buffer = nil }
		gpu.capacity = max(len(rects), 2 * gpu.capacity, 2048)
		desc := d3d.BUFFER_DESC{
			ByteWidth = u32(gpu.capacity * size_of(RectInstance)), Usage = .DYNAMIC,
			BindFlags = {.VERTEX_BUFFER}, CPUAccessFlags = {.WRITE},
		}
		if gpu.device->CreateBuffer(&desc, nil, &gpu.buffer) < 0 { return "Could not allocate D3D11 GUI buffer" }
		stride, offset := u32(size_of(RectInstance)), u32(0)
		ctx->IASetVertexBuffers(0, 1, &gpu.buffer, &stride, &offset)
	}
	if len(rects) > 0 {
		profile.scope("Upload and draw instances")
		mapped: d3d.MAPPED_SUBRESOURCE
		if ctx->Map(gpu.buffer, 0, .WRITE_DISCARD, {}, &mapped) < 0 { return "Could not map D3D11 GUI buffer" }
		mem.copy(mapped.pData, raw_data(rects), len(rects) * size_of(RectInstance))
		ctx->Unmap(gpu.buffer, 0)
		ctx->DrawInstanced(4, u32(len(rects)), 0, 0)
		when profile.ENABLED { draw_calls += 1 }
	}
	profile.scope("Present")
	if gpu.swap->Present(1, {}) < 0 { return "D3D11 presentation failed" }
	return ""
}
