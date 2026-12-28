package gui

import "../platform"

begin_frame :: proc(ui: ^UI, size: Vec, w: ^platform.Window, theme: ^Theme = nil) {
	start_frame(ui, size, w.mouse / (w.scale * ui_scale(ui)), len(w.events), theme = theme)
	frame.redrawing = w.redrawing
	if w.redrawing { return }
	route_events(w)
}

@(private)
route_events :: proc(w: ^platform.Window) {
	u := frame.ui
	u.resume_menu = nil
	events := w.events[:]
	if !w.focused {
		clear(&u.pending)
		events = []platform.Event{{kind = .Blur}}
	} else if len(u.pending) != 0 {
		// Focus can leave and return in one pump. Never replay across that boundary.
		for e, n in events {
			if e.kind == .Blur { clear(&u.pending); events = events[n:]; break }
		}
	}
	if cookie, waiting := platform.poll_paste(); waiting {
		frame.input_wait = .Paste
		append(&u.pending, ..events)
		return
	} else if cookie != 0 {
		dispatch_input({action = {kind = .Paste}, target = Key(cookie)})
	}
	replay := len(u.pending)
	if replay != 0 {
		all := make([]platform.Event, replay+len(events), context.temp_allocator)
		copy(all, u.pending[:])
		copy(all[replay:], events)
		clear(&u.pending)
		events = all
	}
	// All events in this pump refer to the image displayed before any scale commands.
	scale := ui_scale(u)
	dispatch_commands()
	if replay == 0 && u.menu.key != 0 && u.menu.mouse != frame.mouse && !menu_contains(u, frame.mouse) {
		anchor := region_for(u, u.menu.anchor)
		r := hit(u.regions[:], frame.mouse)
		if .Menu_Head in anchor.flags && r.scope == anchor.scope { switch_head(r, false) }
	}
	batch_end := u.pending_batch if replay != 0 else len(events)
	for n := 0; n < len(events); n += 1 {
		e := events[n]
		if e.kind == .Release && e.key > .MouseMiddle { continue }
		// Resume after the popup, command or clipboard operation has taken effect.
		if (u.resume_menu != nil || frame.input_wait != .None) && e.kind != .Blur {
			u.pending_batch = max(0, batch_end - n)
			append(&u.pending, ..events[n:])
			break
		}
		if n >= batch_end { batch_end = replay if n < replay else len(events) }
		i := Input{pos = e.pos / scale, delta = e.delta, codepoint = e.codepoint, mods = e.mods}
		switch e.kind {
		case .Blur:
			u.resume_menu = nil
			frame.blurred = true
			u.wheel_remainder = 0
			i.kind = .Blur
		case .Scroll:
			i.kind = .Scale if e.mods == {.Ctrl} && e.delta.y != 0 else .Scroll
		case .Text: i.kind = .Text
		case .Press, .Release:
			if e.key > .MouseMiddle {
				cmd := command_for(u, {e.key, e.mods})
				if cmd.id == .None { continue }
				// Even an inactive focused editor starts editing on its first text event.
				if (e.key == .Space || e.key >= .Minus) && .Ctrl not_in e.mods && .Command not_in e.mods {
					focus := u
					for focus.menu.key != 0 { focus = focus.menu_ui }
					if .Editable in region_for(focus, focus.focus).flags { continue }
					// A focus shortcut must not type its own character into the new field.
					if n+1 < len(events) && events[n+1].kind == .Text && platform.matches_text(e.key, events[n+1].codepoint) {
						n += 1
					}
				}
				dispatch_command(cmd)
				dispatch_commands()
				continue
			}
			i.key = Mouse(e.key)
			i.kind = .Press if e.kind == .Press else .Release
			if .Shift in e.mods { i.flags += {.KeepMark} }
		}
		dispatch_input(i)
	}
}
