package main

@(require) import "core:fmt"
@(require) import "core:mem" // Allocation tracking is debug-only.
import "core:os"
import "profile"

main :: proc() {
	// Flush traces and report leaks before exiting on error.
	code := 0
	defer { if code != 0 { os.exit(code) } }
	when profile.TRACK_ALLOCATIONS {
		track: mem.Tracking_Allocator
		context.allocator = profile.track_allocations(&track)
	}
	defer free_all(context.temp_allocator)
	args := os.args[1:]
	when profile.ENABLED {
		defer profile.stop()
		if len(args) > 0 && args[0] == "--capture" {
			if !profile.start(profile.TRACE_PATH) {
				fmt.eprintln("Cannot open", profile.TRACE_PATH)
				code = 1
				return
			}
			args = args[1:]
		}
	}
	code = run_cli(args)
}
