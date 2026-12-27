package profile

@(require) import "base:runtime"
@(require) import "core:fmt"
@(require) import "core:mem"
@(require) import "core:os"
@(require) import "core:prof/spall"
@(require) import "core:sync"

ENABLED :: ODIN_DEBUG && #config(FEMTOLANE_PROFILE, false)
TRACK_ALLOCATIONS :: ODIN_DEBUG && #config(FEMTOLANE_TRACK_ALLOCATIONS, false)

when TRACK_ALLOCATIONS {
	@(deferred_in=report_leaks)
	track_allocations :: proc(track: ^mem.Tracking_Allocator) -> mem.Allocator {
		mem.tracking_allocator_init(track, context.allocator)
		return mem.tracking_allocator(track)
	}

	@(private)
	report_leaks :: proc(track: ^mem.Tracking_Allocator) {
		defer mem.tracking_allocator_destroy(track)
		if len(track.allocation_map) == 0 { return }
		fmt.eprintf("=== %v allocations not freed: ===\n", len(track.allocation_map))
		for _, entry in track.allocation_map {
			fmt.eprintf("- %v bytes @ %v\n", entry.size, entry.location)
		}
	}
}

when ENABLED {
	TRACE_PATH :: "femtolane.spall"

	@(private)
	trace: spall.Context
	@(private, thread_local)
	buffer: spall.Buffer

	// Only the capture thread records events. Start and stop outside all scopes.
	start :: proc(path: string) -> bool {
		if trace.file != nil { return false }
		// A GUI command may run under a frame or workspace allocator.
		context.allocator = runtime.heap_allocator()
		ctx, ok := spall.context_create(path, false, 1)
		if !ok { return false }
		trace = ctx
		data := make([]byte, spall.BUFFER_DEFAULT_SIZE)
		buffer = spall.buffer_create(data, u32(sync.current_thread_id()), u32(os.get_pid()))
		return true
	}

	capturing :: proc() -> bool { return buffer.data != nil }

	stop :: proc() {
		if !capturing() { return }
		data := buffer.data
		spall.buffer_destroy(&trace, &buffer)
		delete(data, runtime.heap_allocator())
		spall.context_destroy(&trace)
	}

	@(deferred_out=end)
	scope :: #force_inline proc(name: string) -> bool {
		if capturing() {
			spall._buffer_begin(&trace, &buffer, name, "")
			return true
		}
		return false
	}

	@(private)
	end :: #force_inline proc(recorded: bool) {
		if recorded { spall._buffer_end(&trace, &buffer) }
	}
} else {
	// Drop the call and its arguments before code generation, even at -o:none.
	@(disabled=true)
	scope :: proc(name: string) {}
}
