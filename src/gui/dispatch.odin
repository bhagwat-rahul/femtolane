package gui

import "../profile"

@(private)
restore_command_scope :: proc(previous: bool) { frame.command_control = previous }

@(deferred_out=restore_command_scope)
command_scope :: proc() -> bool {
	previous := frame.command_control
	frame.command_control = true
	return previous
}

queue_command :: proc(cmd: Command) {
	if !is_interactive() || root_frame().redrawing || cmd.id == .None { return }
	append(&root_frame().ui.commands, cmd)
}

dispatch_commands :: proc() {
	if frame.redrawing { return }
	profile.scope(#procedure)
	u := frame.ui
	i := 0
	for i < len(u.commands) && frame.input_wait == .None {
		dispatch_command(u.commands[i])
		i += 1
	}
	if i != 0 { remove_range(&u.commands, 0, i) }
}

@(private)
dispatch_command :: proc(cmd: Command) {
	u, d := frame.ui, frame.dock
	ops := command_actions[cmd.id]
	if len(ops) == 0 {
		if u.menu.key != 0 || d != nil && d.drag != nil { return }
		if u.on_command != nil && u.on_command(u.app, cmd.id) && d != nil { refresh_dock(d) }
		return
	}
	for op in ops {
		a := op
		if cmd.extend && len(ops) == 1 && a.kind == .Navigate { a.flags += {.KeepMark} }
		dispatch_input({action = a})
	}
}

// Pointer events and command actions share the same capture order. Window
// focus loss must also cancel any interaction underneath the menu.
@(private)
dispatch_input :: proc(i: Input) {
	u := frame.ui
	if u.menu.key != 0 {
		if target := capture_menu(i); target != 0 && context_menu_is_open(DOCK_MENU) && frame.dock != nil {
			choose_dock_item(target)
		}
		if i.kind != .Blur { return }
	}
	if d := frame.dock; d != nil {
		switch capture_dock(d, i) {
		case .Consumed: return
		case .Relayout: refresh_dock(d); return
		case .Pass:
		}
	}
	route(i)
}
