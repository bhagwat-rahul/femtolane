package tests

import main "../src"
import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

PDK_ROOT :: "/Users/rahulbhagwat/.ciel/ciel/sky130/versions/7b70722e33c03fcb5dabcf4d479fb0822d9251c9/sky130A"
LIBERTY_FILEPATH :: "/Users/rahulbhagwat/Documents/git/work/tinyeda/femtolane/.references/test-data/gt2n/lib/tt/gt2_6t_w13_lvt_tt_0p7v25c.lib"
TECHLEF_FILEPATH :: "/Users/rahulbhagwat/Documents/git/work/tinyeda/femtolane/.references/test-data/gt2n/techlib/gt2_tech.lef"
LEF_FILEPATH :: "/Users/rahulbhagwat/Documents/git/work/tinyeda/femtolane/.references/test-data/gt2n/lef/tt/gt2_6t_w31_lvt.lef"

// Create and return a growing arena allocator for use within tests
test_create_arena_allocator :: #force_inline proc(arena: ^virtual.Arena) -> mem.Allocator {
	ensure(virtual.arena_init_growing(arena) == nil)
	return virtual.arena_allocator(arena)
}

@(test)
test_netlist_connectivity :: proc(_: ^testing.T) {
	// Deliberately use a different macro and pin order from the Verilog.
	lef := `UNITS DATABASE MICRONS 1000 ; END UNITS
	MACRO AND
	  PIN B DIRECTION INPUT ; END B
	  PIN Y DIRECTION OUTPUT ; END Y
	  PIN A DIRECTION INPUT ; END A
	END AND
	MACRO BUF
	  PIN Y DIRECTION OUTPUT ; END Y
	  PIN VDD USE POWER ; END VDD
	  PIN A DIRECTION INPUT ; END A
	END BUF
	END LIBRARY`
	source := `module top(a, y, z, result);
	input [3:1] a;
	wire [3:1] a;
	output y, z, result;
	wire [0:1] pair;
	wire n, unused;
	(* src = "top.v:12", note = "literal *)" *) /* comment */ (* keep *)
	BUF u0 ( (* keep *) .A( pair [ 0 ] ), .Y(n) );
	assign z /* alias */ = y;
	assign y = n;
	assign pair = // preserve declaration order
	    a[ 2 : 1 ] ;
	BUF u1 (.A(z), .Y());
	AND u2 (.A(a[1]), .B(y), .Y(result));
	endmodule`
	arena: virtual.Arena
	s := main.CommandSession {
		allocator = test_create_arena_allocator(&arena),
	}
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "netlist", s.allocator)
	assert(err == nil)
	defer os.remove_all(dir)
	cells, _ := os.join_path({dir, "cells.lef"}, s.allocator)
	path, _ := os.join_path({dir, "top.v"}, s.allocator)
	assert(os.write_entire_file_from_bytes(cells, transmute([]byte)lef) == nil)
	bad_cell := "module top(); UNKNOWN u0 (); endmodule"
	assert(os.write_entire_file_from_bytes(path, transmute([]byte)bad_cell) == nil)
	assert(strings.contains(main.command_execute(&s, "read-netlist", {path}), "read-lef"))
	assert(main.command_execute(&s, "read-lef", {cells}) == "")
	assert(strings.contains(main.command_execute(&s, "read-netlist", {path}), "UNKNOWN"))
	bad_pin := "module top(); BUF u0 (.B()); endmodule"
	assert(os.write_entire_file_from_bytes(path, transmute([]byte)bad_pin) == nil)
	assert(strings.contains(main.command_execute(&s, "read-netlist", {path}), "BUF.B"))
	assert(s.db.netlist_data.filepath == "")
	assert(os.write_entire_file_from_bytes(path, transmute([]byte)source) == nil)
	assert(main.command_execute(&s, "read-netlist", {path}) == "")
	g := &s.db.netlist_data.hypergraph
	defer main.netlist_destroy(g)
	assert(g.module_name == "top" && names_equal(&g.instance_names, {"u0", "u1", "u2"}))
	inst, found := main.netlist_find_instance(g, "u2")
	assert(found && inst == 2)
	assert(names_equal(&g.nets, {"a[3]", "a[2]", "a[1]", "y", "result", "unused"}))
	for alias in ([]struct{name: string, id: main.NetID}{{"pair[0]",1}, {"pair[1]",2}, {"n",3}, {"z",3}}) {
		id, ok := main.netlist_find_net(g, alias.name)
		assert(ok && id == alias.id)
	}
	file, _ := os.join_path({dir, "graph.json"}, s.allocator)
	main.command_write_netlist_hypergraph_to_json_file(g, file, s.allocator)
	bytes, file_err := os.read_entire_file_from_path(file, s.allocator)
	assert(file_err == nil)
	value, parse_err := json.parse_bytes(bytes, parse_integers = true, allocator = s.allocator)
	assert(parse_err == nil)
	data := value.(json.Object)
	assert(len(data) == 8 && data["instance_hash_map"].(json.Object)["u2"].(json.Integer) == 2)
	nets := data["net_hash_map"].(json.Object)
	assert(len(nets) == 10 && nets["z"].(json.Integer) == 3 && nets["result"].(json.Integer) == 4)
	assert(len(g.ports) == 6 && g.ports[0].direction == .Input)
	assert(g.ports[3] == main.ModulePort{"y", .Output, 3} && g.ports[4] == main.ModulePort{"z", .Output, 3})
	c := &g.connectivity
	assert(slice.equal(c.instance_cell, []main.CellID{1, 1, 0}))
	assert(slice.equal(c.pin_cell_pin, []main.CellPinID{2, 0, 2, 2, 0, 1}))
	assert(slice.equal(c.instance_pin_offsets, []u32{0, 2, 3, 6}))
	assert(slice.equal(c.pin_instance, []main.InstanceID{0, 0, 1, 2, 2, 2}))
	assert(slice.equal(c.pin_net, []main.NetID{1, 3, 3, 2, 3, 4}))
	assert(slice.equal(c.net_pin_offsets, []u32{0, 0, 1, 2, 5, 6, 6}))
	assert(slice.equal(c.net_pins, []main.PinID{0, 3, 1, 2, 4, 5}))
}

