package tests

import main "../src"
import "core:fmt"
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
test_liberty_cell_creation :: proc(_: ^testing.T) {
	liberty_cell_creation_arena: virtual.Arena
	liberty_cell_creation_allocator := test_create_arena_allocator(&liberty_cell_creation_arena)
	defer virtual.arena_destroy(&liberty_cell_creation_arena)
	libraries := make([dynamic]main.LibertyLibrary, liberty_cell_creation_allocator)
	library := main.liberty_read_file(
		LIBERTY_FILEPATH,
		liberty_cell_creation_allocator,
		process_corner = main.LibertyProcessCorner("tt"),
	)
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
	lef_database := main.lef_create_new_database(lef_parse_allocator)
	main.lef_read_file_into_database(TECHLEF_FILEPATH, lef_parse_allocator, &lef_database)
	main.lef_read_file_into_database(LEF_FILEPATH, lef_parse_allocator, &lef_database)
	assert(lef_database.manufacturing_grid_value == 1)
	assert(lef_database.layers[0].properties[0].value == "BACKSIDE ;")
	macro := lef_database.macros[0]
	assert(macro.name == "gt2_6t_and2_x1_w31_lvt")
	assert(macro.size.size_width_dbu == 336 && macro.size.size_height_dbu == 288)
	port := lef_database.ports[macro.pins[0].ports.first]
	shape := lef_database.shapes[port.first]
	assert(lef_database.points[shape.points.first + 1][1] == 258)
}

@(test)
test_sky130_hd_lef :: proc(_: ^testing.T) {
	DIR :: #directory + "/../.references/sky130-reference-files/"
	arena: virtual.Arena
	a := test_create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	db := main.lef_create_new_database(a)
	main.lef_read_file_into_database(DIR + "sky130_fd_sc_hd__nom.tlef", a, &db)
	main.lef_read_file_into_database(DIR + "sky130_fd_sc_hd.lef", a, &db)
	assert(db.version == .LEF_57 && len(db.layers) == 14 && len(db.via_rules) == 25)
	assert(len(db.macros) == 437 && len(db.ports) == 3544 && len(db.shapes) == 22849)
	cell := db.macros[0]
	assert(cell.name == "sky130_fd_sc_hd__a2bb2o_1" && db.placement_sites[cell.site].site_name == "unithd")
	ground := cell.pins[4]
	assert(ground.name == "VGND" && ground.direction == .INOUT && ground.shape == .ABUTMENT)
	shape := db.shapes[db.ports[ground.ports.first].first]
	assert(db.layers[shape.layer].name == "met1" && db.points[shape.points.first] == {0, -240})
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
		db := main.lef_create_new_database(a)
		main.lef_read_file_into_database(IHP_TECH_LEF, a, &db)
		via1 := db.layer_ids["Via1"]
		cut := db.layers[via1].layer_data.(main.LefCutLayer)
		assert(cut.min_spacing == 220 && cut.adjacent[0] == {3, 311, 290})
		assert(cut.enclosures[2].preferred && cut.enclosures[2].side == .Either)
		for via in db.vias {
			if via.name != "Via1_DC1B" { continue }
			assert(via.resistance == 200000 && via.shapes.count == 4)
			shapes := db.via_shapes[via.shapes.first:][:via.shapes.count]
			assert(shapes[1].layer == via1 && shapes[2].layer == via1)
			assert(db.points[shapes[1].points.first] == {-95, -95})
			assert(db.points[shapes[2].points.first] == {-95, 315})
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
		db := main.lef_create_new_database(a)
		main.lef_read_file_into_database(ASAP7_LEF_DIR + "/asap7_tech_1x_201209.lef", a, &db)
		main.lef_read_file_into_database(ASAP7_LEF_DIR + "/asap7sc7p5t_28_R_1x_220121a.lef", a, &db)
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
	source := "`resetall /*a*//*b*/wire/\\escaped.name // eof"
	l := main.Lexer{src = transmute([]byte)source}
	expected := [?]struct { kind: main.SVTokenKind, text: string }{
		{.Directive, "`resetall"}, {.Ident, "wire"}, {.Symbol, "/"}, {.Escaped_Ident, "\\escaped.name"}, {.EOF, ""}, {.EOF, ""},
	}
	for want in expected {
		t := main.sv_next_token(&l)
		assert(t.kind == want.kind && string(l.src[t.start:t.end]) == want.text)
	}
}
