package main

import "core:fmt"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "profile"

// The caller owns the arena and keeps it alive as long as the session.
CommandSession :: struct {
	db:         CoreDatabase,
	allocator:  mem.Allocator,
	lef_loaded: bool,
}

Command :: struct {
	name, description: string,
	paths:             enum {
		None,
		One,
		Many,
	},
	run:               proc(s: ^CommandSession, paths: []string) -> string,
}

PRINT_DESIGN_SUMMARY :: "print-design-summary"

COMMANDS :: [?]Command {
	{"read-lef", "Load one ordered technology + cell LEF stack.", .Many, command_read_lef},
	{"read-liberty", "Append Liberty libraries (.lib or .lib.gz).", .Many, command_read_liberty},
	{"read-netlist", "Load a flattened, mapped Verilog netlist after read-lef.", .One, command_read_netlist},
	{PRINT_DESIGN_SUMMARY, "Print macro, library, instance and net counts.", .None, command_print_design_summary},
}

print_help :: proc() {
	when profile.ENABLED { fmt.println("Prepend --capture to record", profile.TRACE_PATH) }
	fmt.println("Usage: femtolane [--gui] COMMAND [FILE...] [--then COMMAND [FILE...]]\n       femtolane --gui\nCommands:")
	for cmd in COMMANDS {
		suffix := ""
		switch cmd.paths {
		case .None:
		case .One: suffix = " FILE"
		case .Many: suffix = " FILE..."
		}
		fmt.printfln("  %s%s\t%s", cmd.name, suffix, cmd.description)
	}
}

run_cli :: proc(args: []string) -> int {
	if len(args) == 0 || (len(args) == 1 && (args[0] == "--help" || args[0] == "help" || args[0] == "-h")) {
		print_help()
		return 0
	}
	arena: virtual.Arena
	ensure(virtual.arena_init_growing(&arena) == nil, "Cannot initialize session arena")
	defer virtual.arena_destroy(&arena)
	session := CommandSession {
		allocator = virtual.arena_allocator(&arena),
	}
	defer netlist_destroy(&session.db.netlist_data.hypergraph)
	gui := args[0] == "--gui"
	start := 1 if gui else 0
	for start < len(args) {
		end := start
		for end < len(args) && args[end] != "--then" { end += 1 }
		if end == start { fmt.eprintln("expected a command before or after --then"); return 2 }
		if err := command_execute(&session, args[start], args[start + 1:end]); err != "" {
			fmt.eprintln(err)
			return 2
		}
		if end == len(args) { break }
		start = end + 1
		if start == len(args) { fmt.eprintln("expected a command after --then"); return 2 }
	}
	// if gui { return run_gui(&session) } Commented since this will come in later commit
	if args[start] != PRINT_DESIGN_SUMMARY { command_print_design_summary(&session, nil) }
	return 0
}

// Empty string on success; formatted diagnostics use context.temp_allocator.
command_execute :: proc(s: ^CommandSession, name: string, paths: []string) -> string {
	profile.scope(name)
	for cmd in COMMANDS {
		if cmd.name != name { continue }
		if cmd.paths == .None && len(paths) != 0 { return fmt.tprintf("%s takes no arguments", name) }
		if cmd.paths != .None && len(paths) == 0 { return fmt.tprintf("%s requires a file path", name) }
		if cmd.paths == .One && len(paths) != 1 { return fmt.tprintf("%s accepts exactly one file", name) }
		for path in paths {
			if path == "" || !os.is_file(path) { return fmt.tprintf("%s: not a file: %q", name, path) }
		}
		return cmd.run(s, paths)
	}
	return fmt.tprintf("unknown command: %q", name)
}

command_read_lef :: proc(s: ^CommandSession, paths: []string) -> string {
	if s.lef_loaded { return "LEF stack already loaded; supply all LEF files in one command" }
	s.db.lef_data = lef_read_files(paths, s.allocator)
	s.lef_loaded = true
	return ""
}

command_read_liberty :: proc(s: ^CommandSession, paths: []string) -> string {
	s.db.liberty_data.allocator = s.allocator
	for path in paths { append(&s.db.liberty_data, liberty_read_file(path, s.allocator)) }
	return ""
}

command_read_netlist :: proc(s: ^CommandSession, paths: []string) -> string {
	if !s.lef_loaded { return "read-netlist requires read-lef first" }
	if s.db.netlist_data.filepath != "" { return "netlist already loaded in this session" }
	graph, msg := netlist_read_gate_netlist_build_hypergraph(paths[0], s.db.lef_data.macros, s.allocator)
	if msg != "" { return msg }
	s.db.netlist_data = {
		filepath   = strings.clone(paths[0], s.allocator),
		hypergraph = graph,
	}
	return ""
}

command_write_netlist_hypergraph_to_json_file :: #force_inline proc(
	netlist_hypergraph: ^NetlistHyperGraph,
	outfilepath: string,
	allocator: mem.Allocator = context.allocator,
) {
	json_write_netlist(outfilepath, netlist_hypergraph, allocator)
}

command_print_design_summary :: proc(session: ^CommandSession, _: []string) -> string {
	g := &session.db.netlist_data.hypergraph
	fmt.printfln(
		"LEF macros: %d, Liberty libraries: %d, instances: %d, nets: %d",
		len(session.db.lef_data.macros),
		len(session.db.liberty_data),
		len(g.connectivity.instance_cell),
		name_count(&g.nets),
	)
	return ""
}

command_generate_write_abstract_lef_file :: proc(filepath: string, lef_input: LefDatabase) {
	// TODO(rahul): generate abstract lef (external pins and bounds only) for things like srams, etc.
}

command_write_liberty_file :: proc(outfilepath: string, liberty_data: LibertyLibrary) {  }

command_write_lef_file :: proc(outfilepath: string, lef_data: LefDatabase) {  }