names_equal :: proc(names: ^main.Names, expected: []string) -> bool {
	if main.name_count(names) != len(expected) { return false }
	for name, i in expected { if main.name_at(names, i) != name { return false } }
	return true
}

@(test)
test_library_id_bounds :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	macros := make([]main.LefMacro, 65537, a)
	_, err := main.netlist_read_stream({}, "overflow.v", 0, macros, a)
	testing.expect(t, strings.contains(err, "65536 macros"))
	macros[0].pins = make([]main.LefMacroPin, 65537, a)
	_, err = main.netlist_read_stream({}, "overflow.v", 0, macros[:1], a)
	testing.expect(t, strings.contains(err, "65536 pins"))

	macros = macros[:65536]
	macros[65535].pins = macros[0].pins[:65536]
	macros[0].pins = nil
	for &macro, i in macros {
		macro.name = fmt.aprintf("m%d", i, allocator = a)
		macros[65535].pins[i].name = macro.name
	}
	r: strings.Reader
	source := "module top(); m65535 u (.m65535(n)); endmodule"
	g, msg := main.netlist_read_stream(strings.to_reader(&r, source), "max.v", len(source), macros, a)
	defer main.netlist_destroy(&g)
	testing.expect_value(t, msg, "")
	if msg == "" {
		testing.expect_value(t, g.connectivity.instance_cell[0], main.CellID(65535))
		testing.expect_value(t, g.connectivity.pin_cell_pin[0], main.CellPinID(65535))
	}
}

@(test)
test_netlist_index_growth :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = a
	b: strings.Builder
	strings.write_string(&b, "module m(); wire a,b,c; assign c=b; assign b=a; ")
	for i in 0..<4096 { fmt.sbprintf(&b, "BUF u%d (.A(1'b0),.Y(n%d));\n", i, i) }
	strings.write_string(&b, "endmodule")
	macros := []main.LefMacro{{name = "BUF", pins = {{name = "A"}, {name = "Y"}}}}
	r: strings.Reader
	g, msg := main.netlist_read_stream(strings.to_reader(&r, strings.to_string(b)), "growth.v", 0, macros, a, 37)
	defer main.netlist_destroy(&g)
	testing.expect_value(t, msg, "")
	if msg != "" { return }
	for i in 0..<4096 {
		inst, ok := main.netlist_find_instance(&g, fmt.aprintf("u%d", i))
		net, found := main.netlist_find_net(&g, fmt.aprintf("n%d", i))
		testing.expect(t, ok && int(inst) == i && found && int(net) == 2*i+2)
	}
	alias, found := main.netlist_find_net(&g, "c")
	_, missing := main.netlist_find_net(&g, "n4096")
	_, absent := main.netlist_find_instance(&g, "u4096")
	testing.expect(t, found && alias == 0 && !missing && !absent)
}

