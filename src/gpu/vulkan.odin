#+build windows, linux
package gpu

import "core:dynlib"
import "core:fmt"
import vk "vendor:vulkan"

@(private)
v: struct {
	loader: dynlib.Library,
	instance: vk.Instance,
	physical: vk.PhysicalDevice,
	device: vk.Device,
	queue: vk.Queue,
	pool: vk.CommandPool,
}

@(private)
open_instance :: proc(exts: []cstring) -> ([]vk.PhysicalDevice, string) {
	assert(v.loader == nil)
	LOADER :: "vulkan-1.dll" when ODIN_OS == .Windows else "libvulkan.so.1"
	loader, ok := dynlib.load_library(LOADER)
	if !ok { return nil, "Could not load " + LOADER }
	v.loader = loader
	addr, found := dynlib.symbol_address(loader, "vkGetInstanceProcAddr")
	if !found { return nil, "Invalid Vulkan loader" }
	vk.load_proc_addresses_global(addr)
	app := vk.ApplicationInfo{sType = .APPLICATION_INFO, apiVersion = vk.API_VERSION_1_3}
	ci := vk.InstanceCreateInfo{sType = .INSTANCE_CREATE_INFO, pApplicationInfo = &app,
	                            enabledExtensionCount = u32(len(exts)), ppEnabledExtensionNames = raw_data(exts)}
	if r := vk.CreateInstance(&ci, nil, &v.instance); r != .SUCCESS { return nil, fmt.tprintf("Vulkan 1.3 initialization: %v", r) }
	vk.load_proc_addresses_instance(v.instance)
	n: u32
	if vk.EnumeratePhysicalDevices(v.instance, &n, nil) != .SUCCESS || n == 0 { return nil, "No Vulkan devices" }
	devices := make([]vk.PhysicalDevice, n, context.temp_allocator)
	if vk.EnumeratePhysicalDevices(v.instance, &n, raw_data(devices)) != .SUCCESS { return nil, "Cannot enumerate Vulkan devices" }
	return devices[:n], ""
}

@(private)
queue_families :: proc(physical: vk.PhysicalDevice) -> []vk.QueueFamilyProperties {
	props: vk.PhysicalDeviceProperties
	vk.GetPhysicalDeviceProperties(physical, &props)
	if props.apiVersion < vk.API_VERSION_1_3 { return nil }
	n: u32
	vk.GetPhysicalDeviceQueueFamilyProperties(physical, &n, nil)
	families := make([]vk.QueueFamilyProperties, n, context.temp_allocator)
	vk.GetPhysicalDeviceQueueFamilyProperties(physical, &n, raw_data(families))
	return families[:n]
}

@(private)
open_device :: proc(physical: vk.PhysicalDevice, family: u32, exts: []cstring) -> bool {
	priority: f32 = 1
	queue := vk.DeviceQueueCreateInfo{sType = .DEVICE_QUEUE_CREATE_INFO, queueFamilyIndex = family, queueCount = 1, pQueuePriorities = &priority}
	render := vk.PhysicalDeviceDynamicRenderingFeatures{sType = .PHYSICAL_DEVICE_DYNAMIC_RENDERING_FEATURES, dynamicRendering = true}
	ci := vk.DeviceCreateInfo{sType = .DEVICE_CREATE_INFO, pNext = &render, queueCreateInfoCount = 1, pQueueCreateInfos = &queue,
	                          enabledExtensionCount = u32(len(exts)), ppEnabledExtensionNames = raw_data(exts)}
	device: vk.Device
	if vk.CreateDevice(physical, &ci, nil, &device) != .SUCCESS { return false }
	v.physical, v.device = physical, device
	vk.load_proc_addresses_device(v.device)
	vk.GetDeviceQueue(v.device, family, 0, &v.queue)
	pool := vk.CommandPoolCreateInfo{sType = .COMMAND_POOL_CREATE_INFO, queueFamilyIndex = family, flags = {.RESET_COMMAND_BUFFER}}
	if vk.CreateCommandPool(v.device, &pool, nil, &v.pool) != .SUCCESS {
		vk.DestroyDevice(device, nil)
		v.device = nil
		return false
	}
	return true
}

wait_idle :: proc() {
	if v.device != nil { vk.DeviceWaitIdle(v.device) }
}

@(private)
close_vulkan :: proc() {
	if v.device != nil {
		vk.DestroyCommandPool(v.device, v.pool, nil)
		vk.DestroyDevice(v.device, nil)
	}
	if v.instance != nil { vk.DestroyInstance(v.instance, nil) }
	if v.loader != nil { dynlib.unload_library(v.loader) }
	v = {}
}

Buffer :: struct {
	handle: vk.Buffer,
	memory: vk.DeviceMemory,
	mapped: rawptr,
	capacity: int,
}

destroy_buffer :: proc(b: ^Buffer) {
	if b.handle == 0 { return }
	vk.DestroyBuffer(v.device, b.handle, nil)
	vk.FreeMemory(v.device, b.memory, nil)
	b^ = {}
}

@(private)
allocate_buffer :: proc(b: ^Buffer, capacity: int, usage: vk.BufferUsageFlags, upload := false) -> string {
	d := v.device
	ci := vk.BufferCreateInfo{sType = .BUFFER_CREATE_INFO, size = vk.DeviceSize(capacity), usage = usage}
	if vk.CreateBuffer(d, &ci, nil, &b.handle) != .SUCCESS { return "Could not create Vulkan buffer" }
	req: vk.MemoryRequirements
	vk.GetBufferMemoryRequirements(d, b.handle, &req)
	props: vk.PhysicalDeviceMemoryProperties
	vk.GetPhysicalDeviceMemoryProperties(v.physical, &props)
	want := vk.MemoryPropertyFlags{.DEVICE_LOCAL}
	if upload { want = {.HOST_VISIBLE, .HOST_COHERENT} }
	for t, i in props.memoryTypes[:props.memoryTypeCount] {
		if req.memoryTypeBits & (1 << u32(i)) == 0 || t.propertyFlags & want != want { continue }
		info := vk.MemoryAllocateInfo{sType = .MEMORY_ALLOCATE_INFO, allocationSize = req.size, memoryTypeIndex = u32(i)}
		if vk.AllocateMemory(d, &info, nil, &b.memory) != .SUCCESS { return "Could not allocate Vulkan memory" }
		if vk.BindBufferMemory(d, b.handle, b.memory, 0) != .SUCCESS { return "Could not bind Vulkan memory" }
		if upload && vk.MapMemory(d, b.memory, 0, ci.size, {}, &b.mapped) != .SUCCESS { return "Could not map Vulkan memory" }
		b.capacity = capacity
		return ""
	}
	return "No compatible Vulkan buffer memory"
}
