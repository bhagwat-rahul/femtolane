package tests

import main "../src"
import "core:mem"
import "core:mem/virtual"
import "core:os"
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
test_command_session :: proc(_: ^testing.T) {
	arena: virtual.Arena
	s := main.CommandSession{allocator = test_create_arena_allocator(&arena)}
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
	lib := main.liberty_parse_source(transmute([]byte)source, "<conditional NLDM>", a, "")
	db := &lib.nldm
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
	lib := main.liberty_parse_source(transmute([]byte)source, "<pin groups>", a, "")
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
test_lef_mixed_obstructions :: proc(_: ^testing.T) {
	source := `UNITS DATABASE MICRONS 1000 ; END UNITS
	MACRO mixed OBS LAYER metal1 ;
	POLYGON 1 2  4 2  4 6  1 6 ;
	RECT -3 5  7 11 ;
	POLYGON 0 0  2 0  2 1  1 1  1 3  0 3 ;
	END END mixed END LIBRARY`
	f, err := os.create_temp_file("", "mixed-*.lef")
	assert(err == nil)
	defer os.close(f)
	defer os.remove(os.name(f))
	n, write_err := os.write(f, transmute([]byte)source)
	assert(write_err == nil && n == len(source))
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	db := main.lef_read_files({os.name(f)}, a)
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
	l := main.SVFrame{l = {src = transmute([]byte)source}}
	expected := [?]struct {
		kind: main.SVTokenKind,
		text: string,
	}{
		{.Directive, "`resetall"}, {.Ident, "wire"}, {.Slash, "/"}, {.Escaped_Ident, "\\escaped.name"},
		{.Number, "8'shF0"}, {.AshrEq, ">>>="}, {.Number, "'0"}, {.Number, "1.5e-3"}, {.String, "\"`NOT_A_MACRO\""}, {.Newline, "\n"},
		{.Ident, "assign"}, {.Ident, "y"}, {.Assign, "="}, {.Ident, "a"}, {.Shr, ">>"}, {.Number, "2"}, {.Semicolon, ";"},
		{.Ident, "a"}, {.Plus, "+"}, {.Minus, "-"}, {.Ident, "b"}, {.PipeArrow, "|->"}, {.Ident, "c"}, {.Or, "|"}, {.Minus, "-"},
		{.Ident, "d"}, {.WildEq, "==?"}, {.Ident, "x"}, {.EOF, ""}, {.EOF, ""},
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
	pp := main.SVPreprocessor{files = {first, second}, arena = a, include_dirs = {inc}}
	// The second root doesn't exist when we pull the first token.
	assert(main.sv_text(&pp, main.sv_next_token(&pp)) == "module")
	assert(os.write_entire_file_from_bytes(second, transmute([]byte)use) == nil)
	expected := [?]string{"adder", "#", "(", "13", "+", "2", ")", ";", "endmodule"}
	for want in expected {
		t := main.sv_next_token(&pp)
		assert(main.sv_text(&pp, t) == want)
		if want == "13" {
			assert(pp.sources[t.source].path == header && t.start == strings.index(defs, "13"))
			inner := pp.expansions[t.origin-1]
			outer := pp.expansions[inner.origin-1]
			assert(pp.sources[inner.source].path == first && inner.start == strings.index(setup, "`W "))
			assert(pp.sources[outer.source].path == second && outer.start == strings.index(use, "`WIDTH"))
		}
	}
	assert(main.sv_next_token(&pp).kind == .EOF && main.sv_next_token(&pp).kind == .EOF)
	fresh := main.SVPreprocessor{files = {second}, arena = a}
	bad := main.sv_next_token(&fresh)
	assert(bad.kind == .Invalid && main.sv_text(&fresh, bad) == "`BAD" && strings.contains(fresh.error, "unknown macro"))
	assert(main.sv_next_token(&fresh) == bad)
}

// IEEE 1800-2023 §11.6.2, plus signed operands and a self-determined shift distance.
SV_AVG :: `module avg(input wire [3:0] a, b, input wire signed [3:0] s,
                     output wire [3:0] narrow, output wire [4:0] wide, arith, mixed, distval, output wire [0:1] low);
  assign narrow = (a + b) >> 1;
  assign wide = a + b >> 1;
  assign arith = s >>> 1;
  assign mixed = s + b;
  assign distval = a >> (a + b);
  assign low = a;
endmodule`

@(test)
test_sv_word_assignments :: proc(_: ^testing.T) {
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "sv-words", a); assert(err == nil)
	defer os.remove_all(dir)
	path, _ := os.join_path({dir, "avg.sv"}, a)
	assert(os.write_entire_file_from_bytes(path, transmute([]byte)string(SV_AVG)) == nil)
	pp := main.SVPreprocessor{files = {path}, arena = a}
	m, parsed := main.sv_parse_module(&pp); assert(parsed, pp.error)
	el, resolved := main.sv_elaborate(&pp, &m); assert(resolved, pp.error)
	ir := main.sv_lower_words(&m, el, a)
	values := make([]u64, len(ir.words), a)
	for x in u64(0)..<16 { for y in u64(0)..<16 {
		inputs := [3]u64{x, y, x}
		for w, i in ir.words {
			v: u64
			switch w.op {
			case .Read: v = inputs[w.a]
			case .Const: v = u64(w.a)
			case .Truncate, .ZeroExtend: v = values[w.a]
			case .SignExtend, .Ashr:
				shift := 64-ir.words[w.a].width
				signed := i64(values[w.a] << shift) >> shift
				if w.op == .Ashr { signed >>= values[w.b] }; v = u64(signed)
			case .Add: v = values[w.a]+values[w.b]
			case .Sub: v = values[w.a]-values[w.b]
			case .And: v = values[w.a]&values[w.b]
			case .Or: v = values[w.a]|values[w.b]
			case .Xor: v = values[w.a]~values[w.b]
			case .Shl: v = values[w.a]<<values[w.b]
			case .Shr: v = values[w.a]>>values[w.b]
			}
			values[i] = v & ((u64(1)<<w.width)-1)
		}
		want := [?]u64{((x+y)%16)/2, (x+y)/2, x/2 + (24 if x>=8 else 0), x+y, x >> ((x+y)%16), x%4}
		for w, i in want { assert(values[ir.drivers[i+3]] == w) }
	} }
}
