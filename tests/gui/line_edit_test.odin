#+private
package gui

import "core:testing"
import "../platform"

@(test)
test_modal_field_actions :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	Action :: enum { Apply, Invalid, Tab, Escape, Batched_Escape }
	for action in Action {
		u: UI
		d := new(Line_Edit)
		d.buffer = make([]byte, 32)
		draft, model := 24, 24
		apply: Signal
		w := platform.Window{focused = true, scale = 1}
		for i in 0..<4 {
			w.events = nil
			if i == 1 {
				w.events = events({kind = .Text, codepoint = '3'}, {kind = .Text, codepoint = '7'})
				if action == .Invalid { w.events = events({kind = .Text, codepoint = '1'}) }
				if action == .Batched_Escape { append(&w.events, press(.Escape)) }
			}
			if i == 2 {
				switch action {
				case .Apply, .Invalid:
					w.mouse = center(region_for(u.menu_ui, apply.key).bounds)
					w.events = events(press(.MouseLeft, w.mouse), release(w.mouse))
				case .Tab: w.events = events(press(.Tab))
				case .Escape: w.events = events(press(.Escape))
				case .Batched_Escape:
				}
			}
			if i == 3 && (action == .Escape || action == .Batched_Escape) { w.events = events(press(.Escape)) }
			begin_frame(&u, {500, 400}, &w)
			if i == 0 { open_context_menu(100, modal = true) }
			if context_menu_is_open(100) {
				context_menu(100, 260)
				s := number_field("Spacing", d, &draft, 12, 60)
				if i == 0 { request_focus(s.key) }
				apply = button("Apply", default_action = true)
				if apply.clicked { model = draft }
				if i >= 2 && action == .Invalid { testing.expect(t, !apply.clicked && s.problem != "" && s.value == "1") }
				if i == 2 && action == .Tab { testing.expect(t, apply.focused && s.committed) }
				if i == 2 && action == .Escape { testing.expect(t, s.cancelled && s.value == "24") }
			}
			end_frame()
			testing.expect_value(t, u.menu.key != 0, i < 3 || action != .Escape && action != .Batched_Escape)
		}
		testing.expect_value(t, draft, 37 if action == .Apply || action == .Tab else 24)
		testing.expect_value(t, model, 37 if action == .Apply else 24)
	}
}

@(test)
test_whole_field_delete :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	u: UI
	d := new(Line_Edit)
	d.buffer = make([]byte, 32)
	edit_frame(&u, d, "old")
	s := edit_frame(&u, d, "old", press(.Tab), press(.Delete))
	testing.expect(t, s.committed && s.changed && s.value == "")
}

@(test)
test_decimal_fields :: proc(t: ^testing.T) {
	test_draw_scope()
	context.allocator = context.temp_allocator
	check :: proc(t: ^testing.T, $T: typeid) {
		u: UI
		d := new(Line_Edit)
		d.buffer = make([]byte, 48)
		value := T(7)
		w := platform.Window{focused = true, scale = 1}
		begin_frame(&u, {300, 100}, &w)
		number_field("Value", d, &value, -50, 50)
		end_frame()
		for text in ([]string{"_12", "1_2_", "0x1p1", "1e-999", "NaN", "1e+", "-12", "2.5e1"}) {
			old := value
			w.events = events(press(.Tab), press(.A, mods = {.Ctrl}))
			for c in text { append(&w.events, platform.Event{kind = .Text, codepoint = c}) }
			append(&w.events, press(.Enter))
			begin_frame(&u, {300, 100}, &w)
			s := number_field("Value", d, &value, -50, 50)
			end_frame()
			if text == "-12" { testing.expect(t, s.committed && value == -12) }
			else if T == f64 && text == "2.5e1" { testing.expect(t, s.committed && value == 25) }
			else { testing.expect(t, !s.committed && s.problem != "" && value == old) }
		}
	}
	check(t, int)
	check(t, f64)
}

