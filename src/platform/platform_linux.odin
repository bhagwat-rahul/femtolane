package platform

import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "vendor:x11/xlib"

Native :: struct {
	display: ^xlib.Display,
	window: xlib.Window,
	visual_id: xlib.VisualID,
	protocols, delete_window: xlib.Atom,
	clipboard, targets, utf8: xlib.Atom,
	selection: [dynamic]byte,
	owns_selection: bool,
	requestor: xlib.Window,
	paste_cookie: u64,
	paste_deadline: time.Tick,
	cursors: [Cursor]xlib.Cursor,
	cursor: Cursor,
}

clipboard_write :: proc(value: string) -> bool {
	n := &state.native
	// Single XChangeProperty request; don't cut if we cannot serve the data.
	if len(value) > 256*1024 - 32 { return false }
	xlib.SetSelectionOwner(n.display, n.clipboard, n.window, 0)
	n.owns_selection = xlib.GetSelectionOwner(n.display, n.clipboard) == n.window
	if !n.owns_selection { return false }
	clear(&n.selection)
	append(&n.selection, value)
	return true
}

@(private)
serve_selection :: proc(n: ^Native, r: xlib.XSelectionRequestEvent) {
	e: xlib.XEvent
	e.xselection = {type = .SelectionNotify, display = n.display, requestor = r.requestor,
	                selection = r.selection, target = r.target, time = r.time}
	property := r.property if r.property != 0 else r.target
	if r.selection == n.clipboard {
		switch r.target {
		case n.targets:
			types := [?]xlib.Atom{n.targets, n.utf8}
			xlib.ChangeProperty(n.display, r.requestor, property, xlib.XA_ATOM, 32, 0, &types[0], len(types))
			e.xselection.property = property
		case n.utf8:
			xlib.ChangeProperty(n.display, r.requestor, property, n.utf8, 8, 0, raw_data(n.selection), i32(len(n.selection)))
			e.xselection.property = property
		}
	}
	xlib.SendEvent(n.display, r.requestor, false, {}, &e)
	xlib.Flush(n.display)
}

clipboard_read :: proc() -> string { return strings.clone(string(state.native.selection[:]), context.temp_allocator) }

poll_paste :: proc() -> (cookie: u64, waiting: bool) {
	n := &state.native
	if n.paste_cookie == 0 { return 0, false }
	if n.requestor != 0 { return 0, true }
	if len(n.selection) != 0 { cookie = n.paste_cookie }
	n.paste_cookie = 0
	return
}

defer_paste :: proc(cookie: u64) -> bool {
	n := &state.native
	if n.owns_selection { return false }
	assert(n.paste_cookie == 0 && cookie != 0)
	n.paste_cookie = cookie
	// A unique requestor keeps late replies from satisfying a subsequent paste.
	n.requestor = xlib.CreateSimpleWindow(n.display, n.window, 0, 0, 1, 1, 0, 0, 0)
	n.paste_deadline = time.tick_add(time.tick_now(), 100*time.Millisecond)
	xlib.ConvertSelection(n.display, n.clipboard, n.utf8, n.clipboard, n.requestor, 0)
	xlib.Flush(n.display)
	return true
}

@(private)
finish_selection :: proc(n: ^Native, property: xlib.Atom = 0) {
	requestor := n.requestor
	n.requestor = 0
	defer xlib.DestroyWindow(n.display, requestor)
	clear(&n.selection)
	if property != n.clipboard { return }
	kind: xlib.Atom
	format: i32
	count, left: uint
	data: [^]byte
	xlib.GetWindowProperty(n.display, requestor, property, 0, 65536, true, n.utf8, &kind, &format, &count, &left, &data)
	defer if data != nil { xlib.Free(data) }
	if kind == n.utf8 && format == 8 && left == 0 { append(&n.selection, ..data[:count]) }
}