@(test)
test_netlist_block_boundaries :: proc(t: ^testing.T) {
	source := `module chip(in1); // header
	input [1:0] in1; wire [1:0] out1; wire \in1[0] ;
	(* comment = "*)" *) BUF /* split */ first (.A(in1[0]), .Y(\in1[0]
	));
	assign out1 = 12'h0_01;
	BUF last (.A(\in1[0] ), .Y(out1[1])); endmodule`
	macros := []main.LefMacro{{name = "BUF", pins = {{name = "A"}, {name = "Y"}}}}
	for n in 1..=64 {
		arena: virtual.Arena
		a := test_create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		r: strings.Reader
		g, msg := main.netlist_read_stream(strings.to_reader(&r, source), "chip.v", len(source), macros, a, n)
		defer main.netlist_destroy(&g)
		testing.expect_value(t, msg, "")
		if msg != "" { continue }
		testing.expect_value(t, g.module_name, "chip")
		testing.expect(t, names_equal(&g.instance_names, {"first", "last"}))
		testing.expect(t, names_equal(&g.nets, {"in1[1]", "in1[0]", "out1[1]", "out1[0]", `\in1[0] `}))
		testing.expect(t, slice.equal(g.connectivity.pin_net, []main.NetID{1, 4, 4, 2}))
		testing.expect(t, g.constants[2] == .Zero && g.constants[3] == .One)
		net, found := main.netlist_find_net(&g, `\in1[0] `)
		inst, ok := main.netlist_find_instance(&g, "last")
		testing.expect(t, found && net == 4 && ok && inst == 1)
	}
}

@(test)
test_stream_short_reads :: proc(t: ^testing.T) {
	read :: proc(data: rawptr, mode: io.Stream_Mode, dst: []byte, _: i64, _: io.Seek_From) -> (i64, io.Error) {
		if mode != .Read { return 0, .Unsupported }
		s := cast(^string)data
		n := copy(dst, transmute([]byte)s^[:min(2,len(s^))])
		s^ = s^[n:]
		return i64(n), .Unknown if s^ == "" else nil
	}
	source := "abcdefghijk"
	storage: [6]byte
	r: main.StreamReader
	ensure(main.stream_init(&r, {read, &source}, storage[:]))
	defer main.stream_destroy(&r)
	for expected in ([]string{"abc", "def", "ghi", "jk"}) {
		block, err := main.stream_next(&r)
		testing.expect_value(t, string(block), expected)
		testing.expect_value(t, err, io.Error.Unknown if expected == "jk" else io.Error.None)
	}
}

@(test)
test_netlist_escaped_bits :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "escaped", a)
	assert(err == nil)
	defer os.remove_all(dir)
	path, _ := os.join_path({dir, "top.v"}, a)
	macros := []main.LefMacro{{name = "BUF", pins = {{name = "A"}, {name = "Y"}}}}
	for decl in ([?]string{`wire [1:0] a; wire \a[0] ;`, `wire \a[0] ; wire [1:0] a;`}) {
		source := strings.concatenate({`module top(); `, decl, `
		wire foo;
		BUF u0 (.A(a[0]), .Y(\a[0]
		));
		BUF u1 (.A(\foo ), .Y(foo));
		endmodule`}, a)
		assert(os.write_entire_file_from_bytes(path, transmute([]byte)source) == nil)
		g, msg := main.netlist_read_gate_netlist_build_hypergraph(path, macros, a)
		defer main.netlist_destroy(&g)
		testing.expect_value(t, msg, "")
		if msg != "" { continue }
		pins := g.connectivity.pin_net
		testing.expect(t, pins[0] != pins[1] && pins[2] == pins[3])
		testing.expect_value(t, main.name_count(&g.nets), 4)
	}
}