@(test)
test_number_field :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	d := new(Line_Edit, context.temp_allocator)
	d.buffer = make([]byte, 48, context.temp_allocator)
	value := 24
	Step :: enum { Show, Invalid, Correct, Cancel, Upper, Draft }
	inputs := [Step][]platform.Event{
		.Show = nil,
		.Invalid = {press(.Tab), {kind = .Text, codepoint = '1'}, press(.Enter)},
		.Correct = {press(.Enter), {kind = .Text, codepoint = '2'}, press(.Enter), {kind = .Text, codepoint = 'x'}},
		.Cancel = {press(.Escape)},
		.Upper = {{kind = .Text, codepoint = '6'}, {kind = .Text, codepoint = '0'}, press(.Enter),
		          {kind = .Text, codepoint = '3'}, {kind = .Text, codepoint = '7'}},
		.Draft = nil,
	}
	for input, step in inputs {
		w := platform.Window{focused = true, scale = 1, events = events(..input)}
		begin_frame(&u, {300, 100}, &w)
		s := number_field("Spacing", d, &value, 12, 60)
		end_frame()
		switch step {
		case .Show: testing.expect_value(t, s.value, "24")
		case .Invalid: testing.expect(t, !s.committed && s.problem != "" && s.value == "1" && value == 24)
		case .Correct: testing.expect(t, s.committed && s.value == "12" && value == 12 && s.problem != "")
		case .Cancel: testing.expect(t, s.cancelled && s.problem == "" && value == 12)
		case .Upper: testing.expect(t, s.committed && s.value == "60" && value == 60)
		case .Draft: testing.expect(t, !s.committed && s.value == "37" && s.problem == "" && value == 60)
		}
	}
}

@(test)
test_field_validation :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	d := new(Line_Edit, context.temp_allocator)
	name := new(Line_Edit, context.temp_allocator)
	d.buffer = make([]byte, 48, context.temp_allocator)
	name.buffer = make([]byte, 48, context.temp_allocator)
	x := 0.12345678912345678
	inputs := [][]platform.Event{
		nil, {press(.Tab), press(.Enter), press(.Enter)},
		{{kind = .Text, codepoint = '1'}, {kind = .Text, codepoint = 'x'}, press(.Enter)},
		{press(.Backspace), {kind = .Text, codepoint = '.'}, {kind = .Text, codepoint = '5'}, press(.Enter)},
		{press(.Tab), press(.Enter), press(.Backspace), press(.Enter)},
		{{kind = .Text, codepoint = 'λ'}, press(.Enter)},
	}
	for input, i in inputs {
		w := platform.Window{focused = true, scale = 1, events = events(..input)}
		begin_frame(&u, {300, 200}, &w)
		ratio := number_field("Ratio", d, &x, -2, 2)
		s := text_field("Name", name, "old", proc(text: string) -> string { return "Required" if text == "" else "" })
		end_frame()
		switch i {
		case 1: testing.expect(t, ratio.committed && x == 0.12345678912345678)
		case 2: testing.expect(t, !ratio.committed && ratio.problem != "" && x == 0.12345678912345678)
		case 3: testing.expect(t, ratio.committed && x == 1.5)
		case 4: testing.expect(t, !s.committed && s.problem == "Required")
		case 5: testing.expect(t, s.committed && s.value == "λ" && s.problem == "")
		}
	}
}

edit_frame :: proc(u: ^UI, d: ^Line_Edit, initial: string, input: ..platform.Event) -> Edit_Signal {
	w := platform.Window{focused = true, scale = 1, events = events(..input)}
	begin_frame(u, {300, 100}, &w)
	defer end_frame()
	return line_edit("field", d, initial)
}

@(test)
test_edit_after_commit :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	d := new(Line_Edit, context.temp_allocator)
	d.buffer = make([]byte, 32, context.temp_allocator)
	edit_frame(&u, d, "old")
	edit_frame(&u, d, "old", press(.Tab), {kind = .Text, codepoint = 'a'})
	s := edit_frame(&u, d, "old", press(.Enter), {kind = .Text, codepoint = 'β'})
	testing.expect(t, s.committed && s.focused && s.value == "a")
	testing.expect_value(t, edit_frame(&u, d, "a").value, "β")
	s = edit_frame(&u, d, "a", press(.Escape), {kind = .Text, codepoint = 'c'})
	testing.expect(t, !s.committed && s.value == "c")
}

@(test)
test_printable_commands :: proc(t: ^testing.T) {
	test_draw_scope()
	log: [dynamic; 4]Command_ID
	u := UI{app = &log, on_command = proc(app: rawptr, id: Command_ID) -> bool {
		append(cast(^[dynamic; 4]Command_ID)app, id)
		return false
	}}
	defer delete(u.regions)
	testing.expect_value(t, configure_keys(&u, `{"G":"ToggleGrid","F":"FocusNext","F5":"ResetLayout"}`), "")
	defer free(u.keys)
	d := new(Line_Edit, context.temp_allocator)
	d.buffer = make([]byte, 32, context.temp_allocator)
	edit_frame(&u, d, "old")
	s := edit_frame(&u, d, "old", press(.G), {kind = .Text, codepoint = 'g'},
	                press(.F), {kind = .Text, codepoint = 'f'}, press(.G), {kind = .Text, codepoint = 'g'},
	                press(.F5), {kind = .Text, codepoint = 'λ'})
	testing.expect(t, len(log) == 2 && log[0] == .ToggleGrid && log[1] == .ResetLayout)
	testing.expect_value(t, s.value, "gλ")
	s = edit_frame(&u, d, "old", press(.A, mods = {.Ctrl}), press(.Space), {kind = .Text, codepoint = ' '})
	testing.expect_value(t, s.value, " ")
}

