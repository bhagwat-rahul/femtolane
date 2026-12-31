#+build windows, linux
package gpu

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:slice"
import vk "vendor:vulkan"
import "../platform"
import "../profile"

Pipeline :: vk.Pipeline

@(private)
Vulkan_Frame :: struct {
	cmd: vk.CommandBuffer,
	ready: vk.Semaphore,
	done: vk.Fence,
	set: vk.DescriptorSet,
	vertices: Buffer,
	retired: [dynamic]Buffer,
}

@(private)
ui: struct {
	surface: vk.SurfaceKHR,
	descriptors: vk.DescriptorPool,
	bindings: vk.DescriptorSetLayout,
	layout: vk.PipelineLayout,
	chain: vk.SwapchainKHR,
	extent: vk.Extent2D,
	targets: []Target,
	dummy: Buffer,
	frames: [2]Vulkan_Frame,
	next: int,
}

init :: proc() -> string {
	SURFACE :: vk.KHR_WIN32_SURFACE_EXTENSION_NAME when ODIN_OS == .Windows else vk.KHR_XLIB_SURFACE_EXTENSION_NAME
	devices, err := open_instance({vk.KHR_SURFACE_EXTENSION_NAME, SURFACE})
	if err != "" { return err }
	native := &platform.state.native
	when ODIN_OS == .Windows {
		win := vk.Win32SurfaceCreateInfoKHR{sType = .WIN32_SURFACE_CREATE_INFO_KHR, hinstance = auto_cast native.instance, hwnd = auto_cast native.hwnd}
		if vk.CreateWin32SurfaceKHR(v.instance, &win, nil, &ui.surface) != .SUCCESS { return "Could not create Vulkan Win32 surface" }
	} else {
		x := vk.XlibSurfaceCreateInfoKHR{sType = .XLIB_SURFACE_CREATE_INFO_KHR, dpy = auto_cast native.display, window = auto_cast native.window}
		if vk.CreateXlibSurfaceKHR(v.instance, &x, nil, &ui.surface) != .SUCCESS { return "Could not create Vulkan X11 surface" }
	}
	if !open_render_device(devices) { return "Need Vulkan 1.3 with dynamic rendering and window presentation" }
	if err = allocate_buffer(&ui.dummy, 4, {.STORAGE_BUFFER}, true); err != "" { return err }
	mem.zero(ui.dummy.mapped, 4)
	for &f in ui.frames {
		f.retired.allocator = runtime.heap_allocator()
		alloc := vk.CommandBufferAllocateInfo{sType = .COMMAND_BUFFER_ALLOCATE_INFO, commandPool = v.pool, commandBufferCount = 1}
		if vk.AllocateCommandBuffers(v.device, &alloc, &f.cmd) != .SUCCESS { return "Could not allocate Vulkan commands" }
		if vk.CreateFence(v.device, &{sType = .FENCE_CREATE_INFO, flags = {.SIGNALED}}, nil, &f.done) != .SUCCESS { return "Could not create frame fence" }
		if vk.CreateSemaphore(v.device, &{sType = .SEMAPHORE_CREATE_INFO}, nil, &f.ready) != .SUCCESS { return "Could not create acquire semaphore" }
	}
	return create_layout()
}

destroy :: proc() {
	d := v.device
	if d != nil {
		destroy_chain()
		destroy_buffer(&ui.dummy)
		for &f in ui.frames {
			for &b in f.retired { destroy_buffer(&b) }
			delete(f.retired)
			destroy_buffer(&f.vertices)
			vk.DestroySemaphore(d, f.ready, nil)
			vk.DestroyFence(d, f.done, nil)
		}
		vk.DestroyPipelineLayout(d, ui.layout, nil)
		vk.DestroyDescriptorPool(d, ui.descriptors, nil)
		vk.DestroyDescriptorSetLayout(d, ui.bindings, nil)
	}
	if ui.surface != 0 { vk.DestroySurfaceKHR(v.instance, ui.surface, nil) }
	ui = {}
	close_vulkan()
}

