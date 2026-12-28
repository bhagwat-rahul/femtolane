package test_liberty

import "../common"
@(require) import main "../../src"
@(require) import "core:mem/virtual"
@(require) import "core:testing"

when common.GT2N_DIR != "" {
	@(test)
	test_liberty_cell_creation :: proc(t: ^testing.T) {
		arena: virtual.Arena
		a := common.create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		library := main.liberty_read_file(common.LIBERTY, a, process_corner = "tt")
		testing.expect_value(t, library.name, "gt2_6t_w13_lvt_tt_0p7v25c")
		testing.expect_value(t, library.pvt_corner.process_corner, "tt")
		testing.expect_value(t, library.pvt_corner.temperature_celsius, 25)
		testing.expect_value(t, library.pvt_corner.voltage_millivolts, 700)
		if !testing.expect_value(t, len(library.cells), 72) { return }
		testing.expect_value(t, library.cells[0].name, "gt2_6t_and2_x1_w13_lvt")
		testing.expect_value(t, library.cells[0].area, 0.024192)
		pins := library.cells[0].pins
		if !testing.expect_value(t, len(pins), 5) { return }
		testing.expect_value(t, pins[4].name, "Y")
		testing.expect_value(t, pins[4].direction, "output")
		testing.expect_value(t, pins[4].function, "(A&B)")
		id := pins[4].arcs.first
		arc := library.nldm.arcs[id]
		testing.expect(t, pins[4].arcs.count == 2 && pins[arc.from_pin].name == "A" && arc.to_pin == 4 && arc.sense == .positive_unate)
		testing.expect(t, pins[arc.from_pin].has_capacitance && abs(pins[arc.from_pin].capacitance_ff - 0.3149) < 1e-9)
		delay, slew, ok := main.liberty_arc_delay_slew(&library.nldm, id, .Rise, 2, 1)
		testing.expect(t, ok && delay == 13.77 && slew == 6.183)
	}
}

ASAP7_LIB_DIR :: #config(ASAP7_LIB_DIR, "")
when ASAP7_LIB_DIR != "" {
	@(test)
	test_asap7_compressed_liberty :: proc(t: ^testing.T) {
		arena: virtual.Arena
		a := common.create_arena_allocator(&arena)
		defer virtual.arena_destroy(&arena)
		lib := main.liberty_read_file(ASAP7_LIB_DIR + "/NLDM/asap7sc7p5t_INVBUF_RVT_TT_nldm_220122.lib.gz", a)
		testing.expect(t, lib.name == "asap7sc7p5t_INVBUF_RVT_TT_nldm_211120" && len(lib.cells) == 37)
		testing.expect(t, lib.cells[0].area == 0.20412 && lib.cells[0].pins[0].pg_type == "primary_power")
		testing.expect(t, lib.cells[0].pins[2].function == "A" && lib.time_unit == .PS_1)
	}
}
