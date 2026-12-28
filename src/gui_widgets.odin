// TODO(rahul): Rewrite COMPLETELY, can keep command_button
package main

import "command"
import ui "gui"

command_button :: proc(id: command.ID, menu := false, compact := false, checked: Maybe(bool) = nil) {
	ui.command_scope()
	style := &command.info[id]
	label := style.label
	s: ui.Signal
	if menu {
		s = ui.menu_item(label, ui.shortcut_text(id), style.icon)
	} else if value, has_value := checked.?; has_value {
		// The command handler owns the value. Only preview the toggle here.
		s = ui.toggle(label, &value)
		if s.clicked && !s.changed { return }
	} else if icon, has_icon := style.icon.?; has_icon {
		s = ui.icon_button(icon, label, compact)
	} else { s = ui.button(label) }
	if s.clicked {
		if menu { ui.close_context_menu() }
		ui.queue_command({id = id})
	} else if style.hint != "" && ui.tooltip_active(s) {
		binding := ui.shortcut_text(id)
		ui.tooltip_scope()
		{
			ui.row(gap = 18)
			ui.label(label, ui.color(.Accent), 17)
			if binding != "" { ui.label(binding) }
		}
		ui.divider()
		ui.label(style.hint)
	}
}

workspace_toolbar :: proc(ws: ^Workspace, width: f32) {
	ui.tag_scope({.Toolbar})
	ui.row(ui.fill(), ui.px(BAR_H), padding = {10, 0}, gap = 6, background = ui.color(.Toolbar))
	if key := ui.menu_button("Panels"); key != 0 {
		ui.context_menu(key, 150)
		for id in view_commands { command_button(id, menu = true) }
	}
	if key := ui.menu_button("Window"); key != 0 {
		ui.context_menu(key, 160)
		command_button(.OpenPalette, menu = true)
		command_button(.ToggleTheme, menu = true)
		if sub := ui.menu_button("UI scale"); sub != 0 {
			ui.context_menu(sub)
			command_button(.ScaleUp, menu = true)
			command_button(.ScaleDown, menu = true)
			command_button(.ResetScale, menu = true)
		}
		ui.divider()
		command_button(.SplitRight, menu = true)
		command_button(.SplitDown, menu = true)
		command_button(.ResetLayout, menu = true)
	}
	ui.divider()
	for id in view_commands { command_button(id, compact = width < 850) }
	ui.spacer()
	command_button(.ToggleGrid, checked = ws.grid)
	if width >= 540 { command_button(.ResetLayout) }
}
