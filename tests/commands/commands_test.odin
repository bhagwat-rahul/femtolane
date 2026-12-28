package test_commands

import main "../../src"
import "../common"
import "core:mem/virtual"
import "core:os"
import "core:testing"

@(test)
test_command_paths :: proc(t: ^testing.T) {
	arena: virtual.Arena
	s := main.CommandSession{allocator = common.create_arena_allocator(&arena)}
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "commands", s.allocator)
	ensure(err == nil)
	defer os.remove_all(dir)
	path, _ := os.join_path({dir, "test.lib"}, s.allocator)
	source := "library(test) { cell(buf) { area : 1; } }"
	ensure(os.write_entire_file_from_bytes(path, transmute([]byte)source) == nil)
	testing.expect(t, main.command_execute(&s, "read-liberty", {path, ""}) != "")
	testing.expect_value(t, len(s.db.liberty_data), 0)
	testing.expect_value(t, main.command_execute(&s, "read-liberty", {path}), "")
	testing.expect_value(t, len(s.db.liberty_data), 1)
}

when common.GT2N_DIR != "" {
	@(test)
	test_command_session :: proc(t: ^testing.T) {
		arena: virtual.Arena
		s := main.CommandSession{allocator = common.create_arena_allocator(&arena)}
		defer virtual.arena_destroy(&arena)
		if !testing.expect_value(t, main.command_execute(&s, "read-liberty", {common.LIBERTY}), "") { return }
		if !testing.expect_value(t, main.command_execute(&s, "read-lef", {common.TECH_LEF, common.CELL_LEF}), "") { return }
		testing.expect(t, main.command_execute(&s, "read-lef", {common.TECH_LEF}) != "")
		if !testing.expect_value(t, len(s.db.liberty_data), 1) { return }
		testing.expect_value(t, len(s.db.liberty_data[0].cells), 72)
		testing.expect_value(t, len(s.db.lef_data.macros), 72)
	}
}