submit :: proc(q: ^Queue) -> string {
	assert(rendering(q))
	f := &ui.frames[ui.next]
	d := v.device
	if vk.WaitForFences(d, 1, &f.done, true, ~u64(0)) != .SUCCESS { return "Vulkan frame wait failed" }
	for &b in f.retired { destroy_buffer(&b) }
	clear(&f.retired)
	index: u32
	{
		profile.scope("Acquire drawable")
		if ui.extent.width != u32(q.pixels.x) || ui.extent.height != u32(q.pixels.y) {
			if err := resize(); err != "" { return err }
		}
		for {
			r := vk.AcquireNextImageKHR(d, ui.chain, ~u64(0), f.ready, 0, &index)
			if r == .SUCCESS || r == .SUBOPTIMAL_KHR { break }
			if r != .ERROR_OUT_OF_DATE_KHR { return fmt.aprintf("Vulkan acquire: %v", r) }
			if err := resize(); err != "" { return err }
		}
	}
	cmd := f.cmd
	if vk.BeginCommandBuffer(cmd, &{sType = .COMMAND_BUFFER_BEGIN_INFO, flags = {.ONE_TIME_SUBMIT}}) != .SUCCESS { return "Could not begin Vulkan frame" }
	t := &ui.targets[index]
	barrier := vk.ImageMemoryBarrier{sType = .IMAGE_MEMORY_BARRIER, image = t.image, subresourceRange = COLOR_RANGE,
	                                newLayout = .COLOR_ATTACHMENT_OPTIMAL, dstAccessMask = {.COLOR_ATTACHMENT_WRITE},
	                                srcQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED, dstQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED}
	bound: Pipeline
	for &command in q.commands {
		switch &c in command {
		case Upload:
			profile.scope("Upload buffer")
			if err := encode_upload(f, &c); err != "" { return err }
		case Begin:
			profile.scope("Begin render pass")
			vk.CmdPipelineBarrier(cmd, {.COLOR_ATTACHMENT_OUTPUT}, {.COLOR_ATTACHMENT_OUTPUT}, {}, 0, nil, 0, nil, 1, &barrier)
			if err := encode_begin(f, t.view, &c); err != "" { return err }
		case Draw:
			if bound != c.pipeline {
				vk.CmdBindPipeline(cmd, .GRAPHICS, c.pipeline)
				bound = c.pipeline
			}
			if len(c.constants) != 0 {
				vk.CmdPushConstants(cmd, ui.layout, {.VERTEX, .FRAGMENT}, 0, u32(len(c.constants)), raw_data(c.constants))
			}
			vk.CmdDraw(cmd, c.vertices, c.instances, 0, c.first_instance)
			when profile.ENABLED { draw_calls += 1 }
		}
	}
	vk.CmdEndRendering(cmd)
	barrier.oldLayout, barrier.newLayout = .COLOR_ATTACHMENT_OPTIMAL, .PRESENT_SRC_KHR
	barrier.srcAccessMask, barrier.dstAccessMask = {.COLOR_ATTACHMENT_WRITE}, {}
	vk.CmdPipelineBarrier(cmd, {.COLOR_ATTACHMENT_OUTPUT}, {.BOTTOM_OF_PIPE}, {}, 0, nil, 0, nil, 1, &barrier)
	if vk.EndCommandBuffer(cmd) != .SUCCESS { return "Could not end Vulkan frame" }
	profile.scope("Submit and present")
	stage := vk.PipelineStageFlags{.COLOR_ATTACHMENT_OUTPUT}
	info := vk.SubmitInfo{sType = .SUBMIT_INFO, waitSemaphoreCount = 1, pWaitSemaphores = &f.ready, pWaitDstStageMask = &stage,
	                      commandBufferCount = 1, pCommandBuffers = &cmd, signalSemaphoreCount = 1, pSignalSemaphores = &t.rendered}
	if vk.ResetFences(d, 1, &f.done) != .SUCCESS || vk.QueueSubmit(v.queue, 1, &info, f.done) != .SUCCESS { return "Vulkan submit failed" }
	ui.next = (ui.next + 1) % len(ui.frames)
	present := vk.PresentInfoKHR{sType = .PRESENT_INFO_KHR, waitSemaphoreCount = 1, pWaitSemaphores = &t.rendered,
	                             swapchainCount = 1, pSwapchains = &ui.chain, pImageIndices = &index}
	r := vk.QueuePresentKHR(v.queue, &present)
	if r == .ERROR_OUT_OF_DATE_KHR || r == .SUBOPTIMAL_KHR { ui.extent = {}; return "" }
	if r != .SUCCESS { return fmt.aprintf("Vulkan present: %v", r) }
	return ""
}

