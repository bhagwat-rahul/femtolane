package gui

import "core:math"
import "draw"

// Keep large offsets out of f32 layout coordinates. Only the partial row enters layout.
Scroll :: struct {
	offset: f64,
	grab: f32,
}

Selection :: struct { cursor, mark: int }
Row_Range :: struct { first, end: int }
Row_Block :: struct { items, rows_per_item: int }

// Each run describes consecutive logical items of the same expanded height.
row_from_item :: proc(blocks: []Row_Block, index: int) -> int {
	row, item := 0, index
	for b in blocks {
		if item < b.items { return row + item*b.rows_per_item }
		item -= b.items
		row += b.items*b.rows_per_item
	}
	return row + item
}

item_from_row :: proc(blocks: []Row_Block, index: int) -> int {
	item, row := 0, index
	for b in blocks {
		if row < b.items*b.rows_per_item { return item + row/b.rows_per_item }
		row -= b.items*b.rows_per_item
		item += b.items
	}
	return item + row
}

@(private)
Thumb :: struct { axis: Axis, start, length: f32 }

@(private)
draw_thumb :: proc(box: ^Box, s: Signal, t: ^Thumb) {
	paint_box(box)
	r := box.bounds
	b := r + draw.Bounds{2,2,-2,-2}
	b[t.axis] = r[t.axis] + t.start
	b[int(t.axis)+2] = b[t.axis] + t.length
	draw.rect(b, color(.Accent if s.active || s.hovered else .Text), 4)
}

SCROLL_BAR :: 12

@(private)
begin_scroll :: proc(key: Key, size: Vec, axis: Axis) {
	frame.parent = add({key = key, axis = OTHER_AXIS[axis], spec = {.X = px(size.x), .Y = px(size.y)}})
	frame.parent = add({axis = axis, spec = {.X = fill(), .Y = fill()}, align = .Start, overflow = true})
}

@(private)
update_scroll :: proc(state: ^Scroll, content: f64, unit: f32,
                      selection: ^Selection = nil, count := 0, blocks: []Row_Block = nil) {
	body := frame.parent
	axis := frame.boxes[body].axis
	frame.parent = frame.boxes[body].parent
	outer := &frame.boxes[frame.parent]
	key := outer.key
	span := outer.spec[axis].value
	limit := max(0, content - f64(span))
	if limit > 0 { outer.flags += {.Scrollable} }
	if selection != nil { outer.flags += {.Focusable} }
	state.offset = clamp(state.offset, 0, limit)
	last := 0
	if selection != nil && is_interactive() {
		last = item_from_row(blocks, max(0, count - 1))
		selection.cursor = clamp(selection.cursor, 0, last)
		selection.mark = clamp(selection.mark, 0, last)
	}
	bar: Key
	length, travel: f32
	if limit > 0 && span > 0 {
		id_scope(u64(key))
		bar, _ = identity("###scrollbar")
		length = clamp(span * f32(f64(span) / content), min(18, span / 2), span)
		travel = span - length
	}
	// A click or navigation key must see all preceding wheel and thumb movements.
	s, index := Signal{key = key}, 0
	for e in next_event(&s, &index, bar) {
		if e.target == key {
			if e.kind == .Scroll {
				delta := e.delta.x if axis == .X && e.delta.x != 0 else -e.delta.y
				state.offset = clamp(state.offset + f64(delta * unit * 3), 0, limit)
			} else if selection != nil && count > 0 && (e.kind == .Navigate || e.kind == .Press) {
				navigate(e, state, selection, blocks, count, last, span, unit)
			}
		} else {
			at := e.pos[axis] - e.bounds[axis]
			if e.kind == .Press {
				state.grab = at - travel * f32(state.offset / limit)
				if state.grab < 0 || state.grab > length {
					state.offset = clamp(state.offset + f64(-span if state.grab < 0 else span), 0, limit)
					state.grab = -1
				}
			} else if e.kind == .Release && state.grab >= 0 && travel > 0 {
				state.offset = limit * f64(clamp((at - state.grab) / travel, 0, 1))
			}
		}
	}
	if bar != 0 {
		if signal_state(bar).active && state.grab >= 0 && travel > 0 {
			state.offset = limit*f64((frame.mouse[axis]-frame.ui.active_bounds[axis]-state.grab)/travel)
		}
		state.offset = clamp(state.offset, 0, limit)
		thumb := new_clone(Thumb{axis, travel * f32(state.offset / limit), length}, context.temp_allocator)
		track := Box{key = bar, background = color(.Border), paint = thumb, spec = {.X = fill(), .Y = fill()}}
		track.spec[OTHER_AXIS[axis]] = px(SCROLL_BAR)
		add(track)
	}
	frame.parent = body
}