@(test)
test_line_edit_utf8 :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	d := new(Line_Edit, context.temp_allocator)
	d.buffer = make([]byte, 10, context.temp_allocator)
	edit_frame(&u, d, "")
	edit_frame(&u, d, "", press(.Tab), press(.Enter))
	testing.expect(t, edit_paste(d, "aλ🙂xyz\r\nignored"))
	s := edit_frame(&u, d, "", press(.Home), press(.Right), press(.Delete), press(.Right, mods = {.Shift}))
	testing.expect_value(t, s.value, "a🙂xyz")
	testing.expect(t, d.cursor == 5 && d.mark == 1)
	testing.expect(t, !edit_paste(d, "toolong") && !edit_paste(d, "\xff"))
	testing.expect(t, d.cursor == 5 && d.mark == 1 && string(d.buffer[:d.count]) == "a🙂xyz")
	s = edit_frame(&u, d, "", press(.Backspace), {kind = .Text, codepoint = 'λ'})
	testing.expect_value(t, s.value, "aλxyz")
	s = edit_frame(&u, d, "", press(.Backspace))
	testing.expect(t, d.mark == 1 && d.cursor == 1 && s.value == "axyz")
}

@(test)
test_line_edit_navigation :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	d := new(Line_Edit, context.temp_allocator)
	d.buffer = make([]byte, 32, context.temp_allocator)
	initial :: "  top/clk_2"
	edit_frame(&u, d, initial)
	edit_frame(&u, d, initial, press(.Tab), press(.A, mods = {.Command}))
	testing.expect(t, d.editing && d.mark == 0 && d.cursor == 11)
	edit_frame(&u, d, initial, press(.End), press(.Left, mods = {.Ctrl, .Shift}))
	testing.expect(t, d.cursor == 6 && d.mark == 11)
	edit_frame(&u, d, initial, press(.Right))
	testing.expect(t, d.cursor == 11 && d.mark == 11)
	edit_frame(&u, d, initial, press(.Home))
	testing.expect_value(t, d.cursor, 2)
	edit_frame(&u, d, initial, press(.Home))
	testing.expect_value(t, d.cursor, 0)
	edit_frame(&u, d, initial, press(.Right, mods = {.Alt}))
	testing.expect_value(t, d.cursor, 5)
	edit_frame(&u, d, initial, press(.Left, mods = {.Command, .Shift}))
	testing.expect(t, d.mark == 5 && d.cursor == 0)
	s := edit_frame(&u, d, initial, press(.End), press(.Backspace, mods = {.Ctrl}))
	testing.expect_value(t, s.value, "  top/")
	edit_frame(&u, d, initial, press(.A, mods = {.Ctrl}), press(.Delete))
	testing.expect(t, d.count == 0 && d.cursor == 0 && d.mark == 0)
}

@(test)
test_line_edit_session :: proc(t: ^testing.T) {
	test_draw_scope()
	u: UI
	defer delete(u.regions)
	w := platform.Window{focused = true, scale = 1}
	d := new(Line_Edit, context.temp_allocator)
	d.buffer = make([]byte, 32, context.temp_allocator)
	Step :: enum { Show, Edit, Commit, Escape, Blur }
	inputs := [Step][]platform.Event{
		.Show = nil,
		.Edit = {press(.Tab), press(.Enter), {kind = .Text, codepoint = 'Ω'}},
		.Commit = {press(.Tab), press(.Tab), {kind = .Text, codepoint = 'B'}, press(.Enter), press(.Tab)},
		.Escape = {press(.Tab), press(.Enter), press(.End), {kind = .Text, codepoint = ' '}, press(.Escape)},
		.Blur = {press(.Enter), press(.Tab)},
	}
	for input, step in inputs {
		w.events = events(..input)
		begin_frame(&u, {300, 100}, &w)
		s := line_edit("field", d, "old")
		button("###other")
		end_frame()
		switch step {
		case .Show:
		case .Edit:
			testing.expect(t, s.changed && d.editing && s.value == "Ω")
			preview: UI
			defer delete(preview.regions)
			start_frame(&preview, {300, 100}, {}, 0, preview = true)
			shown := line_edit("field", d, "old")
			end_frame()
			testing.expect(t, !shown.changed && shown.value == "old" && d.editing && d.cursor == 2)
		case .Commit: testing.expect(t, s.committed && !s.focused && !s.cancelled && s.value == "B")
		case .Escape, .Blur: testing.expect(t, s.cancelled && !s.changed && !d.editing && s.value == "old")
		}
	}
}
