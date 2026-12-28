package common

import "core:mem"
import "core:mem/virtual"

REFERENCES :: #directory + "/../../.references"
LOCAL_GT2N :: REFERENCES + "/test-data/gt2n"
GT2N_DIR :: #config(GT2N_DIR, LOCAL_GT2N when #exists(LOCAL_GT2N + "/techlib/gt2_tech.lef") else "")
TECH_LEF :: GT2N_DIR + "/techlib/gt2_tech.lef"
CELL_LEF :: GT2N_DIR + "/lef/tt/gt2_6t_w31_lvt.lef"
LIBERTY :: GT2N_DIR + "/lib/tt/gt2_6t_w13_lvt_tt_0p7v25c.lib"

create_arena_allocator :: proc(arena: ^virtual.Arena) -> mem.Allocator {
	ensure(virtual.arena_init_growing(arena) == nil)
	return virtual.arena_allocator(arena)
}