@(test)
test_netlist_constant_drivers :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "constants", a)
	assert(err == nil)
	defer os.remove_all(dir)
	path, _ := os.join_path({dir, "top.v"}, a)
	macros := []main.LefMacro{{name = "BUF", pins = {{name = "A"}}}}
	source := `module top(y);
	output [3:0] y;
	wire [0:3] asc;
	wire alias_bit, unused, source_bit;
	assign y = 4'b0011;
	assign asc = 4'B1x_0Z;
	assign source_bit = 1'b1;
	BUF u0 (.A(alias_bit));
	BUF u1 (.A(1'h0));
	BUF u2 (.A(1'h0));
	assign alias_bit = source_bit;
	wire [3:0] pad, cut, fill, hex;
	assign hex = 4'hD;
	assign pad = 2'bx;
	assign cut = 5'b11010;
	assign fill = '1;
	endmodule`
	assert(os.write_entire_file_from_bytes(path, transmute([]byte)source) == nil)
	g, msg := main.netlist_read_gate_netlist_build_hypergraph(path, macros, a)
	defer main.netlist_destroy(&g)
	testing.expect_value(t, msg, "")
	if msg != "" { return }
	for bus in ([?]struct { names: [4]string, values: [4]main.NetConstant }{
		{{"y[3]", "y[2]", "y[1]", "y[0]"}, {.Zero, .Zero, .One, .One}},
		{{"asc[0]", "asc[1]", "asc[2]", "asc[3]"}, {.One, .X, .Zero, .Z}},
		{{"pad[3]", "pad[2]", "pad[1]", "pad[0]"}, {.Zero, .Zero, .X, .X}},
		{{"cut[3]", "cut[2]", "cut[1]", "cut[0]"}, {.One, .Zero, .One, .Zero}},
		{{"fill[3]", "fill[2]", "fill[1]", "fill[0]"}, {.One, .One, .One, .One}},
		{{"hex[3]", "hex[2]", "hex[1]", "hex[0]"}, {.One, .One, .Zero, .One}},
	}) {
		for name, i in bus.names {
			id, ok := main.netlist_find_net(&g, name)
			testing.expect(t, ok && g.constants[id] == bus.values[i])
		}
	}
	pins := g.connectivity.pin_net
	source_id, found := main.netlist_find_net(&g, "source_bit")
	testing.expect(t, found && pins[0] == source_id && g.constants[pins[0]] == .One)
	testing.expect(t, pins[1] != pins[2] && g.constants[pins[1]] == .Zero && g.constants[pins[2]] == .Zero)
	testing.expect(t, main.name_at(&g.nets, pins[1]) == "" && main.name_at(&g.nets, pins[2]) == "")
	_, literal := main.netlist_find_net(&g, "")
	testing.expect(t, !literal)
	unused, exists := main.netlist_find_net(&g, "unused")
	testing.expect(t, exists && g.constants[unused] == .None && g.ports[0].net != g.ports[1].net)
	for bad in ([?]string{"assign a = 4'd2;", "assign a = 2'b02;", "assign a = 1'b0 | b;", "BUF u (.A(1'b2));",
	                      "assign a = 0; assign b = 1; assign a = b;"}) {
		text := strings.concatenate({"module top(); wire a,b; ", bad, " endmodule"}, a)
		assert(os.write_entire_file_from_bytes(path, transmute([]byte)text) == nil)
		graph, problem := main.netlist_read_gate_netlist_build_hypergraph(path, macros, a)
		defer main.netlist_destroy(&graph)
		testing.expectf(t, problem != "" && main.name_count(&graph.nets) == 0, "accepted %s", bad)
	}
}

@(test)
test_command_session :: proc(_: ^testing.T) {
	arena: virtual.Arena
	s := main.CommandSession {
		allocator = test_create_arena_allocator(&arena),
	}
	defer virtual.arena_destroy(&arena)
	assert(main.command_execute(&s, "read-liberty", {LIBERTY_FILEPATH, ""}) != "")
	assert(len(s.db.liberty_data) == 0)
	assert(main.command_execute(&s, "read-liberty", {LIBERTY_FILEPATH}) == "")
	assert(main.command_execute(&s, "read-lef", {TECHLEF_FILEPATH, LEF_FILEPATH}) == "")
	assert(main.command_execute(&s, "read-lef", {TECHLEF_FILEPATH}) != "")
	assert(len(s.db.liberty_data[0].cells) == 72 && len(s.db.lef_data.macros) == 72)
}

