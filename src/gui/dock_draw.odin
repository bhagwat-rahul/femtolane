package gui

import "draw"

@(private)
TAB_ACTION_WIDTH :: 22

@(private)
TabParts :: struct { close, settings: draw.Bounds }

@(private)
tab_parts :: proc(strip: draw.Bounds, settings: bool) -> (parts: TabParts) {
	parts.close = strip
	parts.close.x = strip.z - TAB_ACTION_WIDTH
	if settings { parts.settings = parts.close - draw.Bounds{TAB_ACTION_WIDTH, 0, TAB_ACTION_WIDTH, 0} }
	return
}

@(private)
center_rect :: proc(center, half: Vec) -> draw.Bounds {
	return {center.x-half.x, center.y-half.y, center.x+half.x, center.y+half.y}
}

@(private)
strip_end :: proc(p: ^Panel, focused: bool) -> f32 { return p.bar.z - (TAB_H if focused else 0) }

@(private)
layout_strip :: proc(d: ^Dock, p: ^Panel) {
	width := max(0, strip_end(p, p == d.focus) - p.bar.x)
	x: f32
	for &tab, i in p.tabs {
		w := 18 + TAB_ACTION_WIDTH + d.widths[tab.kind]
		if p == d.focus && i == p.active { w += TAB_ACTION_WIDTH }
		tab.strip = {x,p.bar.y,x+w,p.bar.w}
		if i == p.active && (tab.id != p.shown || width != p.strip_width) {
			p.scroll = min(x, max(p.scroll, x+w-width))
			p.shown = tab.id
		}
		x += w
	}
	p.strip_width = width
	p.scroll = clamp(p.scroll, 0, max(0,x+TAB_H-width))
	p.plus_x = p.bar.x-p.scroll+x
	for &tab in p.tabs { tab.strip.xz += p.bar.x - p.scroll }
}

// Use the same rectangles for hit testing and painting. Boundary sites take priority.
@(private)
drop_at :: proc(d: ^Dock, pt: Vec, drag: Tab_Drag) -> (Drop, []Drop) {
	em := f32(11)
	root := d.visible[0]
	if !inside(root.rect, pt) { return {}, nil }
	sites := make([dynamic]Drop, 0, 16, context.temp_allocator)
	for p in d.visible {
		if len(p.children) == 0 { continue }
		for a in Axis {
			if a != p.axis && p != root { continue }
			half := Vec{3.5,3.5} * em
			half[a] = 2.5*em
			n := len(p.children) if a == p.axis else 1
			for i in 0..=n {
				c := p if a != p.axis else p.children[min(i,n-1)]
				center := (c.rect.xy+c.rect.zw)/2
				center[a] = c.rect[int(a)+2] if i == n else c.rect[a]
				append(&sites, Drop{target = c, split = true, boundary = true, axis = a, after = i == n, rect = center_rect(center, half)})
			}
		}
	}
	for site in sites { if inside(site.rect, pt) { return site, sites[:] } }
	boundary_count := len(sites)
	for p in d.visible {
		if len(p.children) != 0 || !inside(p.rect, pt) { continue }
		center := (p.rect.xy+p.rect.zw)/2
		size := p.rect.zw-p.rect.xy
		dim := clamp(size[p.axis]/4, 3*em, 7*em)
		half := Vec{dim/2, dim/2}
		append(&sites, Drop{target = p, slot = len(p.tabs), rect = center_rect(center, half)})
		for a in Axis {
			if p != root && a == p.parent.axis { continue }
			for side in 0..<2 {
				pos := center
				pos[a] += dim if side == 1 else -dim
				append(&sites, Drop{target = p, split = true, axis = a, after = side == 1, rect = center_rect(pos, half)})
			}
		}
		for site in sites[boundary_count:] { if inside(site.rect, pt) { return site, sites[:] } }
		// RAD's catch-all is the entire pane, not just its tab strip.
		slot := 0
		for t in p.tabs {
			if pt.x < (t.strip.x+t.strip.z)/2 { break }
			slot += 1
		}
		if p == drag.source && (slot == drag.slot || slot == drag.slot+1) { break }
		return {target = p, slot = slot, insert = true}, sites[:]
	}
	return {}, sites[:]
}

