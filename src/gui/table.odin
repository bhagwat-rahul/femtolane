package gui

import "draw"

@(private)
Table_State :: struct {
	shares: []f32,
	width: f32,
	row, next: int,
}

@(private)
end_table :: proc(previous: Table_State, seed: u64) {
	frame.table = previous
	end_table_part(seed)
}

// Shares belong to the caller and sum to one. Width excludes any scrollbar.
@(deferred_out=end_table)
table :: proc(name: string, shares: []f32, width: f32) -> (Table_State, u64) {
	assert(len(shares) > 0 && width >= 0)
	key, _ := identity(name)
	previous := frame.table
	frame.table = {shares = shares, width = width}
	frame.parent = add({axis = .Y, align = .Start})
	return previous, push_id(u64(key))
}

@(private)
end_table_part :: proc(seed: u64) {
	restore_id(seed)
	leave()
}

// Use the item's stable ID, not its position in the visible window.
@(deferred_out=end_table_part)
table_row :: proc(id: u64, height: Size = {}, background: draw.Color = {}) -> u64 {
	t := &frame.table
	assert(len(t.shares) > 0)
	frame.parent = add({axis = .X, spec = {.X = px(t.width), .Y = height}, background = background})
	t.row, t.next = frame.parent, 0
	return push_id(id)
}

@(deferred_out=end_table_part)
table_cell :: proc(width: Maybe(Size) = nil) -> u64 {
	t := &frame.table
	assert(frame.parent == t.row && t.next < len(t.shares))
	i := t.next
	t.next += 1
	w := width.? or_else px(t.width * t.shares[i])
	frame.parent = add({axis = .X, spec = {.X = w, .Y = {}}})
	return push_id(u64(i))
}

// Dragging changes only adjacent columns. Build the header before the body.
table_header :: proc(titles: []string, height: f32 = 26) {
	shares, width := frame.table.shares, frame.table.width
	assert(len(titles) == len(shares))
	row(px(width), px(height), background = color(.Button))
	for title, i in titles {
		id_scope(u64(i))
		if i+1 < len(shares) {
			grip, _ := identity("###column")
			s := signal(grip)
			if (s.active || s.released) && width > 0 {
				// Subtract motion already applied to the divider in earlier frames.
				if r := region_for(frame.ui, grip); r.key != 0 {
					dx := s.drag_delta.x - (r.original.x - s.press_bounds.x)
					sum := shares[i] + shares[i + 1]
					limit := min(sum / 2, 32 / width)
					shares[i] = clamp(shares[i] + dx / width, limit, sum - limit)
					shares[i + 1] = sum - shares[i]
				}
			}
			w := width*shares[i]
			add({run = draw.run(title, frame.style.font_size), auto_ink = true, spec = {.X = px(max(0,w-5)), .Y = {}}})
			add({key = grip, cursor = .Resize_X, spec = {.X = px(min(5,w)), .Y = fill()}, background = color(.Accent if s.hovered || s.active else .Border)})
		} else { label(title) }
	}
}