@(test)
test_liberty_cell_creation :: proc(_: ^testing.T) {
	liberty_cell_creation_arena: virtual.Arena
	liberty_cell_creation_allocator := test_create_arena_allocator(&liberty_cell_creation_arena)
	defer virtual.arena_destroy(&liberty_cell_creation_arena)
	libraries := make([dynamic]main.LibertyLibrary, liberty_cell_creation_allocator)
	library := main.liberty_read_file(LIBERTY_FILEPATH, liberty_cell_creation_allocator, process_corner = main.LibertyProcessCorner("tt"))
	append(&libraries, library)

	assert(len(libraries) == 1)
	assert(libraries[0].name == "gt2_6t_w13_lvt_tt_0p7v25c")
	assert(libraries[0].pvt_corner.process_corner == "tt")
	assert(libraries[0].pvt_corner.temperature_celsius == 25)
	assert(libraries[0].pvt_corner.voltage_millivolts == 700)
	assert(len(libraries[0].cells) == 72)
	assert(libraries[0].cells[0].name == "gt2_6t_and2_x1_w13_lvt")
	assert(libraries[0].cells[0].area == 0.024192)
	assert(len(libraries[0].cells[0].pins) == 5)
	assert(libraries[0].cells[0].pins[4].name == "Y")
	assert(libraries[0].cells[0].pins[4].direction == "output")
	assert(libraries[0].cells[0].pins[4].function == "(A&B)")
	pins := library.cells[0].pins
	id := pins[4].arcs.first
	arc := library.nldm.arcs[id]
	assert(pins[4].arcs.count == 2 && pins[arc.from_pin].name == "A" && arc.to_pin == 4 && arc.sense == .positive_unate)
	assert(pins[arc.from_pin].has_capacitance && abs(pins[arc.from_pin].capacitance_ff - 0.3149) < 1e-9)
	delay, slew, ok := main.liberty_arc_delay_slew(&library.nldm, id, .Rise, 2, 1)
	assert(ok && delay == 13.77 && slew == 6.183)
}

@(test)
test_liberty_conditional_delay :: proc(_: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	source := `library(x) {
		capacitive_load_unit(0.5,pf);
		lu_table_template(t) { variable_1 : total_output_net_capacitance; variable_2 : input_net_transition;
			index_1("9,10"); index_2("1,3,7"); }
		cell(gate) { pin(Y) { function : "A B' ^ C";
			timing() { related_pin : "A B"; when : "A B' ^ C";
				cell_rise(t) { index_1("2,4"); values("1,3,7", "5,15,35"); }
				rise_transition(scalar) { values("0.25"); }
			} } pin(A,B,C) { direction : input; } }
	}`
	r: strings.Reader
	lib := main.liberty_read_stream(strings.to_reader(&r, source), "<conditional NLDM>", a, "", 7)
	db := &lib.nldm
	// Register the template load axis first, but use the override for lookup.
	assert(db.points[0] == 4500 && db.points[1] == 5000 && db.tables[0].axes[0] == 2)
	assert(len(db.arcs) == 2 && db.arcs[0].from_pin == 1 && db.arcs[1].from_pin == 2)
	states := [4]bool{false, true, false, false}
	stack: [8]bool
	delay, slew, ok := main.liberty_arc_delay_slew(db, 1, .Rise, 2000, 1250, states[:], stack[:])
	assert(ok && delay == 4000 && slew == 250)
	_, _, outside := main.liberty_arc_delay_slew(db, 1, .Rise, 2000, 999, states[:], stack[:])
	_, _, missing := main.liberty_arc_delay_slew(db, 1, .Fall, 2000, 1250, states[:], stack[:])
	assert(!outside && !missing)
	states[1], states[3] = false, true // A AND ((NOT B) XOR C), not (A AND (NOT B)) XOR C.
	_, _, enabled := main.liberty_arc_delay_slew(db, 0, .Rise, 2000, 1250, states[:], stack[:])
	value, resolved := main.liberty_eval_logic(db, lib.cells[0].pins[0].logic, states[:], stack[:])
	assert(!enabled && resolved && !value)
}

@(test)
test_liberty_pin_groups :: proc(_: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	source := `library (grouped) {
		nom_voltage : 18; voltage_unit : "100mV";
		type (word) { base_type : array; data_type : bit; bit_width : 2; bit_from : 1; bit_to : 0; downto : true; }
		cell (register) {
			area : 0.75
			pin (CLK, "RST") { direction : input; }
			bus (D) { bus_type : word; direction : input;
				pin (D[1:0]) { timing () { comment : "escaped quote: \" }"; } }
			}
			bundle (Q) { members (Q0, Q1); direction : output;
				pin (Q0) { function : "D[0]"; } pin (Q1) { function : "D[1]"; }
			}
			test_cell () { pin (INTERNAL) { direction : internal; } }
		}
	}`
	r: strings.Reader
	lib := main.liberty_read_stream(strings.to_reader(&r, source), "<pin groups>", a, "", 3)
	assert(lib.pvt_corner.voltage_millivolts == 1800 && lib.time_unit == .NS_1)
	c := lib.cells[0]
	assert(c.area == 0.75 && len(c.pins) == 2 && len(c.pin_groups) == 2)
	assert(c.pins[0].name == "CLK" && c.pins[1].name == "RST" && c.pins[1].direction == "input")
	bus, bundle := c.pin_groups[0], c.pin_groups[1]
	assert(bus.kind == .Bus && bus.bus_type == "word" && bus.direction == "input")
	assert(len(bus.members) == 1 && bus.members[0].name == "D[1:0]")
	assert(bundle.kind == .Bundle && bundle.bundle_members == "Q0, Q1" && bundle.direction == "output")
	assert(len(bundle.members) == 2 && bundle.members[1].function == "D[1]")
}

