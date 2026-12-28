#+private
package platform

import "core:testing"
import "core:time"

@(test)
test_native_wait :: proc(t: ^testing.T) {
	now := time.tick_now()
	testing.expect_value(t, wait_ms(now, {}), i32(-1))
	testing.expect_value(t, wait_ms(now, time.tick_add(now, -1)), i32(0))
	testing.expect_value(t, wait_ms(now, now), i32(0))
	testing.expect_value(t, wait_ms(now, time.tick_add(now, time.Millisecond)), i32(1))
	testing.expect_value(t, wait_ms(now, time.tick_add(now, time.Millisecond + 1)), i32(2))
}

@(test)
test_input_stream :: proc(t: ^testing.T) {
	w := Window{scale = 2, mouse = {22, 46}, focused = true, mods = {.Shift}}
	w.events = make([dynamic]Event, 0, 2, context.temp_allocator)
	button(&w, .MouseLeft, true)
	w.mouse, w.mods = {80, 10}, {}
	button(&w, .MouseLeft, false)
	button(&w, .Down, true)
	button(&w, .Down, true)
	text(&w, 'λ')
	scroll(&w, {1, -2})
	focus(&w, false)
	button(&w, .Down, false)
	testing.expect_value(t, len(w.events), 7)
	testing.expect_value(t, w.events[0], Event{kind = .Press, pos = {11, 23}, mods = {.Shift}, key = .MouseLeft})
	testing.expect_value(t, w.events[1], Event{kind = .Release, pos = {40, 5}, key = .MouseLeft})
	testing.expect(t, w.events[2].key == .Down && w.events[2] == w.events[3])
	testing.expect(t, w.events[4].kind == .Text && w.events[4].codepoint == 'λ')
	testing.expect(t, w.events[5].kind == .Scroll && w.events[5].delta == [2]f32{1, -2})
	testing.expect(t, w.events[6].kind == .Blur && w.down == {})
}
