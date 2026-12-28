package test_gate_netlist

import main "../../src"
import "../common"
import "core:encoding/json"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(test)
test_netlist_connectivity :: proc(t: ^testing.T) {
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
		allocator = common.create_arena_allocator(&arena),
	}
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "netlist", s.allocator)
	ensure(err == nil)
	defer os.remove_all(dir)
	cells, _ := os.join_path({dir, "cells.lef"}, s.allocator)
	path, _ := os.join_path({dir, "top.v"}, s.allocator)
	ensure(os.write_entire_file_from_bytes(cells, transmute([]byte)lef) == nil)
	bad_cell := "module top(); UNKNOWN u0 (); endmodule"
	ensure(os.write_entire_file_from_bytes(path, transmute([]byte)bad_cell) == nil)
	testing.expect(t, strings.contains(main.command_execute(&s, "read-netlist", {path}), "read-lef"))
	if !testing.expect_value(t, main.command_execute(&s, "read-lef", {cells}), "") { return }
	testing.expect(t, strings.contains(main.command_execute(&s, "read-netlist", {path}), "UNKNOWN"))
	bad_pin := "module top(); BUF u0 (.B()); endmodule"
	ensure(os.write_entire_file_from_bytes(path, transmute([]byte)bad_pin) == nil)
	testing.expect(t, strings.contains(main.command_execute(&s, "read-netlist", {path}), "BUF.B"))
	testing.expect(t, s.db.netlist_data.filepath == "")
	ensure(os.write_entire_file_from_bytes(path, transmute([]byte)source) == nil)
	if !testing.expect_value(t, main.command_execute(&s, "read-netlist", {path}), "") { return }
	g := &s.db.netlist_data.hypergraph
	defer main.netlist_destroy(g)
	testing.expect(t, g.module_name == "top" && names_equal(&g.instance_names, {"u0", "u1", "u2"}))
	inst, found := main.netlist_find_instance(g, "u2")
	testing.expect(t, found && inst == 2)
	testing.expect(t, names_equal(&g.nets, {"a[3]", "a[2]", "a[1]", "y", "result", "unused"}))
	for alias in ([]struct{name: string, id: main.NetID}{{"pair[0]",1}, {"pair[1]",2}, {"n",3}, {"z",3}}) {
		id, ok := main.netlist_find_net(g, alias.name)
		testing.expect(t, ok && id == alias.id)
	}
	file, _ := os.join_path({dir, "graph.json"}, s.allocator)
	main.command_write_netlist_hypergraph_to_json_file(g, file, s.allocator)
	bytes, file_err := os.read_entire_file_from_path(file, s.allocator)
	ensure(file_err == nil)
	value, parse_err := json.parse_bytes(bytes, parse_integers = true, allocator = s.allocator)
	ensure(parse_err == nil)
	data := value.(json.Object)
	testing.expect(t, len(data) == 8 && data["instance_hash_map"].(json.Object)["u2"].(json.Integer) == 2)
	nets := data["net_hash_map"].(json.Object)
	testing.expect(t, len(nets) == 10 && nets["z"].(json.Integer) == 3 && nets["result"].(json.Integer) == 4)
	if !testing.expect_value(t, len(g.ports), 6) { return }
	testing.expect(t, g.ports[0].direction == .Input)
	testing.expect(t, g.ports[3] == main.ModulePort{"y", .Output, 3} && g.ports[4] == main.ModulePort{"z", .Output, 3})
	c := &g.connectivity
	testing.expect(t, slice.equal(c.instance_cell, []main.CellID{1, 1, 0}))
	testing.expect(t, slice.equal(c.pin_cell_pin, []main.CellPinID{2, 0, 2, 2, 0, 1}))
	testing.expect(t, slice.equal(c.instance_pin_offsets, []u32{0, 2, 3, 6}))
	testing.expect(t, slice.equal(c.pin_instance, []main.InstanceID{0, 0, 1, 2, 2, 2}))
	testing.expect(t, slice.equal(c.pin_net, []main.NetID{1, 3, 3, 2, 3, 4}))
	testing.expect(t, slice.equal(c.net_pin_offsets, []u32{0, 0, 1, 2, 5, 6, 6}))
	testing.expect(t, slice.equal(c.net_pins, []main.PinID{0, 3, 1, 2, 4, 5}))
}

names_equal :: proc(names: ^main.Names, expected: []string) -> bool {
	if main.name_count(names) != len(expected) { return false }
	for name, i in expected { if main.name_at(names, i) != name { return false } }
	return true
}

@(test)
test_library_id_bounds :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := common.create_arena_allocator(&arena)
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
	a := common.create_arena_allocator(&arena)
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
		a := common.create_arena_allocator(&arena)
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
test_netlist_escaped_bits :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := common.create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "escaped", a)
	ensure(err == nil)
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
		ensure(os.write_entire_file_from_bytes(path, transmute([]byte)source) == nil)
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
	a := common.create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "constants", a)
	ensure(err == nil)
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
	ensure(os.write_entire_file_from_bytes(path, transmute([]byte)source) == nil)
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
		ensure(os.write_entire_file_from_bytes(path, transmute([]byte)text) == nil)
		graph, problem := main.netlist_read_gate_netlist_build_hypergraph(path, macros, a)
		defer main.netlist_destroy(&graph)
		testing.expectf(t, problem != "" && main.name_count(&graph.nets) == 0, "accepted %s", bad)
	}
}
