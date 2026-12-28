package gui

import "draw"

inside :: proc(r: draw.Bounds, pt: Vec) -> bool {
	return pt.x >= r.x && pt.x < r.z && pt.y >= r.y && pt.y < r.w
}

Axis :: enum u8 { X, Y }
@(private, rodata)
OTHER_AXIS := [Axis]Axis{.X = .Y, .Y = .X}

Align :: enum u8 { Center, Start, End }
Size :: struct {
	kind: enum u8 { Content, Pixels, Percent, Fill },
	value, minimum: f32,
}

px :: proc(n: f32) -> Size { return {.Pixels, n, n} }
em :: proc(n: f32) -> Size { return px(n * frame.style.font_size) }
pct :: proc(fraction: f32, minimum: f32 = 0) -> Size { return {.Percent, fraction, minimum} }
@(private)
FILL :: Size{.Fill, 1, 0}
fill :: proc(weight: f32 = 1, minimum: f32 = 0) -> Size { return {.Fill, weight, minimum} }

@(private)
Box :: struct {
	parent, first, last, next: int,
	axis: Axis,
	align: Align,
	flags: Interaction,
	cursor: Cursor,
	fixed_root, overflow, measured: bool,
	padding: Vec,
	gap, row_height: f32,
	spec: [Axis]Size,
	extent: Vec,
	bounds: draw.Bounds,
	key, scope: Key,
	clip: draw.Bounds,
	offset: f32,
	background, ink: draw.Color,
	overrides: ^Color_Override,
	run: draw.Run,
	text_offset: f32,
	font_size, radius: f32,
	tags: Tags,
	auto_ink: bool,
	paint: Paint,
}

@(private)
add :: proc(box: Box) -> int {
	i := len(frame.boxes)
	append(&frame.boxes, box)
	b := &frame.boxes[i]
	b.tags += frame.tags
	b.overrides = frame.overrides
	b.scope = frame.focus_scope
	if frame.disabled { b.flags += {.Disabled} }
	if frame.command_control { b.flags += {.Command} }
	b.parent = frame.parent
	p := &frame.boxes[b.parent]
	if p.row_height > 0 { b.spec[.Y] = px(p.row_height) }
	if p.first == 0 { p.first = i } else { frame.boxes[p.last].next = i }
	p.last = i
	if len(b.run.pieces) != 0 { b.extent = b.run.dim }
	b.extent.x += b.text_offset
	return i
}

@(private)
leave :: proc() { frame.parent = frame.boxes[frame.parent].parent }

// Named panes also capture input in the gaps between their children.
@(deferred_none=leave)
pane :: proc(bounds: draw.Bounds, background: draw.Color = {}, name := "") {
	assert(frame.parent == 0)
	b := Box{axis = .Y, tags = frame.tags, fixed_root = true, bounds = bounds, background = background}
	if name != "" {
		b.key, _ = identity(name)
		b.flags = {.Scrollable, .Pane}
	}
	frame.parent = len(frame.boxes)
	append(&frame.boxes, b)
}

@(deferred_none=leave)
row :: proc(width: Size = {}, height: Size = {}, padding: Vec = {}, gap: f32 = 0, align: Align = .Center, background: draw.Color = {}) {
	frame.parent = add({axis = .X, spec = {.X = width, .Y = height}, padding = padding, gap = gap, align = align, background = background})
}

@(deferred_none=leave)
column :: proc(width: Size = {}, height: Size = {}, padding: Vec = {}, gap: f32 = 0, align: Align = .Center, background: draw.Color = {}) {
	frame.parent = add({axis = .Y, spec = {.X = width, .Y = height}, padding = padding, gap = gap, align = align, background = background})
}

spacer :: proc(size := FILL) {
	b: Box
	b.spec[frame.boxes[frame.parent].axis] = size
	add(b)
}

@(private)
measure_children :: proc(root: int) {
	boxes := frame.boxes[:]
	// Bottom up: content includes padding, sibling gaps and the children's intrinsic sizes.
	for i := len(boxes)-1; i > root; i -= 1 {
		b := &boxes[i]
		if b.fixed_root || b.measured { continue }
		b.measured = true
		b.extent += 2 * b.padding
		for s, axis in b.spec {
			switch s.kind {
			case .Content: b.extent[axis] = max(s.minimum, b.extent[axis])
			case .Pixels: b.extent[axis] = s.value
			case .Percent, .Fill: b.extent[axis] = s.minimum
			}
		}
		p := &boxes[b.parent]
		d, cross := p.axis, OTHER_AXIS[p.axis]
		if b.next != 0 { p.extent[d] += p.gap }
		p.extent[d] += b.extent[d]
		p.extent[cross] = max(p.extent[cross], b.extent[cross])
	}
}

@(private)
layout :: proc() {
	measure_children(0)
	boxes := frame.boxes[:]
	// Top down: percentages use the padded parent. Fill shares only the remaining space.
	for &p, index in boxes {
		if index == 0 || p.fixed_root { p.clip = p.bounds }
		if p.first == 0 { continue }
		d, cross := p.axis, OTHER_AXIS[p.axis]
		start, end := p.bounds.xy + p.padding, p.bounds.zw - p.padding
		space := end - start
		remaining, weight := space[d], f32(0)
		for i := p.first; i != 0; i = boxes[i].next {
			b := &boxes[i]
			for s, axis in b.spec {
				if s.kind == .Percent { b.extent[axis] = max(s.minimum, space[axis] * s.value) }
				if s.kind == .Fill { b.extent[axis] = s.minimum }
			}
			if b.spec[d].kind == .Fill { weight += b.spec[d].value }
			if b.spec[cross].kind == .Fill { b.extent[cross] = max(b.spec[cross].minimum, space[cross]) }
			remaining -= b.extent[d]
			if b.next != 0 { remaining -= p.gap }
		}
		start[d] -= p.offset
		for i := p.first; i != 0; i = boxes[i].next {
			b := &boxes[i]
			if b.spec[d].kind == .Fill && weight > 0 { b.extent[d] += max(0, remaining) * b.spec[d].value / weight }
			pos := start
			slack := max(0, space[cross] - b.extent[cross])
			switch p.align {
			case .Start:
			case .Center: pos[cross] += slack * 0.5
			case .End: pos[cross] += slack
			}
			// Preserve uncut dimensions for child layout, even on a partially visible row.
			b.bounds = {pos.x, pos.y, min(end.x, pos.x + b.extent.x), min(end.y, pos.y + b.extent.y)}
			if p.overflow { b.bounds[int(d)+2] = pos[d] + b.extent[d] }
			b.clip = {max(p.clip.x, pos.x), max(p.clip.y, pos.y),
			          min(p.clip.z, b.bounds.z), min(p.clip.w, b.bounds.w)}
			start[d] += b.extent[d] + p.gap
		}
	}
}