@(private)
end_scroll :: proc() { leave(); leave() }

// Ordinary containers can measure their children at scope exit. Lists need the range up front.
@(deferred_out=finish_container)
scroll_container :: proc(name: string, scroll: ^Scroll, size: Vec, content: f64 = -1, axis: Axis = .Y) -> ^Scroll {
	key, _ := identity(name)
	begin_scroll(key, size, axis)
	if content < 0 { return scroll }
	scroll_content(scroll, content)
	return nil
}

@(private)
finish_container :: proc(scroll: ^Scroll) {
	if scroll != nil {
		measure_children(frame.parent)
		body := &frame.boxes[frame.parent]
		scroll_content(scroll, f64(body.extent[body.axis]))
	}
	end_scroll()
}

@(private)
scroll_content :: proc(scroll: ^Scroll, length: f64) {
	state := scroll^
	update_scroll(&state, length, frame.style.font_size)
	if is_interactive() { scroll^ = state }
	frame.boxes[frame.parent].offset = f32(state.offset)
}

scroll_to_row :: proc(state: ^Scroll, row: int, height, row_height: f32) {
	top := f64(row)*f64(row_height)
	state.offset = min(top, max(state.offset, top+f64(row_height)-f64(height)))
}

@(private)
navigate :: proc(e: Input, state: ^Scroll, selection: ^Selection, blocks: []Row_Block, count, last: int, height, row_height: f32) {
	cursor := selection.cursor
	if e.kind == .Press {
		row := int((state.offset + f64(e.pos.y - e.bounds.y)) / f64(row_height))
		if row >= count { return }
		cursor = item_from_row(blocks, row)
	} else {
		switch e.unit {
		case .Single:
			if e.step.y == 0 { return }
			cursor = (cursor + last + 1 + int(e.step.y)) % (last + 1)
		case .Page: cursor += int(e.step.y) * max(1, int(height / row_height) - 3)
		case .Line, .Whole: cursor = 0 if e.step.x < 0 else last
		case .Word: return
		}
	}
	selection.cursor = clamp(cursor, 0, last)
	if .KeepMark not_in e.flags { selection.mark = selection.cursor }
	if e.kind == .Navigate { scroll_to_row(state, row_from_item(blocks, selection.cursor), height, row_height) }
}

// Count is in physical rows. The optional selection indexes logical items, like RAD's cursor/mark.
@(deferred_none=end_scroll)
scroll_list :: proc(name: string, scroll: ^Scroll, size: Vec, count: int, row_height: f32,
                    selection: ^Selection = nil, blocks: []Row_Block = nil, query: ^Edit_Signal = nil) -> Row_Range {
	assert(count >= 0 && row_height > 0 && size.x >= 0 && size.y >= 0)
	key, _ := identity(name)
	// A query field keeps the caret and horizontal navigation while its list takes vertical steps.
	if query != nil {
		for &e in frame.events[query.after_change:] {
			if e.target == query.key && e.kind == .Navigate && e.step.y != 0 { e.target = key }
		}
	}
	h := f64(row_height)
	state := scroll^
	begin_scroll(key, size, .Y)
	update_scroll(&state, f64(count) * h, row_height, selection, count, blocks)
	if is_interactive() { scroll^ = state }
	if size.y == 0 || size.x == 0 { return {} }
	first := int(state.offset/h)
	frame.boxes[frame.parent].row_height = row_height
	frame.boxes[frame.parent].offset = f32(state.offset-f64(first)*h)
	return {first, min(count, int(math.ceil((state.offset+f64(size.y))/h)))}
}
