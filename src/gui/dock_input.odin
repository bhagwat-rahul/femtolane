#+private
package gui

import "core:slice"
import "core:time"
import "../command"

TabAction :: enum { Duplicate, Close, MoveBar, Zoom, ClosePanel }
tab_actions := [TabAction]struct { label: string, command: Command_ID }{
	.Duplicate = {label = "Duplicate tab"}, .Close = {command = .CloseTab},
	.MoveBar = {label = "Move tab bar"}, .Zoom = {label = "Toggle zoom"},
	.ClosePanel = {command = .ClosePanel},
}

DOCK_MENU :: Key(0x646f636b)

open_dock_menu :: proc(d: ^Dock, target: u64, offset: Vec = {}, keyboard := false) {
	d.menu_target = target
	open_context_menu(DOCK_MENU, offset = offset, keyboard = keyboard)
}

// Build before routing so a later event in the same pump can already hit a button.
build_dock_menu :: proc(d: ^Dock) {
	p := d.focus
	pos := Vec{p.plus_x, p.bar.w}
	tab_menu := d.menu_target != p.id
	if tab_menu {
		found := false
		for tab in p.tabs {
			if d.menu_target != tab.id { continue }
			pos.x = tab.strip.x
			found = true
			break
		}
		if !found { close_context_menu(); return }
	} else if len(d.names) == 0 { close_context_menu(); return }
	m := &frame.ui.menu
	if m.mouse != frame.mouse {
		m.mouse, m.keyboard = frame.mouse, false
		frame.ui.menu_ui.focus = 0
	}
	context_menu(DOCK_MENU, em(10).value, pos)
	// This popup has its own input scope and contains only these rows.
	if tab_menu {
		for item, i in slice.enumerated_array(&tab_actions) {
			key := Key(i + 1)
			if id := item.command; id != .None {
				add_menu_item(key, command.info[id].label, shortcut_text(id))
			} else { add(control_box(key, item.label, 0)) }
		}
	} else {
		for name, i in d.names { add(control_box(Key(i + 1), name, 0)) }
	}
}

toggle_zoom :: proc(d: ^Dock) {
	d.zoom = nil if d.zoom != nil else d.focus
}

refresh_dock :: proc(d: ^Dock) {
	layout_dock(d, frame.dock_bounds)
	if context_menu_is_open(DOCK_MENU) { build_dock_menu(d) }
	else { route({action = {kind = .Blur}}) }
}

choose_dock_item :: proc(target: Key) {
	i := int(target) - 1
	d := frame.dock
	close_context_menu()
	defer refresh_dock(d)
	p := d.focus
	if d.menu_target == p.id {
		add_tab(d, p, {kind = i}, len(p.tabs))
		return
	}
	j := 0
	for j < len(p.tabs) && p.tabs[j].id != d.menu_target { j += 1 }
	if j == len(p.tabs) { return }
	switch TabAction(i) {
	case .Duplicate: add_tab(d, p, p.tabs[j], j + 1)
	case .Close: close_tab(d, p, j)
	case .MoveBar: p.bottom = !p.bottom
	case .Zoom: toggle_zoom(d)
	case .ClosePanel: close_panel(d, p)
	}
}

// Input uses the last completed layout; hover uses the newly resolved one.
over_pane :: proc(pt: Vec) -> bool {
	u := frame.ui
	if u.first_pane == 0 { return false }
	for &r in u.regions[u.first_pane-1:] {
		if .Pane in r.flags && inside(r.bounds, pt) { return true }
	}
	return false
}

capture_dock :: proc(d: ^Dock, e: Input) -> enum { Pass, Consumed, Relayout } {
	if e.kind == .Blur || e.kind == .Cancel {
		if e.kind == .Cancel && d.drag == nil { return .Pass }
		if r, ok := d.drag.(Resize_Drag); ok { r.source.share, r.neighbour.share = r.shares.x, r.shares.y }
		d.drag, d.last_grip = nil, nil
		return .Relayout
	}
	if d.drag != nil {
		_, middle := d.drag.(Middle_Drag)
		button := Mouse.MouseMiddle if middle else Mouse.MouseLeft
		if e.kind != .Release || e.key != button { return .Consumed }
		drag_dock(d, e.pos, true)
		return .Relayout
	}
	if (e.kind == .Press || e.kind == .Scroll) && over_pane(e.pos) { return .Pass }
	p := d.focus
	#partial switch e.kind {
	case .Press:
		if press_dock(d, e) { return .Relayout }
		// A content click can only move the focus buttons between tab strips.
		if d.focus != p {
			layout_strip(d, p)
			layout_strip(d, d.focus)
		}
		return .Pass
	case .Scroll:
		for panel in d.visible {
			if len(panel.children) != 0 || !inside(panel.bar, e.pos) { continue }
			panel.scroll += (e.delta.x - e.delta.y) * 40
			layout_strip(d, panel)
			return .Consumed
		}
		return .Pass
	case .Split: split_panel(d, p, .X if e.step.x != 0 else .Y, true)
	case .ClosePanel: close_panel(d, p)
	case .TabMenu, .ViewMenu:
		key := p.tabs[p.active].id if e.kind == .TabMenu && len(p.tabs) > 0 else p.id
		open_dock_menu(d, key, keyboard = true)
	case .CloseTab:
		if len(p.tabs) > 0 { close_tab(d, p, p.active) }
	case .MoveBar: p.bottom = e.step.y > 0
	case .FocusPanel:
		pt := (p.rect.xy + p.rect.zw) / 2
		if e.step.x < 0 { pt.x = p.rect.x - GRIP - 1 }
		if e.step.x > 0 { pt.x = p.rect.z + GRIP + 1 }
		if e.step.y < 0 { pt.y = p.rect.y - GRIP - 1 }
		if e.step.y > 0 { pt.y = p.rect.w + GRIP + 1 }
		for c in d.visible { if len(c.children) == 0 && inside(c.rect, pt) { d.focus = c; break } }
	case .NextPanel:
		for v, i in d.visible {
			if v != p { continue }
			n := len(d.visible)
			for j in 1..=n {
				c := d.visible[(i + n + j * int(e.step.x)) % n]
				if len(c.children) == 0 { d.focus = c; break }
			}
			break
		}
	case .RotatePanels:
		for g := p.parent; g != nil; g = g.parent {
			if g.axis != .X { continue }
			first := g.children[0]
			ordered_remove(&g.children, 0)
			append(&g.children, first)
			break
		}
	case .CycleTab, .MoveTab:
		n := len(p.tabs)
		if n == 0 { return .Consumed }
		to := (p.active + n + int(e.step.x)) % n
		if e.kind == .MoveTab {
			move_tab(d, p, p.active, {target = p, slot = to + int(to > p.active)})
		} else { p.active = to }
	case: return .Pass
	}
	return .Relayout
}