@(private)
open_render_device :: proc(devices: []vk.PhysicalDevice) -> bool {
	for physical in devices {
		families := queue_families(physical)
		if len(families) == 0 { continue }
		n: u32
		if vk.GetPhysicalDeviceSurfaceFormatsKHR(physical, ui.surface, &n, nil) != .SUCCESS || n == 0 { continue }
		formats := make([]vk.SurfaceFormatKHR, n, context.temp_allocator)
		if vk.GetPhysicalDeviceSurfaceFormatsKHR(physical, ui.surface, &n, raw_data(formats)) != .SUCCESS { continue }
		if !slice.contains(formats[:n], vk.SurfaceFormatKHR{.B8G8R8A8_UNORM, .SRGB_NONLINEAR}) { continue }
		for family, i in families {
			if .GRAPHICS not_in family.queueFlags { continue }
			present: b32
			if vk.GetPhysicalDeviceSurfaceSupportKHR(physical, u32(i), ui.surface, &present) != .SUCCESS || !present { continue }
			if open_device(physical, u32(i), {vk.KHR_SWAPCHAIN_EXTENSION_NAME}) { return true }
			break
		}
	}
	return false
}

@(private)
Target :: struct {
	image: vk.Image,
	view: vk.ImageView,
	rendered: vk.Semaphore, // Presentation releases this semaphore when the image is acquired again.
}

@(private)
COLOR_RANGE :: vk.ImageSubresourceRange{aspectMask = {.COLOR}, levelCount = 1, layerCount = 1}

@(private)
destroy_chain :: proc() {
	for t in ui.targets {
		vk.DestroyImageView(v.device, t.view, nil)
		vk.DestroySemaphore(v.device, t.rendered, nil)
	}
	delete(ui.targets, runtime.heap_allocator())
	ui.targets = nil
	vk.DestroySwapchainKHR(v.device, ui.chain, nil)
	ui.chain = 0
}

@(private)
resize :: proc() -> string {
	caps: vk.SurfaceCapabilitiesKHR
	if vk.GetPhysicalDeviceSurfaceCapabilitiesKHR(v.physical, ui.surface, &caps) != .SUCCESS { return "Could not query Vulkan surface" }
	if .OPAQUE not_in caps.supportedCompositeAlpha { return "Vulkan requires an opaque window" }
	if ui.chain != 0 {
		if vk.DeviceWaitIdle(v.device) != .SUCCESS { return "Vulkan resize failed" }
		destroy_chain()
	}
	ui.extent = caps.currentExtent
	n := max(2, caps.minImageCount)
	if caps.maxImageCount != 0 { n = min(n, caps.maxImageCount) }
	ci := vk.SwapchainCreateInfoKHR{sType = .SWAPCHAIN_CREATE_INFO_KHR, surface = ui.surface, minImageCount = n,
	                                imageFormat = .B8G8R8A8_UNORM, imageColorSpace = .SRGB_NONLINEAR, imageExtent = ui.extent,
	                                imageArrayLayers = 1, imageUsage = {.COLOR_ATTACHMENT}, preTransform = caps.currentTransform,
	                                compositeAlpha = {.OPAQUE}, presentMode = .FIFO, clipped = true}
	if vk.CreateSwapchainKHR(v.device, &ci, nil, &ui.chain) != .SUCCESS { return "Could not create Vulkan swapchain" }
	if vk.GetSwapchainImagesKHR(v.device, ui.chain, &n, nil) != .SUCCESS { return "Could not count swapchain images" }
	images := make([]vk.Image, n, context.temp_allocator)
	if vk.GetSwapchainImagesKHR(v.device, ui.chain, &n, raw_data(images)) != .SUCCESS { return "Could not get swapchain images" }
	ui.targets = make([]Target, n, runtime.heap_allocator())
	for &t, i in ui.targets {
		t.image = images[i]
		view := vk.ImageViewCreateInfo{sType = .IMAGE_VIEW_CREATE_INFO, image = t.image, viewType = .D2, format = ci.imageFormat, subresourceRange = COLOR_RANGE}
		if vk.CreateImageView(v.device, &view, nil, &t.view) != .SUCCESS { return "Could not create Vulkan image view" }
		if vk.CreateSemaphore(v.device, &{sType = .SEMAPHORE_CREATE_INFO}, nil, &t.rendered) != .SUCCESS { return "Could not create present semaphore" }
	}
	return ""
}

