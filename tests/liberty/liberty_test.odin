package test_liberty

import main "../../src"
import "../common"
import "core:mem/virtual"
import "core:strings"
import "core:testing"

@(test)
test_liberty_conditional_delay :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := common.create_arena_allocator(&arena)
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
	testing.expect(t, db.points[0] == 4500 && db.points[1] == 5000 && db.tables[0].axes[0] == 2)
	testing.expect(t, len(db.arcs) == 2 && db.arcs[0].from_pin == 1 && db.arcs[1].from_pin == 2)
	states := [4]bool{false, true, false, false}
	stack: [8]bool
	delay, slew, ok := main.liberty_arc_delay_slew(db, 1, .Rise, 2000, 1250, states[:], stack[:])
	testing.expect(t, ok && delay == 4000 && slew == 250)
	_, _, outside := main.liberty_arc_delay_slew(db, 1, .Rise, 2000, 999, states[:], stack[:])
	_, _, missing := main.liberty_arc_delay_slew(db, 1, .Fall, 2000, 1250, states[:], stack[:])
	testing.expect(t, !outside && !missing)
	states[1], states[3] = false, true // A AND ((NOT B) XOR C), not (A AND (NOT B)) XOR C.
	_, _, enabled := main.liberty_arc_delay_slew(db, 0, .Rise, 2000, 1250, states[:], stack[:])
	value, resolved := main.liberty_eval_logic(db, lib.cells[0].pins[0].logic, states[:], stack[:])
	testing.expect(t, !enabled && resolved && !value)
}

@(test)
test_liberty_pin_groups :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := common.create_arena_allocator(&arena)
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
	testing.expect(t, lib.pvt_corner.voltage_millivolts == 1800 && lib.time_unit == .NS_1)
	c := lib.cells[0]
	testing.expect_value(t, c.area, 0.75)
	if !testing.expect_value(t, len(c.pins), 2) || !testing.expect_value(t, len(c.pin_groups), 2) { return }
	testing.expect(t, c.pins[0].name == "CLK" && c.pins[1].name == "RST" && c.pins[1].direction == "input")
	bus, bundle := c.pin_groups[0], c.pin_groups[1]
	testing.expect(t, bus.kind == .Bus && bus.bus_type == "word" && bus.direction == "input")
	testing.expect(t, len(bus.members) == 1 && bus.members[0].name == "D[1:0]")
	testing.expect(t, bundle.kind == .Bundle && bundle.bundle_members == "Q0, Q1" && bundle.direction == "output")
	testing.expect(t, len(bundle.members) == 2 && bundle.members[1].function == "D[1]")
}