ASAP7_LIB_DIR :: #config(ASAP7_LIB_DIR, "")
when ASAP7_LIB_DIR != "" {
	@(test)
	test_asap7_compressed_liberty :: proc(_: ^testing.T) {
		arena: virtual.Arena
		a := test_create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		lib := main.liberty_read_file(ASAP7_LIB_DIR + "/NLDM/asap7sc7p5t_INVBUF_RVT_TT_nldm_220122.lib.gz", a)
		assert(lib.name == "asap7sc7p5t_INVBUF_RVT_TT_nldm_211120" && len(lib.cells) == 37)
		assert(lib.cells[0].area == 0.20412 && lib.cells[0].pins[0].pg_type == "primary_power")
		assert(lib.cells[0].pins[2].function == "A" && lib.time_unit == .PS_1)
	}
}

@(test)
test_lef_parse :: proc(_: ^testing.T) {
	lef_parse_arena: virtual.Arena
	lef_parse_allocator := test_create_arena_allocator(&lef_parse_arena)
	defer virtual.arena_destroy(&lef_parse_arena)
	lef_database := main.lef_read_files({TECHLEF_FILEPATH, LEF_FILEPATH}, lef_parse_allocator)
	assert(lef_database.manufacturing_grid_value == 1)
	assert(lef_database.layers[0].properties[0].value == "BACKSIDE ;")
	macro := lef_database.macros[0]
	assert(macro.name == "gt2_6t_and2_x1_w31_lvt")
	assert(macro.size.size_width_dbu == 336 && macro.size.size_height_dbu == 288)
	port := lef_database.ports[macro.pins[0].ports.first]
	shape := lef_database.shapes[port.first]
	assert(shape.kind == .Rect && shape.rect.hi[1] == 258)
}

@(test)
test_lef_row_patterns :: proc(_: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	source := `UNITS DATABASE MICRONS 1000 ; END UNITS
	SITE base CLASS CORE ; SIZE 1 BY 1 ; END base
	SITE wide CLASS CORE ; SIZE 17 BY 1 ; ROWPATTERN
	  base N base FS base N base FS base N base FS base N base FS
	  base N base FS base N base FS base N base FS base N base FS base FN ; END wide
	SITE pair CLASS CORE ; SIZE 2 BY 1 ; ROWPATTERN base S base N ; END pair
	END LIBRARY`
	f, err := os.create_temp_file("", "sites-*.lef")
	assert(err == nil)
	defer os.close(f)
	defer os.remove(os.name(f))
	n, write_err := os.write(f, transmute([]byte)source)
	assert(write_err == nil && n == len(source))
	db := main.lef_read_files({os.name(f)}, a)
	assert(len(db.placement_sites[0].row_pattern) == 0)
	wide, pair := db.placement_sites[1].row_pattern, db.placement_sites[2].row_pattern
	assert(len(wide) == 17 && wide[0].previous_site_orient == .N && wide[16] == {"base", .FN})
	assert(len(pair) == 2 && pair[0] == {"base", .S})
}

@(test)
test_lef_mixed_obstructions :: proc(_: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	// Force a quoted token across both reader blocks before parsing geometry.
	expr := strings.repeat("AB", main.LEXER_BLOCK_SIZE + 1, a)
	source := fmt.aprintf(`UNITS DATABASE MICRONS 1000 ; END UNITS
	MACRO mixed PIN A NETEXPR "%s" ; END A
	OBS LAYER metal1 ;
	POLYGON 1 2  4 2  4 6  1 6 ;
	RECT -3 5  7 11 ;
	POLYGON 0 0  2 0  2 1  1 1  1 3  0 3 ;
	END END mixed END LIBRARY`, expr, allocator = a)
	f, err := os.create_temp_file("", "mixed-*.lef")
	assert(err == nil)
	defer os.close(f)
	defer os.remove(os.name(f))
	n, write_err := os.write(f, transmute([]byte)source)
	assert(write_err == nil && n == len(source))
	db := main.lef_read_files({os.name(f)}, a)
	assert(db.macros[0].pins[0].net_expr == expr)
	obs := db.macros[0].obstruction
	shapes := db.shapes[obs.first:][:obs.count]
	assert(len(shapes) == 3 && shapes[0].kind == .Polygon && shapes[2].kind == .Polygon)
	assert(shapes[1].kind == .Rect && shapes[1].rect == {{-3000, 5000}, {7000, 11000}})
	first, last := shapes[0].polygon, shapes[2].polygon
	assert(first.count == 4 && db.polygon_points[first.first] == {1000, 2000})
	assert(last.count == 6 && db.polygon_points[last.first + 4] == {1000, 3000})
}