@(private)
create_layout :: proc() -> string {
	d := v.device
	bindings := [?]vk.DescriptorSetLayoutBinding{
		{binding = 0, descriptorType = .STORAGE_BUFFER, descriptorCount = 1, stageFlags = {.VERTEX}},
		{binding = 1, descriptorType = .STORAGE_BUFFER, descriptorCount = 1, stageFlags = {.FRAGMENT}},
	}
	set := vk.DescriptorSetLayoutCreateInfo{sType = .DESCRIPTOR_SET_LAYOUT_CREATE_INFO, bindingCount = len(bindings), pBindings = &bindings[0]}
	if vk.CreateDescriptorSetLayout(d, &set, nil, &ui.bindings) != .SUCCESS { return "Could not create Vulkan bindings" }
	size := vk.DescriptorPoolSize{.STORAGE_BUFFER, len(bindings)*len(ui.frames)}
	pool := vk.DescriptorPoolCreateInfo{sType = .DESCRIPTOR_POOL_CREATE_INFO, maxSets = len(ui.frames), poolSizeCount = 1, pPoolSizes = &size}
	if vk.CreateDescriptorPool(d, &pool, nil, &ui.descriptors) != .SUCCESS { return "Could not create Vulkan descriptor pool" }
	alloc := vk.DescriptorSetAllocateInfo{sType = .DESCRIPTOR_SET_ALLOCATE_INFO, descriptorPool = ui.descriptors,
	                                      descriptorSetCount = 1, pSetLayouts = &ui.bindings}
	for &f in ui.frames {
		if vk.AllocateDescriptorSets(d, &alloc, &f.set) != .SUCCESS { return "Could not allocate Vulkan descriptors" }
	}
	push := vk.PushConstantRange{stageFlags = {.VERTEX, .FRAGMENT}, size = MAX_CONSTANTS}
	layout := vk.PipelineLayoutCreateInfo{sType = .PIPELINE_LAYOUT_CREATE_INFO, setLayoutCount = 1, pSetLayouts = &ui.bindings,
	                                      pushConstantRangeCount = 1, pPushConstantRanges = &push}
	if vk.CreatePipelineLayout(d, &layout, nil, &ui.layout) != .SUCCESS { return "Could not create Vulkan pipeline layout" }
	return ""
}

create_pipeline :: proc(desc: Pipeline_Desc) -> (Pipeline, string) {
	d := v.device
	stages := [?]vk.PipelineShaderStageCreateInfo{
		{sType = .PIPELINE_SHADER_STAGE_CREATE_INFO, stage = {.VERTEX}, pName = desc.vertex.entry},
		{sType = .PIPELINE_SHADER_STAGE_CREATE_INFO, stage = {.FRAGMENT}, pName = desc.fragment.entry},
	}
	defer vk.DestroyShaderModule(d, stages[0].module, nil)
	defer vk.DestroyShaderModule(d, stages[1].module, nil)
	shaders := [?]ShaderCode{desc.vertex.code, desc.fragment.code}
	for code, i in shaders {
		if len(code) == 0 { return 0, "Invalid SPIR-V size" }
		info := vk.ShaderModuleCreateInfo{sType = .SHADER_MODULE_CREATE_INFO, codeSize = len(code)*size_of(u32), pCode = raw_data(code)}
		if vk.CreateShaderModule(d, &info, nil, &stages[i].module) != .SUCCESS { return 0, "Could not load Vulkan shader" }
	}
	format := vk.Format.B8G8R8A8_UNORM
	render := vk.PipelineRenderingCreateInfo{sType = .PIPELINE_RENDERING_CREATE_INFO, colorAttachmentCount = 1, pColorAttachmentFormats = &format}
	blend := vk.PipelineColorBlendAttachmentState{blendEnable = b32(desc.blend), colorWriteMask = {.R, .G, .B, .A},
	                                             srcColorBlendFactor = .SRC_ALPHA, dstColorBlendFactor = .ONE_MINUS_SRC_ALPHA,
	                                             srcAlphaBlendFactor = .ONE, dstAlphaBlendFactor = .ONE_MINUS_SRC_ALPHA}
	topology := vk.PrimitiveTopology.TRIANGLE_STRIP if desc.topology == .Triangle_Strip else vk.PrimitiveTopology.TRIANGLE_LIST
	states := [?]vk.DynamicState{.VIEWPORT, .SCISSOR}
	ci := vk.GraphicsPipelineCreateInfo{
		sType = .GRAPHICS_PIPELINE_CREATE_INFO, pNext = &render, layout = ui.layout, stageCount = len(stages), pStages = &stages[0],
		pVertexInputState = &{sType = .PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO},
		pInputAssemblyState = &{sType = .PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, topology = topology},
		pViewportState = &{sType = .PIPELINE_VIEWPORT_STATE_CREATE_INFO, viewportCount = 1, scissorCount = 1},
		pRasterizationState = &{sType = .PIPELINE_RASTERIZATION_STATE_CREATE_INFO, lineWidth = 1},
		pMultisampleState = &{sType = .PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, rasterizationSamples = {._1}},
		pColorBlendState = &{sType = .PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, attachmentCount = 1, pAttachments = &blend},
		pDynamicState = &{sType = .PIPELINE_DYNAMIC_STATE_CREATE_INFO, dynamicStateCount = len(states), pDynamicStates = &states[0]},
	}
	p: Pipeline
	if vk.CreateGraphicsPipelines(d, 0, 1, &ci, nil, &p) != .SUCCESS { return 0, "Could not create Vulkan graphics pipeline" }
	return p, ""
}

