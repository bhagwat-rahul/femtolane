package test_lef

import main "../../src"
import "../common"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
test_lef_row_patterns :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := common.create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	source := `UNITS DATABASE MICRONS 1000 ; END UNITS
	SITE base CLASS CORE ; SIZE 1 BY 1 ; END base
	SITE wide CLASS CORE ; SIZE 17 BY 1 ; ROWPATTERN
	  base N base FS base N base FS base N base FS base N base FS
	  base N base FS base N base FS base N base FS base N base FS base FN ; END wide
	SITE pair CLASS CORE ; SIZE 2 BY 1 ; ROWPATTERN base S base N ; END pair
	END LIBRARY`
	f, err := os.create_temp_file("", "sites-*.lef")
	ensure(err == nil)
	defer os.close(f)
	defer os.remove(os.name(f))
	n, write_err := os.write(f, transmute([]byte)source)
	ensure(write_err == nil && n == len(source))
	db := main.lef_read_files({os.name(f)}, a)
	if !testing.expect_value(t, len(db.placement_sites), 3) { return }
	testing.expect_value(t, len(db.placement_sites[0].row_pattern), 0)
	wide, pair := db.placement_sites[1].row_pattern, db.placement_sites[2].row_pattern
	testing.expect(t, len(wide) == 17 && wide[0].previous_site_orient == .N && wide[16] == {"base", .FN})
	testing.expect(t, len(pair) == 2 && pair[0] == {"base", .S})
}

@(test)
test_lef_mixed_obstructions :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := common.create_arena_allocator(&arena)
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
	ensure(err == nil)
	defer os.close(f)
	defer os.remove(os.name(f))
	n, write_err := os.write(f, transmute([]byte)source)
	ensure(write_err == nil && n == len(source))
	db := main.lef_read_files({os.name(f)}, a)
	testing.expect(t, db.macros[0].pins[0].net_expr == expr)
	obs := db.macros[0].obstruction
	shapes := db.shapes[obs.first:][:obs.count]
	if !testing.expect_value(t, len(shapes), 3) { return }
	testing.expect(t, shapes[0].kind == .Polygon && shapes[2].kind == .Polygon)
	testing.expect(t, shapes[1].kind == .Rect && shapes[1].rect == {{-3000, 5000}, {7000, 11000}})
	first, last := shapes[0].polygon, shapes[2].polygon
	testing.expect(t, first.count == 4 && db.polygon_points[first.first] == {1000, 2000})
	testing.expect(t, last.count == 6 && db.polygon_points[last.first + 4] == {1000, 3000})
}