@(private)
empty_button :: proc(p: ^Panel) -> draw.Bounds {
	return center_rect((p.content.xy+p.content.zw)/2, {62,16})
}

@(private)
draw_strip :: proc(d: ^Dock, p: ^Panel, pt: Vec, drag: Tab_Drag, drop: Drop) {
	ink, accent, border := color(.Text), color(.Accent), color(.Border)
	draw.push_clip(p.rect)
	defer draw.pop_clip()
	if len(p.tabs) == 0 && p.parent != nil {
		b := empty_button(p)
		draw.rect(b, color(.Button), 5)
		draw.text(b.xy+Vec{18,7}, "Close Panel", 17, ink)
	}
	if p != d.focus { draw.rect(p.content, color(.Inactive)) }
	r := p.bar
	draw.push_clip(r)
	defer draw.pop_clip()
	draw.rect(r, color(.Panel))
	gap: f32
	end_x := strip_end(p, p == d.focus)
	draw.push_clip({r.x,r.y,end_x,r.w})
	if drop.target == p && drop.insert {
		strip := drag.source.tabs[drag.slot].strip
		gap = strip.z - strip.x
		x := p.plus_x if drop.slot == len(p.tabs) else p.tabs[drop.slot].strip.x
		placeholder := draw.Bounds{x+2,r.y+2,x+gap-2,r.w-2}
		draw.rect(placeholder, color(.Selected), 4)
		draw.rect(placeholder, accent, 4, 1)
	}
	for tab, i in p.tabs {
		b := tab.strip
		if i >= drop.slot { b.xz += Vec{gap, gap} }
		if b.z <= r.x { continue }
		if b.x >= end_x { break }
		x := b.x
		if drag.moving && p == drag.source && i == drag.slot {
			draw.rect(b, border, 4, 1)
			continue
		}
		hot := inside(b,pt)
		selected := i == p.active
		if hot || selected { draw.rect(b, color(.Button)) }
		if selected {
			y := r.w-2 if p.bottom else r.y
			draw.rect({x,y,b.z,y+2}, accent if p == d.focus else border)
		}
		parts := tab_parts(b, selected && p == d.focus)
		end := parts.close.x
		draw.icon(.Close, {end+10,r.y+16}, 12, accent if inside(parts.close, pt) else ink)
		if selected && p == d.focus {
			end = parts.settings.x
			draw.icon(.Sliders, {end+11,r.y+16}, 15, accent if inside(parts.settings, pt) else ink)
		}
		draw.push_clip({x,r.y,end,r.w})
		draw.text({x+min(9,(b.z-x)/8),r.y+7}, d.names[tab.kind], 17, accent if selected && p == d.focus else ink)
		draw.pop_clip()
	}
	draw.icon(.Add, {p.plus_x+gap+16,r.y+16}, 14, ink)
	draw.pop_clip()
	if p == d.focus {
		draw.icon(.Restore if d.zoom != nil else .Maximize, {r.z-16,r.y+16}, 14, ink)
	}
}

@(private)
Dock_Paint :: struct {}