@(test)
test_sky130_hd_lef :: proc(_: ^testing.T) {
	DIR :: #directory + "/../.references/sky130-reference-files/"
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	db := main.lef_read_files({DIR + "sky130_fd_sc_hd__nom.tlef", DIR + "sky130_fd_sc_hd.lef"}, a)
	assert(db.version == .LEF_57 && len(db.layers) == 14 && len(db.via_rules) == 25)
	assert(len(db.macros) == 437 && len(db.ports) == 3544 && len(db.shapes) == 22849)
	cell := db.macros[0]
	assert(cell.name == "sky130_fd_sc_hd__a2bb2o_1" && db.placement_sites[cell.site].site_name == "unithd")
	ground := cell.pins[4]
	assert(ground.name == "VGND" && ground.direction == .INOUT && ground.shape == .ABUTMENT)
	shape := db.shapes[db.ports[ground.ports.first].first]
	assert(db.layers[shape.layer].name == "met1" && shape.kind == .Rect && shape.rect.lo == {0, -240})
	gate := db.pin_antenna_areas[cell.pins[0].antenna_areas.first]
	assert(gate.kind == .ANTENNAGATEAREA && gate.layer == -1 && gate.area == 126000)
	curve := db.layers[db.layer_ids["li1"]].antenna_rules[0].ratio.([dynamic][2]f64)
	assert(len(curve) == 4 && curve[2] == {0.0225, 85.125})
}

IHP_TECH_LEF :: #config(IHP_TECH_LEF, "")
when IHP_TECH_LEF != "" {
	@(test)
	test_ihp_cut_rules_and_double_via :: proc(_: ^testing.T) {
		arena: virtual.Arena
		a := test_create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		db := main.lef_read_files({IHP_TECH_LEF}, a)
		via1 := db.layer_ids["Via1"]
		cut := db.layers[via1].layer_data.(main.LefCutLayer)
		assert(cut.min_spacing == 220 && cut.adjacent[0] == {3, 311, 290})
		assert(cut.enclosures[2].preferred && cut.enclosures[2].side == .Either)
		for via in db.vias {
			if via.name != "Via1_DC1B" { continue }
			assert(via.resistance == 200000 && via.shapes.count == 4)
			shapes := db.via_shapes[via.shapes.first:][:via.shapes.count]
			assert(shapes[1].layer == via1 && shapes[2].layer == via1)
			assert(shapes[1].kind == .Rect && shapes[1].rect.lo == {-95, -95})
			assert(shapes[2].kind == .Rect && shapes[2].rect.lo == {-95, 315})
			return
		}
		assert(false, "Via1_DC1B not found")
	}
}

ASAP7_LEF_DIR :: #config(ASAP7_LEF_DIR, "")
when ASAP7_LEF_DIR != "" {
	@(test)
	test_asap7_lef :: proc(_: ^testing.T) {
		arena: virtual.Arena
		a := test_create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		db := main.lef_read_files({ASAP7_LEF_DIR + "/asap7_tech_1x_201209.lef", ASAP7_LEF_DIR + "/asap7sc7p5t_28_R_1x_220121a.lef"}, a)
		assert(len(db.macros) == 212 && len(db.shapes) == 5697)
		assert(db.macros[0].name == "A2O1A1Ixp33_ASAP7_75t_R")
		m1 := db.layers[db.layer_ids["M1"]]
		assert(len(m1.properties) == 2 && m1.properties[0].definition != m1.properties[1].definition)
		rules := m1.layer_data.(main.LefRoutingLayer).spacing_rules
		assert(len(rules) == 2 && rules[1].kind == .Range && rules[1].width_range == {36, 1000})
		assert(db.via_rules[0].default && !db.via_rules[6].default)
		assert(db.via_rules[6].width_pm[0] == {233500, 234500})
		table := db.layers[db.layer_ids["M8"]].layer_data.(main.LefRoutingLayer).spacing_table
		assert(table.parallel_run_length_pm[1] == 399750 && table.rows[4].width_pm == 499750 && table.rows[4].spacings[3] == 500)
	}
}