destroy_pipeline :: proc(p: Pipeline) {
	if p != 0 { vk.DestroyPipeline(v.device, p, nil) }
}

@(private)
encode_upload :: proc(f: ^Vulkan_Frame, u: ^Upload) -> string {
	b := u.dst
	start, end := u.offset, u.offset + u.size
	if b.capacity != len(u.data) {
		// An earlier upload in this command buffer may still reference the old storage.
		if b.handle != 0 { append(&f.retired, b^) }
		b^ = {}
		if err := allocate_buffer(b, len(u.data), {.STORAGE_BUFFER, .TRANSFER_DST}); err != "" { return err }
		start, end = 0, len(u.data)
	} else {
		order := vk.MemoryBarrier{sType = .MEMORY_BARRIER, srcAccessMask = {.TRANSFER_WRITE}, dstAccessMask = {.TRANSFER_WRITE}}
		vk.CmdPipelineBarrier(f.cmd, {.FRAGMENT_SHADER, .TRANSFER}, {.TRANSFER}, {}, 1, &order, 0, nil, 0, nil)
	}
	for start < end {
		size := min(end-start, 65536)
		vk.CmdUpdateBuffer(f.cmd, b.handle, vk.DeviceSize(start), vk.DeviceSize(size), &u.data[start])
		start += size
	}
	barrier := vk.MemoryBarrier{sType = .MEMORY_BARRIER, srcAccessMask = {.TRANSFER_WRITE}, dstAccessMask = {.SHADER_READ}}
	vk.CmdPipelineBarrier(f.cmd, {.TRANSFER}, {.FRAGMENT_SHADER}, {}, 1, &barrier, 0, nil, 0, nil)
	return ""
}

@(private)
encode_begin :: proc(f: ^Vulkan_Frame, view: vk.ImageView, pass: ^Begin) -> string {
	vertex, fragment := ui.dummy.handle, ui.dummy.handle
	if len(pass.vertex_data) > 0 {
		if len(pass.vertex_data) > f.vertices.capacity {
			destroy_buffer(&f.vertices)
			if err := allocate_buffer(&f.vertices, max(65536, len(pass.vertex_data)*2), {.STORAGE_BUFFER}, true); err != "" { return err }
		}
		mem.copy(f.vertices.mapped, raw_data(pass.vertex_data), len(pass.vertex_data))
		vertex = f.vertices.handle
	}
	if pass.fragment_buffer != nil && pass.fragment_buffer.handle != 0 { fragment = pass.fragment_buffer.handle }
	buffers := [?]vk.DescriptorBufferInfo{
		{buffer = vertex, range = vk.DeviceSize(vk.WHOLE_SIZE)},
		{buffer = fragment, range = vk.DeviceSize(vk.WHOLE_SIZE)},
	}
	writes: [len(buffers)]vk.WriteDescriptorSet
	for &write, i in writes {
		write = {sType = .WRITE_DESCRIPTOR_SET, dstSet = f.set, dstBinding = u32(i), descriptorType = .STORAGE_BUFFER,
		         descriptorCount = 1, pBufferInfo = &buffers[i]}
	}
	vk.UpdateDescriptorSets(v.device, len(writes), &writes[0], 0, nil)
	color := vk.RenderingAttachmentInfo{sType = .RENDERING_ATTACHMENT_INFO, imageView = view, imageLayout = .COLOR_ATTACHMENT_OPTIMAL,
	                                    loadOp = .CLEAR, storeOp = .STORE, clearValue = {color = {float32 = pass.clear}}}
	area := vk.Rect2D{extent = ui.extent}
	vk.CmdBeginRendering(f.cmd, &{sType = .RENDERING_INFO, renderArea = area, layerCount = 1, colorAttachmentCount = 1, pColorAttachments = &color})
	w, h := f32(ui.extent.width), f32(ui.extent.height)
	viewport := vk.Viewport{y = h, width = w, height = -h, maxDepth = 1}
	vk.CmdSetViewport(f.cmd, 0, 1, &viewport)
	vk.CmdSetScissor(f.cmd, 0, 1, &area)
	vk.CmdBindDescriptorSets(f.cmd, .GRAPHICS, ui.layout, 0, 1, &f.set, 0, nil)
	return ""
}
