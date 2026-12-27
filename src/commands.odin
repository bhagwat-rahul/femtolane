package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"

// The caller owns the arena and keeps it alive as long as the session.
CommandSession :: struct {
	db:         CoreDatabase,
	allocator:  mem.Allocator,
	lef_loaded: bool,
}

Command :: struct {
	name, description: string,
	multiple_paths:    bool,
	run:               proc(s: ^CommandSession, paths: []string) -> string,
}

COMMANDS :: [?]Command {
	{"read-lef", "Load one ordered technology + cell LEF stack.", true, command_read_lef},
	{"read-liberty", "Append Liberty libraries (.lib or .lib.gz).", true, command_read_liberty},
	{"read-netlist", "Load a flattened, mapped Verilog netlist after read-lef.", false, command_read_netlist},
}

// Empty string on success; formatted diagnostics use context.temp_allocator.
command_execute :: proc(s: ^CommandSession, name: string, paths: []string) -> string {
	for cmd in COMMANDS {
		if cmd.name != name { continue }
		if len(paths) == 0 { return fmt.tprintf("%s requires a file path", name) }
		if !cmd.multiple_paths && len(paths) != 1 { return fmt.tprintf("%s accepts exactly one file", name) }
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
	netlist_hypergraph: NetlistHyperGraph,
	outfilepath: string,
	allocator: mem.Allocator = context.allocator,
) {
	json_marshal_data_and_write_json_file(filepath = outfilepath, data = netlist_hypergraph, allocator = allocator)
}

command_print_netlist_stats :: proc(netlist_hypergraph: NetlistHyperGraph) {

}

command_generate_write_abstract_lef_file :: proc(filepath: string, lef_input: LefDatabase) {
	// TODO(rahul): generate abstract lef (external pins and bounds only) for things like srams, etc.
}

command_write_liberty_file :: proc(outfilepath: string, liberty_data: LibertyLibrary) {  }

command_write_lef_file :: proc(outfilepath: string, lef_data: LefDatabase) {  }