press_dock :: proc(d: ^Dock, e: Input) -> bool {
	left, pt := e.key == .MouseLeft, e.pos
	for p in d.visible {
		if left && inside(p.grip, pt) {
			q := p.parent.children[child_index(p) + 1]
			now := frame_time()
			if d.last_grip == p && time.tick_diff(d.last_press, now) <= 500 * time.Millisecond {
				p.share = (p.share + q.share) / 2
				q.share = p.share
				d.last_grip = nil
			} else {
				d.last_grip, d.last_press = p, now
				d.drag = Resize_Drag{p, q, {p.share, q.share}, pt}
			}
			return true
		}
		if len(p.children) > 0 || !inside(p.rect, pt) { continue }
		d.last_grip = nil
		focused := p == d.focus
		d.focus = p
		if !inside(p.bar, pt) {
			if left && len(p.tabs) == 0 && p.parent != nil && inside(empty_button(p), pt) { close_panel(d, p); return true }
			return false
		}
		if pt.x >= strip_end(p, focused) {
			if left { toggle_zoom(d) }
			return true
		}
		for tab, slot in p.tabs {
			if !inside(tab.strip, pt) { continue }
			parts := tab_parts(tab.strip, focused && slot == p.active)
			if e.key == .MouseRight { open_dock_menu(d, tab.id, pt - Vec{tab.strip.x, p.bar.w}) }
			else if left && inside(parts.settings, pt) { open_dock_menu(d, tab.id, {parts.settings.x - tab.strip.x, 0}) }
			else if e.key == .MouseMiddle { d.drag = Middle_Drag{p, slot} }
			else if inside(parts.close, pt) { d.drag = Close_Drag{p, slot, parts.close.xz} }
			else {
				p.active = slot
				d.drag = Tab_Drag{source = p, slot = slot, origin = pt}
			}
			return true
		}
		if left && pt.x >= p.plus_x && pt.x < p.plus_x + TAB_H { open_dock_menu(d, p.id) }
		return true
	}
	return false
}

drag_dock :: proc(d: ^Dock, pt: Vec, release: bool) {
	switch &drag in d.drag {
	case nil: return
	case Resize_Drag:
		p := drag.source
		a := int(p.parent.axis)
		delta := pt[a] - drag.origin[a]
		span := p.parent.rect[a + 2] - p.parent.rect[a] - f32(len(p.parent.children) - 1) * GRIP
		if span > 0 {
			sum := drag.shares.x + drag.shares.y
			minimum := min(sum / 2, 50 / span)
			p.share = clamp(drag.shares.x + delta / span, minimum, sum - minimum)
			drag.neighbour.share = sum - p.share
			if abs(delta) > 3 { d.last_grip = nil }
		}
	case Middle_Drag:
		p := drag.source
		if release && inside(p.bar, pt) && inside(p.tabs[drag.slot].strip, pt) { close_tab(d, p, drag.slot) }
	case Close_Drag:
		p := drag.source
		if release && inside(p.bar, pt) {
			close := tab_parts(p.tabs[drag.slot].strip, false).close
			if inside(close, pt) || pt.x >= drag.bounds.x && pt.x < drag.bounds.y {
				close_tab(d, p, drag.slot)
			}
		}
	case Tab_Drag:
		delta := pt - drag.origin
		if delta.x * delta.x + delta.y * delta.y > 100 { drag.moving = true }
		if release && drag.moving {
			drop, _ := drop_at(d, pt, drag)
			move_tab(d, drag.source, drag.slot, drop)
		}
	}
	if release { d.drag = nil }
}
