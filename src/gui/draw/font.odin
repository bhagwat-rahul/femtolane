package draw

import "core:math"
import "../render"
import fs "vendor:fontstash"

@(private)
@thread_local font: fs.FontContext

@(private)
init_font :: proc() {
	fs.Init(&font, 512, 512, .TOPLEFT)
	fs.AddFontMem(&font, "JetBrains Mono", #load("../../../assets/fonts/JetBrainsMono-Regular.ttf"), false)
	fs.AddFontMem(&font, "Icons", #load("../../../assets/fonts/femtolane-icons.ttf"), false)
	fs.SetAlignVertical(&font, .TOP)
}

@(private)
reset_glyphs :: proc() {
	// Reset reuses the atlas skyline but pushes a fresh state and leaves glyph storage intact.
	fs.Reset(&font)
	fs.PopState(&font)
	for &face in font.fonts { clear(&face.glyphs) }
}

@(private)
destroy_font :: proc() {
	fs.Destroy(&font)
	font = {}
}

@(private)
atlas_update :: proc() -> render.Atlas_Update {
	dirty: [4]f32
	if !fs.ValidateTexture(&font, &dirty) { return {} }
	return {data = font.textureData, size = {font.width, font.height},
	        dirty = {int(dirty.x), int(dirty.y), int(dirty.z), int(dirty.w)}}
}

// Frame-local. Glyph bounds and atlas origins are pixels; layout and carets use logical units.
Run :: struct {
	pieces: []Piece,
	dim: [2]f32,
	baseline: f32,
}

Piece :: struct {
	bounds: Bounds,
	atlas: [2]u16,
	x: f32, // caret position after this glyph
	end: int, // corresponding UTF-8 byte offset
}

Icon :: enum u8 { Layout, List, Sliders, Table, Add, Close, Maximize, Restore }

// Fontello assigns these ASCII slots in assets/fonts/fontello.json.
@(private, rodata)
icon_chars := [Icon]string{
	.Layout = "C", .List = "L", .Sliders = "S", .Table = "T",
	.Add = "+", .Close = "X", .Maximize = "M", .Restore = "R",
}

icon :: proc(mark: Icon, center: [2]f32, size: f32, ink: Color) {
	fs.SetFont(&font, 1)
	defer fs.SetFont(&font, 0)
	storage: [1]Piece
	r := run_into(icon_chars[mark], size, storage[:])
	text_run(center - r.dim/2, r, ink)
}

run :: proc(value: string, size: f32) -> Run {
	if value == "" { return {} }
	return run_into(value, size, make([]Piece, len(value), context.temp_allocator))
}

@(private)
run_into :: proc(value: string, size: f32, pieces: []Piece) -> (r: Run) {
	s := frame.scale
	f := &font
	fs.SetSize(f, size * s)
	it := fs.TextIterInit(f, 0, 0, value)
	_, _, height := fs.VerticalMetrics(f)
	// Defer Fontstash's TOP rounding until the final origin is known.
	r.baseline = it.font.ascender * f32(it.isize) / 10
	n := 0
	q: fs.Quad
	for fs.TextIterNext(f, &it, &q) {
		p := &pieces[n]
		n += 1
		p.x, p.end = it.nextx / s, it.next
		if it.codepoint == ' ' || it.previousGlyphIndex == -1 { continue }
		p.bounds = {q.x0, q.y0 - it.y, q.x1, q.y1 - it.y}
		// Texel coordinates remain valid if the atlas grows before painting.
		p.atlas = {u16(math.round(q.s0 * f32(f.width))), u16(math.round(q.t0 * f32(f.height)))}
	}
	r.pieces = pieces[:n]
	r.dim = {it.nextx / s, height / s}
	return
}

offset_at_x :: proc(r: Run, x: f32) -> int {
	prev: f32
	offset := 0
	for &p in r.pieces {
		if x < (prev + p.x) * 0.5 { break }
		prev, offset = p.x, p.end
	}
	return offset
}

Highlight :: struct { ranges: [][2]int, color: Color }

// Project sorted byte ranges onto glyph advances. Paint overlapping spans only once.
highlight :: proc(pos: [2]f32, run: Run, h: Highlight) {
	i := 0
	x := pos.x
	for r in h.ranges {
		left := x
		for i < len(run.pieces) && run.pieces[i].end <= r.y {
			p := &run.pieces[i]
			x = pos.x + p.x
			if p.end <= r.x { left = x }
			i += 1
		}
		if x > left { rect({left, pos.y, x, pos.y+run.dim.y}, h.color, 2) }
	}
}

text :: proc{text_run, text_string}

@(private)
text_run :: proc(pos: [2]f32, r: Run, color: Color) {
	f := frame
	x, y := math.floor(pos.x * f.scale), math.round(pos.y * f.scale + r.baseline)
	for &p in r.pieces {
		if p.atlas.x == 0 { continue }
		push_rect(f, p.bounds + Bounds{x, y, x, y}, color, color, -f32(p.atlas.x), -f32(p.atlas.y))
	}
}

@(private)
text_string :: proc(pos: [2]f32, value: string, size: f32, color: Color) {
	text_run(pos, run(value, size), color)
}
