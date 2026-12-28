package gui

import "core:time"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import "draw"
import "../platform"

// The caller owns the draft storage. Cursor and mark are UTF-8 byte offsets.
Line_Edit :: struct {
	buffer: []byte,
	blink_start: time.Tick,
	count, cursor, mark: int,
	scroll: f32,
	editing: bool,
}

Edit_Signal :: struct {
	using signal: Signal,
	value: string,
	problem: string,
	committed, cancelled: bool,
	after_change: int, // first event that can navigate the new results
}

@(private)
edit_step :: proc(value: string, start: int, backward, word: bool) -> int {
	i := start
	found_name, found_text := false, false
	for (backward && i > 0) || (!backward && i < len(value)) {
		c: rune
		n: int
		if backward { c, n = utf8.decode_last_rune(value[:i]) } else { c, n = utf8.decode_rune(value[i:]) }
		if word {
			name := c == '_' || unicode.is_letter(c) || unicode.is_digit(c)
			space := unicode.is_space(c)
			if found_name && !name || found_text && space { break }
			found_name = found_name || name
			found_text = found_text || !space
		}
		i += -n if backward else n
		if !word { break }
	}
	return i
}

@(private)
edit_replace :: proc(d: ^Line_Edit, insert: string) -> bool {
	lo, hi := min(d.cursor, d.mark), max(d.cursor, d.mark)
	end := lo + len(insert)
	count := end + d.count - hi
	// Reject oversized replacements atomically, preserving the selection and tail.
	if count > len(d.buffer) { return false }
	changed := string(d.buffer[lo:hi]) != insert
	copy(d.buffer[end:count], d.buffer[hi:d.count])
	copy(d.buffer[lo:end], insert)
	d.count, d.cursor, d.mark = count, end, end
	return changed
}

@(private)
edit_paste :: proc(d: ^Line_Edit, value: string) -> bool {
	line := value
	for c, i in value {
		if c < ' ' || c == 127 || c == '\u2028' || c == '\u2029' { line = value[:i]; break }
	}
	return line != "" && utf8.valid_string(line) && edit_replace(d, line)
}

@(private)
edit_action :: proc(d: ^Line_Edit, e: Input) -> bool {
	if e.kind == .Text {
		bytes, n := utf8.encode_rune(e.codepoint)
		return edit_replace(d, string(bytes[:n]))
	}
	if e.kind == .Paste { return edit_paste(d, e.paste) }
	if e.step.y != 0 { return false }
	value := string(d.buffer[:d.count])
	lo, hi := min(d.cursor, d.mark), max(d.cursor, d.mark)
	if .Copy in e.flags && (lo == hi || !platform.clipboard_write(value[lo:hi])) { return false }
	if .Delete in e.flags && lo != hi { return edit_replace(d, "") }
	backward := e.step.x < 0
	switch e.unit {
	case .Whole: d.cursor = 0 if backward else d.count
	case .Line:
		if backward {
			home := 0
			for c, i in value { if !unicode.is_space(c) { home = i; break } }
			d.cursor = 0 if d.cursor == home else home
		} else { d.cursor = d.count }
	case .Single, .Word:
		if e.step.x == 0 { break }
		if lo != hi && .KeepMark not_in e.flags {
			d.cursor = lo if backward else hi
		} else {
			d.cursor = edit_step(value, d.cursor, backward, e.unit == .Word)
		}
	case .Page: return false
	}
	if .Delete in e.flags { return edit_replace(d, "") }
	if .KeepMark not_in e.flags { d.mark = d.cursor }
	return false
}

// Double-click or press Enter to select the initial value. Commit with Enter;
// Escape or focus loss discards the draft. Keep d and its buffer alive through end_frame.
// On commit, value is the last accepted text, even if a new draft has started.
// Copy it before the frame ends. A modal query owns focus and stays live on Enter.
line_edit :: proc(name: string, d: ^Line_Edit, initial: string, query := false) -> Edit_Signal {
	key, _ := identity(name)
	return edit_control(key, d, initial, .Query if query else .Standalone, nil)
}

@(private)
Edit_Mode :: enum { Standalone, Form, Query }

