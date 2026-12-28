package platform

import "core:time"
import "../profile"

Cursor :: enum u8 { Arrow, Hand, Text, Resize_X, Resize_Y, Move, Disabled }

Button :: enum {
	MouseLeft, MouseRight, MouseMiddle,
	Escape, Enter, Space, Tab, Left, Right, Up, Down,
	PageUp, PageDown, Home, End, Backspace, Delete, Insert,
	F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
	Minus, Equal, Comma, Zero, One, Two, Three, Four, Five, Six, Seven, Eight, Nine,
	A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z,
}

Buttons :: bit_set[Button]
Modifier :: enum { Ctrl, Shift, Alt, Command }
Modifiers :: bit_set[Modifier; u8]

matches_text :: proc(key: Button, c: rune) -> bool {
	#partial switch key {
	case .Space: return c == ' '
	case .Comma: return c == ',' || c == '<'
	case .Minus: return c == '-' || c == '_'
	case .Equal: return c == '=' || c == '+'
	case .Zero..=.Nine:
		i := int(key) - int(Button.Zero)
		shifted := ")!@#$%^&*("
		return c == '0' + rune(i) || c == rune(shifted[i])
	case .A..=.Z:
		i := rune(key) - rune(Button.A)
		return c == 'a' + i || c == 'A' + i
	}
	return false
}

Event :: struct {
	kind: enum { Press, Release, Scroll, Text, Blur },
	key: Button,
	mods: Modifiers,
	pos: [2]f32, // logical coordinates at the event, not the end of the pump
	delta: [2]f32,
	codepoint: rune,
}

// The design window lives on the main thread for the duration of the session.
Window :: struct {
	native: Native,
	pixels: [2]i32,
	scale: f32, // framebuffer pixels per logical unit
	focused, minimized, should_close: bool,
	mouse: [2]f32, // client pixels from top left, positive down
	down: Buttons,
	mods: Modifiers,
	events: [dynamic]Event,
	redrawing: bool,
	on_resize: proc(data: rawptr),
	resize_data: rawptr,
}

state: Window

// A deferred read returns the caller's cookie once, before later input.
when ODIN_OS != .Linux {
	defer_paste :: proc(cookie: u64) -> bool { return false }
	poll_paste :: proc() -> (cookie: u64, waiting: bool) { return 0, false }
}

open :: proc(title: cstring) -> string {
	state = {pixels = {1024, 720}, scale = 1}
	return native_open(&state, title)
}

close :: proc() {
	state.events = {}
	native_close(&state)
}

// Native waits take milliseconds. Round up so a sub-millisecond remainder
// never turns into a busy loop. A zero deadline means input only.
@(private)
wait_ms :: proc(now, deadline: time.Tick) -> i32 {
	if deadline == {} { return -1 }
	remaining := time.tick_diff(now, deadline)
	if remaining <= 0 { return 0 }
	return i32(min(1 + (remaining - 1) / time.Millisecond, time.Duration(max(i32))))
}

// AppKit and Win32 can run a modal sizing loop inside native_pump. Only
// allow synchronous redraws here, never during initialization or submission.
pump :: proc(deadline: time.Tick, on_resize: proc(data: rawptr), data: rawptr) -> bool {
	profile.scope("Event pump (includes wait)")
	state.on_resize, state.resize_data = on_resize, data
	defer state.on_resize, state.resize_data = nil, nil
	// Bind native callbacks to this frame's arena, including Win32's window procedure.
	state.events = make([dynamic]Event, 0, 16, context.temp_allocator)
	native_pump(&state, wait_ms(time.tick_now(), deadline))
	return !state.should_close
}

@(private)
redraw_resize :: proc(w: ^Window) {
	if w.on_resize == nil || w.redrawing || w.should_close || w.minimized || min(w.pixels.x, w.pixels.y) <= 0 { return }
	w.redrawing = true
	defer w.redrawing = false
	w.on_resize(w.resize_data)
}

@(private)
button :: proc(w: ^Window, b: Button, down: bool) {
	if !down && b not_in w.down { return }
	if down { w.down |= {b} } else { w.down -= {b} }
	append(&w.events, Event{kind = .Press if down else .Release, key = b, pos = w.mouse / w.scale, mods = w.mods})
}

@(private)
scroll :: proc(w: ^Window, delta: [2]f32) {
	append(&w.events, Event{kind = .Scroll, delta = delta, pos = w.mouse / w.scale, mods = w.mods})
}

@(private)
text :: proc(w: ^Window, c: rune) {
	if c < ' ' || c == 127 { return }
	append(&w.events, Event{kind = .Text, codepoint = c, mods = w.mods})
}

@(private)
focus :: proc(w: ^Window, focused: bool) {
	w.focused = focused
	if !focused {
		w.down, w.mods = {}, {}
		if cap(w.events) != 0 { append(&w.events, Event{kind = .Blur}) }
	}
}
