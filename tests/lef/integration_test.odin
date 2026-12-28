package test_lef

import "../common"
@(require) import main "../../src"
@(require) import "core:mem/virtual"
@(require) import "core:testing"

when common.GT2N_DIR != "" {
	@(test)
	test_lef_parse :: proc(t: ^testing.T) {
		arena: virtual.Arena
		a := common.create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		lef_database := main.lef_read_files({common.TECH_LEF, common.CELL_LEF}, a)
		testing.expect_value(t, lef_database.manufacturing_grid_value, 1)
		testing.expect_value(t, lef_database.layers[0].properties[0].value, "BACKSIDE ;")
		macro := lef_database.macros[0]
		testing.expect(t, macro.name == "gt2_6t_and2_x1_w31_lvt")
		testing.expect(t, macro.size.size_width_dbu == 336 && macro.size.size_height_dbu == 288)
		port := lef_database.ports[macro.pins[0].ports.first]
		shape := lef_database.shapes[port.first]
		testing.expect(t, shape.kind == .Rect && shape.rect.hi[1] == 258)
	}
}

LOCAL_SKY130 :: common.REFERENCES + "/sky130-reference-files"
SKY130_LEF_DIR :: #config(SKY130_LEF_DIR, LOCAL_SKY130 when #exists(LOCAL_SKY130 + "/sky130_fd_sc_hd__nom.tlef") else "")
when SKY130_LEF_DIR != "" {
	@(test)
	test_sky130_hd_lef :: proc(t: ^testing.T) {
		DIR :: SKY130_LEF_DIR + "/"
		arena: virtual.Arena
		a := common.create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		db := main.lef_read_files({DIR + "sky130_fd_sc_hd__nom.tlef", DIR + "sky130_fd_sc_hd.lef"}, a)
		testing.expect(t, db.version == .LEF_57 && len(db.layers) == 14 && len(db.via_rules) == 25)
		testing.expect(t, len(db.macros) == 437 && len(db.ports) == 3544 && len(db.shapes) == 22849)
		cell := db.macros[0]
		testing.expect(t, cell.name == "sky130_fd_sc_hd__a2bb2o_1" && db.placement_sites[cell.site].site_name == "unithd")
		ground := cell.pins[4]
		testing.expect(t, ground.name == "VGND" && ground.direction == .INOUT && ground.shape == .ABUTMENT)
		shape := db.shapes[db.ports[ground.ports.first].first]
		testing.expect(t, db.layers[shape.layer].name == "met1" && shape.kind == .Rect && shape.rect.lo == {0, -240})
		gate := db.pin_antenna_areas[cell.pins[0].antenna_areas.first]
		testing.expect(t, gate.kind == .ANTENNAGATEAREA && gate.layer == -1 && gate.area == 126000)
		curve := db.layers[db.layer_ids["li1"]].antenna_rules[0].ratio.([dynamic][2]f64)
		testing.expect(t, len(curve) == 4 && curve[2] == {0.0225, 85.125})
	}
}

IHP_TECH_LEF :: #config(IHP_TECH_LEF, "")
when IHP_TECH_LEF != "" {
	@(test)
	test_ihp_cut_rules_and_double_via :: proc(t: ^testing.T) {
		arena: virtual.Arena
		a := common.create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		db := main.lef_read_files({IHP_TECH_LEF}, a)
		via1 := db.layer_ids["Via1"]
		cut := db.layers[via1].layer_data.(main.LefCutLayer)
		testing.expect(t, cut.min_spacing == 220 && cut.adjacent[0] == {3, 311, 290})
		testing.expect(t, cut.enclosures[2].preferred && cut.enclosures[2].side == .Either)
		for via in db.vias {
			if via.name != "Via1_DC1B" { continue }
			testing.expect(t, via.resistance == 200000 && via.shapes.count == 4)
			shapes := db.via_shapes[via.shapes.first:][:via.shapes.count]
			testing.expect(t, shapes[1].layer == via1 && shapes[2].layer == via1)
			testing.expect(t, shapes[1].kind == .Rect && shapes[1].rect.lo == {-95, -95})
			testing.expect(t, shapes[2].kind == .Rect && shapes[2].rect.lo == {-95, 315})
			return
		}
		testing.expect(t, false, "Via1_DC1B not found")
	}
}

ASAP7_LEF_DIR :: #config(ASAP7_LEF_DIR, "")
when ASAP7_LEF_DIR != "" {
	@(test)
	test_asap7_lef :: proc(t: ^testing.T) {
		arena: virtual.Arena
		a := common.create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		db := main.lef_read_files({ASAP7_LEF_DIR + "/asap7_tech_1x_201209.lef", ASAP7_LEF_DIR + "/asap7sc7p5t_28_R_1x_220121a.lef"}, a)
		testing.expect(t, len(db.macros) == 212 && len(db.shapes) == 5697)
		testing.expect(t, db.macros[0].name == "A2O1A1Ixp33_ASAP7_75t_R")
		m1 := db.layers[db.layer_ids["M1"]]
		testing.expect(t, len(m1.properties) == 2 && m1.properties[0].definition != m1.properties[1].definition)
		rules := m1.layer_data.(main.LefRoutingLayer).spacing_rules
		testing.expect(t, len(rules) == 2 && rules[1].kind == .Range && rules[1].width_range == {36, 1000})
		testing.expect(t, db.via_rules[0].default && !db.via_rules[6].default)
		testing.expect(t, db.via_rules[6].width_pm[0] == {233500, 234500})
		table := db.layers[db.layer_ids["M8"]].layer_data.(main.LefRoutingLayer).spacing_table
		testing.expect(t, table.parallel_run_length_pm[1] == 399750 && table.rows[4].width_pm == 499750 && table.rows[4].spacings[3] == 500)
	}
}