@(private)
native_open :: proc(w: ^Window, title: cstring) -> string {
	d := xlib.OpenDisplay(nil)
	if d == nil { return "could not open DISPLAY (requires X11 or XWayland)" }
	if resources := xlib.ResourceManagerString(d); resources != nil {
		text := string(resources)
		for line in strings.split_lines_iterator(&text) {
			i := strings.index_byte(line, ':')
			if i < 0 || strings.trim_space(line[:i]) != "Xft.dpi" { continue }
			if dpi, ok := strconv.parse_f32(strings.trim_space(line[i+1:])); ok && dpi >= 48 && dpi <= 768 {
				w.scale = dpi / 96
				for &axis in w.pixels { axis = i32(f32(axis) * w.scale) }
			}
			break
		}
	}
	h := xlib.CreateSimpleWindow(d, xlib.DefaultRootWindow(d), 0, 0, u32(w.pixels.x), u32(w.pixels.y), 0, 0, 0xffffff)
	w.native = {
		display = d, window = h,
		visual_id = xlib.DefaultVisual(d, xlib.DefaultScreen(d)).visualid,
		protocols = xlib.InternAtom(d, "WM_PROTOCOLS", false),
		delete_window = xlib.InternAtom(d, "WM_DELETE_WINDOW", false),
		clipboard = xlib.InternAtom(d, "CLIPBOARD", false),
		targets = xlib.InternAtom(d, "TARGETS", false),
		utf8 = xlib.InternAtom(d, "UTF8_STRING", false),
	}
	if !xlib.SetWMProtocols(d, h, &w.native.delete_window, 1) {
		xlib.CloseDisplay(d)
		return "could not register X11 close protocol"
	}
	// The window outlives the GUI arena installed after open.
	w.native.selection = make([dynamic]byte, 0, 64)
	xlib.StoreName(d, h, title)
	xlib.ChangeProperty(d, h, xlib.InternAtom(d, "_NET_WM_NAME", false), w.native.utf8,
		8, 0, rawptr(title), i32(len(title)))
	supported: b32
	xlib.XkbSetDetectableAutoRepeat(d, true, &supported)
	xlib.SelectInput(d, h, {.Exposure, .StructureNotify, .FocusChange, .KeyPress, .KeyRelease,
		.PointerMotion, .EnterWindow, .LeaveWindow, .ButtonPress, .ButtonRelease})
	xlib.MapWindow(d, h)
	xlib.Flush(d)
	return ""
}

@(private)
native_close :: proc(w: ^Window) {
	delete(w.native.selection)
	// The display connection owns the window and destroys it on disconnect.
	xlib.CloseDisplay(w.native.display)
}

@(private)
modifiers :: proc(mask: xlib.InputMask) -> (mods: Modifiers) {
	if .ShiftMask in mask { mods += {.Shift} }
	if .ControlMask in mask { mods += {.Ctrl} }
	if .Mod1Mask in mask { mods += {.Alt} }
	return
}

set_cursor :: proc(cursor: Cursor) {
	n := &state.native
	if cursor == n.cursor { return }
	shapes := [Cursor]xlib.CursorShape{
		.Arrow = .XC_left_ptr, .Hand = .XC_hand2, .Text = .XC_xterm,
		.Resize_X = .XC_sb_h_double_arrow, .Resize_Y = .XC_sb_v_double_arrow,
		.Move = .XC_fleur, .Disabled = .XC_X_cursor,
	}
	// The display owns these resources until XCloseDisplay.
	if n.cursors[cursor] == 0 { n.cursors[cursor] = xlib.CreateFontCursor(n.display, shapes[cursor]) }
	xlib.DefineCursor(n.display, n.window, n.cursors[cursor])
	xlib.Flush(n.display)
	n.cursor = cursor
}