@(private)
draw_dock :: proc() {
	d := frame.dock
	pt := frame.mouse if frame.ui.menu.key == 0 else Vec{-1, -1}
	if d.drag == nil && over_pane(pt) { pt = {-1, -1} }
	ink, accent, border := color(.Text), color(.Accent), color(.Border)
	sites: []Drop
	drop: Drop
	drag, _ := d.drag.(Tab_Drag)
	resize, _ := d.drag.(Resize_Drag)
	if drag.moving { drop, sites = drop_at(d, pt, drag) }
	for p in d.visible {
		if len(p.children) == 0 { draw_strip(d, p, pt, drag, drop) }
		resizing := resize.source == p
		hot := inside(p.grip, pt) || resizing
		if resizing || d.drag == nil && frame.ui.active[.MouseLeft] == 0 {
			if hot { frame.ui.cursor = .Resize_X if p.parent.axis == .X else .Resize_Y }
			else if len(p.children) == 0 && inside(p.bar, pt) && (pt.x < p.plus_x + TAB_H || pt.x >= strip_end(p, p == d.focus)) { frame.ui.cursor = .Hand }
		}
		if p.grip != {} { draw.rect(p.grip, accent if hot else border) }
	}
	if drag.moving {
		frame.ui.cursor = .Move
		draw.push_clip(d.visible[0].rect)
		defer draw.pop_clip()
		if drop.target != nil && !drop.insert {
			r := drop.target.rect
			if drop.boundary {
				a := int(drop.axis)
				band := drop.rect[a+2]-drop.rect[a]
				r[a], r[a+2] = drop.rect[a]-band, drop.rect[a+2]+band
			} else if drop.split {
				a := int(drop.axis)
				r[a+2*int(!drop.after)] = (r[a]+r[a+2])/2
			}
			draw.rect(r, color(.Drop), 6)
			draw.rect(r, accent, 6, 2)
		}
		for s in sites {
			r := s.rect + draw.Bounds{7,7,-7,-7}
			hot := s.rect == drop.rect
			draw.rect(r, color(.Selected if hot else .Button), 7)
			draw.rect(r, accent if hot else border, 7, 1)
			r += draw.Bounds{9,9,-9,-9}
			draw.rect(r, ink, 3, 1)
			if s.split {
				a := int(s.axis)
				r[a+2*int(!s.after)] = (r[a]+r[a+2])/2
			}
			draw.rect(r+draw.Bounds{3,3,-3,-3}, accent if hot else ink, 2)
		}
	}
}

@(private)
build_pane :: proc(app: ^$T, build: proc(^T, Dock_Tab, Vec), tab: Dock_Tab, bounds: draw.Bounds) {
	tag_scope({.Panel})
	pane(bounds, color(.Panel))
	id_scope(tab.id)
	build(app, tab, bounds.zw-bounds.xy)
}

// Build each active tab inside its own ID scope. The drag preview never receives input.
end_dock_frame :: proc(app: ^$T, build: proc(^T, Dock_Tab, Vec), overlay: proc(^T, Vec) = nil) {
	d := frame.dock
	size, pt := frame.boxes[0].bounds.zw, frame.mouse
	for p in d.visible {
		if len(p.tabs) == 0 || p.content.y >= p.content.w { continue }
		build_pane(app, build, p.tabs[p.active], p.content)
	}
	// Chrome follows the panes in paint order, below any open menu.
	append(&frame.boxes, Box{tags = frame.tags, overrides = frame.overrides, fixed_root = true, bounds = frame.boxes[0].bounds, paint = Dock_Paint{}})
	if overlay != nil { overlay(app, size) }
	theme, tags, overrides := frame.theme, frame.tags, frame.overrides
	end_frame()
	drag, ok := d.drag.(Tab_Drag)
	if !ok || !drag.moving { return }
	tab := drag.source.tabs[drag.slot]
	extent := Vec{min(300, size.x), min(400, size.y)}
	if extent.x <= 2 || extent.y <= TAB_H + 1 { return }
	pos := pt + Vec{46, 12}
	if pos.x + extent.x > size.x { pos.x = pt.x - extent.x - 46 }
	pos.x = clamp(pos.x, 0, size.x - extent.x)
	pos.y = clamp(pos.y, 0, size.y - extent.y)
	r := draw.Bounds{pos.x, pos.y, pos.x + extent.x, pos.y + extent.y}
	preview: UI
	start_frame(&preview, size, {}, 0, preview = true, theme = theme)
	frame.tags, frame.overrides = tags, overrides
	draw.rect(r, color(.Button), 5)
	draw.text(pos + Vec{9, 7}, d.names[tab.kind], DEFAULT_FONT_SIZE, color(.Text))
	border := color(.Border)
	build_pane(app, build, tab, r+draw.Bounds{1,TAB_H,-1,-1})
	end_frame()
	draw.rect(r, border, 5, 1)
}
