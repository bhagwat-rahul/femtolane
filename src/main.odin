package main

import "core:fmt"
import "core:mem"
import "core:mem/virtual"
import "core:os"

main :: proc() {
	if code := run_cli(os.args[1:]); code != 0 { os.exit(code) }
}

run_cli :: proc(args: []string) -> int {
	when ODIN_DEBUG {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, context.allocator)
		context.allocator = mem.tracking_allocator(&track)
		defer {
			if len(track.allocation_map) > 0 {
				fmt.eprintf("=== %v allocations not freed: ===\n", len(track.allocation_map))
				for _, entry in track.allocation_map {
					fmt.eprintf("- %v bytes @ %v\n", entry.size, entry.location)
				}
			}
			mem.tracking_allocator_destroy(&track)
		}
	}
	defer free_all(context.temp_allocator)
	if len(args) == 0 || (len(args) == 1 && (args[0] == "--help" || args[0] == "help" || args[0] == "-h")) {
		fmt.println("Usage: femtolane COMMAND FILE... [--then COMMAND FILE...]\nCommands:")
		for cmd in COMMANDS {
			fmt.printfln("  %s %s\t%s", cmd.name, "FILE..." if cmd.multiple_paths else "FILE", cmd.description)
		}
		return 0
	}
	arena: virtual.Arena
	ensure(virtual.arena_init_growing(&arena) == nil, "Cannot initialize session arena")
	defer virtual.arena_destroy(&arena)
	session := CommandSession{allocator = virtual.arena_allocator(&arena)}
	start := 0
	for {
		end := start
		for end < len(args) && args[end] != "--then" { end += 1 }
		if end == start { fmt.eprintln("expected a command before or after --then"); return 2 }
		if err := command_execute(&session, args[start], args[start+1:end]); err != "" {
			fmt.eprintln(err)
			return 2
		}
		if end == len(args) { break }
		start = end + 1
	}
	g := &session.db.netlist_data.hypergraph
	fmt.printfln("LEF macros: %d, Liberty libraries: %d, instances: %d, nets: %d", len(session.db.lef_data.macros), len(session.db.liberty_data), len(g.instances), len(g.nets))
	return 0
}