@(test)
test_sv_token_stream :: proc(_: ^testing.T) {
	source := "`resetall /*a*//*b*/wire/\\escaped.name 8'shF0 >>>= '0 1.5e-3 \"`NOT_A_MACRO\"\nassign y=a>>2; a+-b |-> c|-d ==?x // eof"
	l := main.SVFrame {
		l = {src = transmute([]byte)source},
	}
	expected := [?]struct {
		kind: main.SVTokenKind,
		text: string,
	} {
		{.Directive, "`resetall"},
		{.Ident, "wire"},
		{.Slash, "/"},
		{.Escaped_Ident, "\\escaped.name"},
		{.Number, "8'shF0"},
		{.AshrEq, ">>>="},
		{.Number, "'0"},
		{.Number, "1.5e-3"},
		{.String, "\"`NOT_A_MACRO\""},
		{.Newline, "\n"},
		{.Ident, "assign"},
		{.Ident, "y"},
		{.Assign, "="},
		{.Ident, "a"},
		{.Shr, ">>"},
		{.Number, "2"},
		{.Semicolon, ";"},
		{.Ident, "a"},
		{.Plus, "+"},
		{.Minus, "-"},
		{.Ident, "b"},
		{.PipeArrow, "|->"},
		{.Ident, "c"},
		{.Or, "|"},
		{.Minus, "-"},
		{.Ident, "d"},
		{.WildEq, "==?"},
		{.Ident, "x"},
		{.EOF, ""},
		{.EOF, ""},
	}
	for want in expected {
		t := main.sv_raw_token(&l)
		assert(t.kind == want.kind && string(l.src[t.start:t.end]) == want.text)
	}
}

@(test)
test_sv_compilation_unit :: proc(_: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "sv-unit", a)
	assert(err == nil)
	defer os.remove_all(dir)
	first, _ := os.join_path({dir, "first.sv"}, a)
	second, _ := os.join_path({dir, "second.sv"}, a)
	inc, _ := os.join_path({dir, "headers"}, a)
	assert(os.make_directory(inc) == nil)
	header, _ := os.join_path({inc, "width.svh"}, a)
	defs := "`ifndef INCLUDED\n`define INCLUDED\n`include \"width.svh\"\n`define W 13\n`endif\n"
	assert(os.write_entire_file_from_bytes(header, transmute([]byte)defs) == nil)
	setup := "`include \"width.svh\" // guarded self-include\n`define WIDTH `W /*multi\nline*/ + \\\r\n2\nmodule"
	assert(os.write_entire_file_from_bytes(first, transmute([]byte)setup) == nil)
	use := "`ifdef NO\n`include \"missing.svh\"\n`ifdef W\n`undef W\n`endif\n`elsif INCLUDED\nadder #( `WIDTH );\n`else `BAD `endif\n`undef W\n`ifndef W endmodule `endif"
	pp := main.SVPreprocessor {
		files        = {first, second},
		arena        = a,
		include_dirs = {inc},
	}
	// The second root doesn't exist when we pull the first token.
	assert(main.sv_text(&pp, main.sv_next_token(&pp)) == "module")
	assert(os.write_entire_file_from_bytes(second, transmute([]byte)use) == nil)
	expected := [?]string{"adder", "#", "(", "13", "+", "2", ")", ";", "endmodule"}
	for want in expected {
		t := main.sv_next_token(&pp)
		assert(main.sv_text(&pp, t) == want)
		if want == "13" {
			assert(pp.sources[t.source].path == header && t.start == strings.index(defs, "13"))
			inner := pp.expansions[t.origin - 1]
			outer := pp.expansions[inner.origin - 1]
			assert(pp.sources[inner.source].path == first && inner.start == strings.index(setup, "`W "))
			assert(pp.sources[outer.source].path == second && outer.start == strings.index(use, "`WIDTH"))
		}
	}
	assert(main.sv_next_token(&pp).kind == .EOF && main.sv_next_token(&pp).kind == .EOF)
	fresh := main.SVPreprocessor {
		files = {second},
		arena = a,
	}
	bad := main.sv_next_token(&fresh)
	assert(bad.kind == .Invalid && main.sv_text(&fresh, bad) == "`BAD" && strings.contains(fresh.error, "unknown macro"))
	assert(main.sv_next_token(&fresh) == bad)
}
