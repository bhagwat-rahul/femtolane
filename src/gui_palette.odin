package main

import "core:fmt"
import "core:reflect"
import "command"
import ui "gui"
import "gui/search"
import "profile"

PALETTE :: ui.Key(0x70616c65747465)

Palette :: struct {
	text: [256]byte,
	edit: ui.Line_Edit,
	scroll: ui.Scroll,
	selection: ui.Selection,
}

command_palette :: proc(p: ^Palette, size: ui.Vec) {
	profile.scope(#procedure)
	width := clamp(size.x-24, 0, 600)
	height := clamp(size.y-130, 0, 8*48)
	ui.context_menu(PALETTE, width)
	ui.column(ui.px(width), align = .Start, background = ui.color(.PanelAlt))
	st := ui.style()
	{
		ui.row(ui.fill(), ui.px(34), padding = {12, 0})
		ui.label("Command palette", ui.color(.Accent))
		ui.spacer()
		ui.label("Esc to close", size = 14, tags = {.Weak})
	}
	edit: ui.Edit_Signal
	{
		ui.row(ui.fill(), ui.px(40), padding = {10, 0})
		st.width = ui.fill()
		ui.style_scope(st)
		edit = ui.line_edit("Search", &p.edit, "", query = true)
	}
	if edit.changed { p.scroll, p.selection = {}, {} }
	q := search.prepare(edit.value)
	// Commands with an application description are discoverable. Editing and
	// navigation primitives stay local to the control that owns the keyboard.
	hits: [dynamic; len(command.ID)]command.ID
	for id in command.ID {
		info := &command.info[id]
		if info.hint == "" { continue }
		if q != nil {
			code, _ := reflect.enum_name_from_value(id)
			if !search.matches_any(q, info.label, info.hint, code, info.tags) &&
			   !ui.shortcut_matches(id, q) { continue }
		}
		append(&hits, id)
	}
	chosen := command.ID.None
	if len(hits) == 0 {
		ui.row(ui.fill(), ui.px(height), padding = {12, 0})
		ui.label("No matching commands", tags = {.Weak})
	} else {
		rows := ui.scroll_list("Commands", &p.scroll, {width, height}, len(hits), 48, &p.selection, query = &edit)
		if edit.committed { chosen = hits[p.selection.cursor] }
		for i in rows.first..<rows.end {
			id := hits[i]
			name, hint := command.info[id].label, command.info[id].hint
			shortcut := ui.shortcut_text(id)
			ui.id_scope(u64(id))
			selected := i == p.selection.cursor
			ui.tag_scope({.Selected} if selected else {})
			s := ui.result_row("command", selected)
			if s.clicked { chosen = id }
			{
				ui.column(ui.fill(), align = .Start, gap = 2)
				ui.label(name, ranges = search.ranges(q, name))
				ui.label(hint, size = 14, ranges = search.ranges(q, hint), tags = {.Weak})
			}
			if shortcut != "" && width >= 380 { ui.label(shortcut, size = 14, ranges = search.ranges(q, shortcut), tags = {.Weak}) }
		}
	}
	{
		ui.row(ui.fill(), ui.px(30), padding = {12, 0}, background = ui.color(.Button))
		ui.label("1 result" if len(hits) == 1 else fmt.tprintf("%d results", len(hits)), size = 14, tags = {.Weak})
		ui.spacer()
		if width > 320 { ui.label("↑ ↓  Select    Enter  Run", size = 14, tags = {.Weak}) }
	}
	if chosen != .None {
		ui.close_context_menu()
		ui.queue_command({id = chosen})
	}
}
