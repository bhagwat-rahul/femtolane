#+private
package gui

import "core:slice"
import "core:testing"
import "../platform"
import "search"

@(test)
test_search_terms :: proc(t: ^testing.T) {
	names := [?]string{"µClock Buffer", "clkbuf", "buf/buf", "Buffer CLOCK", "buf", ""}
	storage: [len(names)]int
	cases := [?]struct { text: string, want: []int }{
		{"  ", {0,1,2,3,4,5}}, {"clkbuf", {1}}, {"buf  clock", {0,3}},
		{"buf buf", {2}}, {"BUF\\b", {2}}, {"buf missing", nil},
	}
	for c in cases {
		hits := search.filter(search.prepare(c.text), names[:], storage[:])
		testing.expectf(t, slice.equal(hits, c.want), "%q: got %v", c.text, hits)
	}
	q := search.prepare("buf clock")
	spans := search.ranges(q, names[0])
	testing.expect(t, search.matches_any(q, names[3]))
	testing.expect(t, !search.matches_any(q, "buf", "clock"))
	// A later match must not overwrite a previous row's paint ranges.
	testing.expect(t, slice.equal(spans, [][2]int{{2,7},{8,11}}))
	// RAD excludes previously matched starts, not every overlapping interval.
	testing.expect(t, slice.equal(search.ranges(search.prepare("bc ab"), "abc"), [][2]int{{0,2},{1,3}}))
	testing.expect_value(t, len(search.ranges(search.prepare("ab bc"), "abc")), 0)
}

@(test)
test_shortcut_search_reload :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	w := platform.Window{focused = true, scale = 1}
	for data, i in ([?]string{`{"F8":"ToggleGrid","Ctrl+G":"ToggleGrid"}`, `{"F9":"ToggleGrid"}`, `{"F9":"Unknown"}`}) {
		testing.expect_value(t, configure_keys(&u, data) == "", i != 2)
		begin_frame(&u, {400, 200}, &w)
		testing.expect_value(t, shortcut_text(.ToggleGrid), "F8  /  Ctrl+G" if i == 0 else "F9")
		testing.expect_value(t, shortcut_matches(.ToggleGrid, search.prepare("F8")), i == 0)
		testing.expect(t, !shortcut_matches(.ToggleGrid, search.prepare("F8 Ctrl")))
		end_frame()
	}
}

@(test)
test_ranked_list :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	scroll: Scroll
	selection: Selection
	names := [?]string{"Clock Buffer", "unrelated", "BUF", "buf2", "buf1"}
	storage: [len(names)]int
	q := search.prepare("buf")
	hits := search.filter(q, names[:], storage[:])
	testing.expect(t, slice.equal(hits, []int{0,2,3,4}))
	search.rank_by_distance(q, names[:], hits)
	testing.expect(t, slice.equal(hits, []int{2,3,4,0}))
	steps := [?]struct { input: []platform.Event, source: int, offset: f64 }{
		{nil, 2, 0}, {{press(.MouseLeft, {12,32}), release({12,32})}, 3, 0},
		{{press(.Down)}, 4, 24}, {{press(.End)}, 0, 48}, {{press(.Down)}, 2, 0}, {nil, -1, 0},
	}
	for step in steps {
		w := platform.Window{scale = 1, focused = true, events = events(..step.input)}
		begin_frame(&u, {200,48}, &w)
		if step.source == -1 { hits = nil }
		selected := search_list("results", q, names[:], hits, &scroll, &selection, {200,48}, 24)
		end_frame()
		testing.expect_value(t, selected, step.source)
		testing.expect_value(t, scroll.offset, step.offset)
	}
}