@(private)
edit_control :: proc(key: Key, d: ^Line_Edit, initial: string, mode: Edit_Mode, rule: Field_Rule) -> Edit_Signal {
	query := mode == .Query
	if query { request_focus(key) }
	s := Edit_Signal{signal = signal_state(key), value = initial}
	b := control_box(key, "", 0)
	b.cursor = .Text
	b.flags += {.Editable}
	if query { b.flags += {.Query} }
	b.extent = {10 * b.font_size, b.font_size}
	paint: Edit_Paint
	run: draw.Run
	if is_interactive() {
		if query { d.editing = true }
		else if d.editing && frame.initial_focus != key {
			// Invalid drafts survive Tab, but never carry over to a reopened form.
			d.editing = mode == .Form && region_for(frame.ui, key).key != 0
		}
		index := 0
		for e in next_event(&s.signal, &index) {
			if e.kind != .Scroll { d.blink_start = frame_time() }
			if e.kind == .Blur && (query || !d.editing) { continue }
			accept := e.kind == .Accept || e.kind == .Blur && mode == .Form
			if !d.editing && e.kind == .Edit {
				// A focused, inactive cell is selected as a whole. A failed cut is a no-op.
				if s.value == "" || .Copy in e.flags && !platform.clipboard_write(s.value) { continue }
				if .Delete not_in e.flags { continue }
				d.count, d.mark, d.cursor, d.scroll = 0, 0, 0, 0
				d.editing, s.changed, s.after_change, accept = true, true, index, true
				s.cancelled = false
			} else if !d.editing {
				if !e.double_clicked && e.kind != .Accept && e.kind != .Text && e.kind != .Paste &&
				   !(e.kind == .Navigate && e.step.x != 0) { continue }
				if len(s.value) > len(d.buffer) { continue }
				d.count = copy(d.buffer, s.value)
				d.cursor, d.mark, d.scroll, d.editing = d.count, 0, 0, true
				s.cancelled = false
				if e.kind == .Accept || e.double_clicked { continue }
			}
			if query && e.kind == .Accept { s.committed = true; continue }
			if accept || e.kind == .Cancel || e.kind == .Blur {
				// Reject before leaving edit mode: later events may correct this draft.
				if accept && rule != nil && check_field(rule, string(d.buffer[:d.count]), commit = true) != "" { continue }
				run = {}
				d.editing, s.cancelled = false, !accept
				if e.kind == .Cancel { frame.cancel_pending = false }
				if accept {
					s.committed = true
					s.value = strings.clone(string(d.buffer[:d.count]), context.temp_allocator)
				}
				continue
			}
			if e.kind == .Text || e.kind == .Edit || e.kind == .Navigate || e.kind == .Paste {
				if edit_action(d, e) { s.changed, s.after_change, run = true, index, {} }
			} else if e.kind == .Press || e.kind == .Release {
				x := e.pos.x - e.bounds.x - b.padding.x + d.scroll
				if run.pieces == nil { run = draw.run(string(d.buffer[:d.count]), b.font_size) }
				d.cursor = draw.offset_at_x(run, x)
				if e.kind == .Press && .KeepMark not_in e.flags { d.mark = d.cursor }
				if e.double_clicked { d.mark, d.cursor = 0, d.count }
			}
		}
		if s.cancelled { s.changed = false }
		if d.editing {
			if run.pieces == nil { run = draw.run(string(d.buffer[:d.count]), b.font_size) }
			if s.dragging {
				x := frame.mouse.x - s.press_bounds.x - b.padding.x + d.scroll
				d.cursor = draw.offset_at_x(run, x)
			}
			paint.draft = d
			if rule != nil { s.problem = check_field(rule, string(d.buffer[:d.count])) }
			if query || !s.committed { s.value = string(d.buffer[:d.count]) }
		}
	}
	// Draft width must not affect layout. Add the fixed-size field before its text.
	b.paint = paint
	i := add(b)
	frame.boxes[i].run = run if paint.draft != nil else draw.run(s.value, b.font_size)
	return s
}

@(private)
Edit_Paint :: struct { draft: ^Line_Edit }

@(private)
draw_edit :: proc(b: ^Box, s: Signal, d: ^Line_Edit) {
	paint_control(b)
	pos := b.bounds.xy + b.padding
	right := b.bounds.z - b.padding.x
	if right <= pos.x { return }
	draw.push_clip({pos.x, b.bounds.y, right, b.bounds.w})
	defer draw.pop_clip()
	if d != nil {
		cursor, mark: f32
		for &p in b.run.pieces {
			if p.end == d.cursor { cursor = p.x }
			if p.end == d.mark { mark = p.x }
		}
		width := max(0, right - pos.x - 2)
		margin := min(width/2, b.font_size * 2)
		d.scroll = clamp(d.scroll, cursor + margin - width, cursor - margin)
		d.scroll = clamp(d.scroll, 0, max(0, b.run.dim.x - width))
		pos.x -= d.scroll
		y := pos.y + b.font_size
		if s.focused && cursor != mark {
			draw.rect({pos.x + min(cursor, mark), pos.y, pos.x + max(cursor, mark), y}, color(.Selection))
		}
		if s.focused {
			interval :: 500 * time.Millisecond
			elapsed := time.tick_diff(d.blink_start, frame_time())
			if s.active || elapsed % (2 * interval) < interval {
				draw.rect({pos.x + cursor, pos.y, pos.x + cursor + 1.5, y}, color(.Cursor))
			}
			if !s.active { request_frame(interval - elapsed % interval) }
		}
	}
	draw.text(pos, b.run, b.ink)
}
