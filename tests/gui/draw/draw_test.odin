#+private
package draw

import "core:testing"
import fs "vendor:fontstash"

@(test)
test_gui_batch :: proc(t: ^testing.T) {
	init()
	defer destroy()
	pixels := [2]i32{600, 400}
	background := Color{0.1, 0.2, 0.3, 1}
	size := begin_frame(pixels, 2, background)
	testing.expect_value(t, size, [2]f32{300, 200})
	push_clip({10, 12, 90, 80})
	push_clip({20, 4, 110, 50})
	red := Color{1, 0, 0, 1}
	blue := Color{0, 0, 1, 0.5}
	rect({0, 0, 100, 60}, red, radius = 40, stroke = 2, bottom = blue)
	rect({90, 14, 100, 20}, red) // touches the parent's edge
	dot_grid({9, 5, 69, 45}, {30, 20}, 24, blue)
	dot_grid({100, 100, 200, 200}, {}, 24, red) // outside the clip
	pop_clip()
	rect({10, 60, 30, 90}, blue)
	pop_clip()
	batch := end_frame()
	testing.expect_value(t, batch.pixels, pixels)
	testing.expect_value(t, batch.clear, background)
	testing.expect_value(t, len(batch.rects), 2)
	testing.expect_value(t, len(batch.grids), 1)
	testing.expect_value(t, batch.grids[0].first, u32(1))
	testing.expect_value(t, batch.grids[0].params.clip, Bounds{40, 24, 138, 90})
	testing.expect_value(t, batch.grids[0].params.columns, u32(2)) // Last center at x = 69 is excluded.
	testing.expect_value(t, batch.grids[0].count, u32(4))
	first := batch.rects[0]
	testing.expect_value(t, first.bounds, Bounds{0, 0, 200, 120})
	testing.expect_value(t, first.visible, [4]u16{40, 24, 180, 100})
	testing.expect_value(t, first.style.x, f32(60))
	testing.expect_value(t, first.style.y, f32(4))
	testing.expect_value(t, first.top, red)
	testing.expect_value(t, first.bottom, blue)
	testing.expect_value(t, batch.rects[1].visible, [4]u16{20, 120, 60, 160})
	testing.expect_value(t, batch.rects[1].bottom, blue)

	begin_frame(pixels, 1, {})
	push_clip({15.5, 9.51, 32.5, 40.51})
	rect({0, 0, 50, 50}, red)
	rect({16.51, 12, 17.5, 30}, blue) // No pixel center inside.
	pop_clip()
	batch = end_frame()
	testing.expect_value(t, len(batch.rects), 1)
	testing.expect_value(t, len(batch.grids), 0)
	testing.expect_value(t, batch.rects[0].visible, [4]u16{15, 10, 32, 41})

	begin_frame(pixels, 2, {})
	cell := run("A", 20).dim
	testing.expect(t, cell.x > 0 && cell.y >= 20)
	testing.expect_value(t, run("A A", 20).dim.x, 3 * cell.x)
	batch = end_frame()
	testing.expect_value(t, len(batch.rects), 0)
	testing.expect_value(t, batch.atlas.stride, 512)
	testing.expect_value(t, len(batch.atlas.data), 512 * 512)
	testing.expect(t, batch.atlas.size > 0 && batch.atlas.size % 512 == 0 && batch.atlas.offset + batch.atlas.size <= len(batch.atlas.data))
	begin_frame(pixels, 2, {})
	text({10, 10}, "A A", 20, red)
	batch = end_frame()
	testing.expect(t, batch.atlas.data == nil)
	testing.expect_value(t, len(batch.rects), 2)
	glyph := batch.rects[0]
	testing.expect_value(t, batch.rects[1].bounds.x - glyph.bounds.x, 4 * cell.x)
	testing.expect(t, glyph.style.x < 0 && glyph.style.y < 0)

	// Expanding the atlas must not move glyphs already queued for this frame.
	begin_frame(pixels, 2, {})
	letter := run("A", 20)
	text({10, 10}, letter, red)
	fs.ExpandAtlas(&font, 512, 1024)
	push_clip({10 + cell.x / 2, 0, 300, 200})
	text({10, 10}, letter, blue)
	pop_clip()
	batch = end_frame()
	testing.expect_value(t, batch.atlas.stride, 512)
	testing.expect_value(t, len(batch.atlas.data), 512*1024)
	testing.expect_value(t, batch.rects[0], glyph)
	clipped := batch.rects[1]
	testing.expect_value(t, clipped.bounds, glyph.bounds)
	testing.expect_value(t, clipped.style, glyph.style)
	testing.expect_value(t, clipped.visible.x, u16(20 + cell.x))
	testing.expect_value(t, clipped.top, blue)

	// Fractional scaling must preserve character boundaries and snap only at paint.
	begin_frame({800, 500}, 1.25, {})
	line := run("Aλ A", 17)
	w := run("A", 17).dim.x
	testing.expect_value(t, offset_at_x(line, 1.49 * w), 1)
	testing.expect_value(t, offset_at_x(line, 1.51 * w), 3)
	testing.expect_value(t, offset_at_x(line, line.dim.x), 5)
	text({10.3, 12.5}, line, blue)
	batch = end_frame()
	testing.expect_value(t, len(batch.rects), 3)
	testing.expect_value(t, batch.rects[2].bounds.x - batch.rects[0].bounds.x, 3 * w * 1.25)
}