@(private)
native_pump :: proc(w: ^Window, timeout: i32) {
	n := &w.native
	d := n.display
	wait := timeout
	if n.requestor != 0 {
		remaining := wait_ms(time.tick_now(), n.paste_deadline)
		if wait < 0 || remaining < wait { wait = remaining }
	}
	// Xlib may already have drained the socket into its own queue.
	if wait != 0 && xlib.Pending(d) == 0 {
		fds := [?]linux.Poll_Fd{{fd = linux.Fd(xlib.ConnectionNumber(d)), events = {.IN}}}
		linux.poll(fds[:], wait)
	}
	for xlib.Pending(d) > 0 {
		e: xlib.XEvent
		xlib.NextEvent(d, &e)
		#partial switch e.type {
		case .SelectionRequest: serve_selection(n, e.xselectionrequest)
		case .SelectionClear:
			if e.xselectionclear.selection == n.clipboard { n.owns_selection = false }
		case .SelectionNotify:
			s := e.xselection
			if n.requestor != 0 && s.requestor == n.requestor && s.selection == n.clipboard && s.target == n.utf8 {
				finish_selection(n, s.property)
			}
		case .ClientMessage:
			if e.xclient.message_type == w.native.protocols && e.xclient.format == 32 &&
			   xlib.Atom(e.xclient.data.l[0]) == w.native.delete_window {
				w.should_close = true
			}
		case .DestroyNotify: w.should_close = true
		case .ConfigureNotify: w.pixels = {e.xconfigure.width, e.xconfigure.height}
		case .MapNotify: w.minimized = false
		case .UnmapNotify: w.minimized = true
		case .FocusIn: focus(w, true)
		case .FocusOut:
			if n.requestor != 0 { finish_selection(n) }
			n.paste_cookie = 0
			focus(w, false)
		case .MotionNotify: w.mouse = {f32(e.xmotion.x), f32(e.xmotion.y)}
		case .EnterNotify, .LeaveNotify: w.mouse = {f32(e.xcrossing.x), f32(e.xcrossing.y)}
		case .ButtonPress, .ButtonRelease:
			w.mouse = {f32(e.xbutton.x), f32(e.xbutton.y)}
			down := e.type == .ButtonPress
			w.mods = modifiers(e.xbutton.state)
			switch i32(e.xbutton.button) {
			case 1: button(w, .MouseLeft, down)
			case 2: button(w, .MouseMiddle, down)
			case 3: button(w, .MouseRight, down)
			case 4: if down { scroll(w, {0, 1}) }
			case 5: if down { scroll(w, {0, -1}) }
			case 6: if down { scroll(w, {-1, 0}) }
			case 7: if down { scroll(w, {1, 0}) }
			}
		case .KeyPress, .KeyRelease:
			down := e.type == .KeyPress
			w.mods = modifiers(e.xkey.state)
			key := xlib.LookupKeysym(&e.xkey, 0)
			#partial switch key {
			case .XK_a..=.XK_z: button(w, Button(int(key) - 'a' + int(Button.A)), down)
			case .XK_0..=.XK_9: button(w, Button(int(key) - '0' + int(Button.Zero)), down)
			case .XK_F1..=.XK_F12: button(w, Button(int(key) - int(xlib.KeySym.XK_F1) + int(Button.F1)), down)
			case .XK_BackSpace: button(w, .Backspace, down)
			case .XK_Delete: button(w, .Delete, down)
			case .XK_Insert: button(w, .Insert, down)
			case .XK_minus: button(w, .Minus, down)
			case .XK_equal: button(w, .Equal, down)
			case .XK_comma: button(w, .Comma, down)
			case .XK_Page_Up: button(w, .PageUp, down)
			case .XK_Page_Down: button(w, .PageDown, down)
			case .XK_Home: button(w, .Home, down)
			case .XK_End: button(w, .End, down)
			case .XK_Escape: button(w, .Escape, down)
			case .XK_Return, .XK_KP_Enter: button(w, .Enter, down)
			case .XK_space:  button(w, .Space, down)
			case .XK_Tab:    button(w, .Tab, down)
			case .XK_Left:   button(w, .Left, down)
			case .XK_Right:  button(w, .Right, down)
			case .XK_Up:     button(w, .Up, down)
			case .XK_Down:   button(w, .Down, down)
			}
			if down && .Ctrl not_in w.mods {
				// XLookupString returns Latin-1 bytes or a directly encoded Unicode keysym.
				buf: [32]u8
				sym: xlib.KeySym
				n := xlib.LookupString(&e.xkey, &buf[0], len(buf), &sym, nil)
				if u32(sym) >= 0x01000100 && u32(sym) <= 0x0110ffff {
					text(w, rune(u32(sym) - 0x01000000))
				} else {
					for c in buf[:n] { text(w, rune(c)) }
				}
			}
		}
	}
	if n.requestor != 0 && wait_ms(time.tick_now(), n.paste_deadline) == 0 { finish_selection(n) }
}
