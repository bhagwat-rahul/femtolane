#+private
package gui

import "core:os"
import "core:testing"
import "vendor:x11/xlib"
import "../platform"

@(test)
test_clipboard_batch :: proc(t: ^testing.T) {
	// Use an unmapped window and a private selection, never the desktop clipboard.
	if os.get_env("DISPLAY", context.temp_allocator) == "" { return }
	display := xlib.OpenDisplay(nil)
	if !testing.expect(t, display != nil) { return }
	defer xlib.CloseDisplay(display)
	test_draw_scope()
	context.allocator = context.temp_allocator
	n := &platform.state.native
	n.display = display
	n.window = xlib.CreateSimpleWindow(display, xlib.DefaultRootWindow(display), 0, 0, 1, 1, 0, 0, 0)
	n.clipboard = xlib.InternAtom(display, "_FEMTOLANE_TEST_SELECTION", false)
	defer n.display, n.window, n.clipboard, n.selection, n.owns_selection = nil, 0, 0, {}, false

	back, paste, enter := press(.Tab, mods = {.Shift}), press(.V, mods = {.Ctrl}), press(.Enter)
	cases := [?]struct { input: []platform.Event, values: [2]string, clipboard: string }{
		{{press(.X, mods = {.Ctrl}), back, paste, enter}, {"bravo", ""}, "bravo"},
		{{paste, enter, back, press(.C, mods = {.Ctrl})}, {"alpha", "seed"}, "alpha"},
	}
	for c in cases {
		testing.expect(t, platform.clipboard_write("seed"))
		u: UI
		w := platform.Window{focused = true, scale = 1}
		values := [2]string{"alpha", "bravo"}
		drafts := make([]Line_Edit, len(values))
		for &d in drafts { d.buffer = make([]byte, 32) }
		for step in 0..<3 {
			if step == 1 { w.events = events(..c.input) }
			begin_frame(&u, {300, 100}, &w)
			for &d, i in drafts {
				s := line_edit("first" if i == 0 else "second", &d, values[i])
				if step == 0 && i == 1 { request_focus(s.key) }
				if s.committed { values[i] = s.value }
			}
			end_frame()
			clear(&w.events)
			if step != 0 && u.deadline == {} { break }
		}
		testing.expect_value(t, values, c.values)
		testing.expect_value(t, platform.clipboard_read(), c.clipboard)
	}
}
