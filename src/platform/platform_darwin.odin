package platform

import "base:intrinsics"
import "core:strings"
import NS "vendor:darwin/AppKit"
import CA "vendor:darwin/QuartzCore"

Native :: struct {
	window: ^NS.Window,
}

set_window_layer :: proc(layer: ^CA.Layer) {
	view := state.native.window->contentView()
	view->setLayer(layer)
	if layer != nil { view->setWantsLayer(true) }
}

clipboard_write :: proc(value: string) -> bool {
	NS.scoped_autoreleasepool()
	p := NS.Pasteboard.generalPasteboard()
	p->clearContents()
	return p->setString(NS.String.stringWithUTF8String(strings.clone_to_cstring(value, context.temp_allocator)), NS.PasteboardTypeString)
}

clipboard_read :: proc() -> string {
	NS.scoped_autoreleasepool()
	s := NS.Pasteboard.generalPasteboard()->stringForType(NS.PasteboardTypeString)
	if s == nil { return "" }
	return strings.clone(string(s->UTF8String()), context.temp_allocator)
}

@(private)
native_open :: proc(w: ^Window, title: cstring) -> string {
	NS.scoped_autoreleasepool()
	app := NS.Application.sharedApplication()
	@static delegate: ^NS.WindowDelegate
	if delegate == nil {
		app->setActivationPolicy(.Regular)
		app->finishLaunching()
		delegate = NS.window_delegate_register_and_alloc({
			windowWillClose = proc(_: ^NS.Notification) { state.should_close = true },
			windowDidResize = proc(_: ^NS.Notification) {
				if state.on_resize == nil { return }
				update_geometry(&state)
				redraw_resize(&state)
			},
			windowDidEndLiveResize = proc(_: ^NS.Notification) {
				// AppKit consumes the mouse-up when it takes over a drag.
				if state.on_resize != nil { button(&state, .MouseLeft, false) }
			},
			windowDidResignKey = proc(_: ^NS.Notification) { focus(&state, false) },
			windowDidBecomeKey = proc(_: ^NS.Notification) { focus(&state, true) },
		}, "FemtolaneWindowDelegate", context)
		if delegate == nil { return "could not register AppKit window delegate" }

		menu := NS.Menu.alloc()->init()
		defer menu->release()
		items := NS.Menu.alloc()->init()
		defer items->release()
		menu->addItemWithTitle(NS.AT(""), nil, NS.AT(""))->setSubmenu(items)
		// Both shortcuts go through the same shutdown path as the close button.
		close_action := intrinsics.objc_find_selector("performClose:")
		items->addItemWithTitle(NS.AT("Close Window"), close_action, NS.AT("w"))
		items->addItemWithTitle(NS.AT("Quit femtolane"), close_action, NS.AT("q"))
		app->setMainMenu(menu)
	}
	size := NS.Size{NS.Float(w.pixels.x), NS.Float(w.pixels.y)}
	h := NS.Window.alloc()->initWithContentRect({{}, size}, {.Titled, .Closable, .Resizable, .Miniaturizable}, .Buffered, false)
	if h == nil { return "could not create AppKit window" }
	w.native.window = h
	h->setReleasedWhenClosed(false)
	h->setDelegate(delegate)
	h->setTitle(NS.String.stringWithUTF8String(title))
	h->setAcceptsMouseMovedEvents(true)
	h->center()
	h->makeKeyAndOrderFront(nil)
	app->activateIgnoringOtherApps(true)
	update_geometry(w)
	return ""
}

@(private)
native_close :: proc(w: ^Window) {
	NS.scoped_autoreleasepool()
	h := w.native.window
	h->setDelegate(nil)
	if !w.should_close { h->close() }
	h->release()
}

@(private)
update_geometry :: proc(w: ^Window) {
	h := w.native.window
	view := h->contentView()
	size := view->convertRectToBacking(view->bounds()).size
	w.pixels = {i32(size.width), i32(size.height)}
	w.scale = f32(h->backingScaleFactor())
	w.minimized = h->isMiniaturized()
	p := h->mouseLocationOutsideOfEventStream()
	w.mouse = {f32(p.x) * w.scale, f32(size.height) - f32(p.y) * w.scale}
}

set_cursor :: proc(cursor: Cursor) {
	if !state.focused { return }
	NS.scoped_autoreleasepool()
	switch cursor {
	case .Arrow:    NS.Cursor.arrowCursor()->set()
	case .Hand:     NS.Cursor.pointingHandCursor()->set()
	case .Text:     NS.Cursor.IBeamCursor()->set()
	case .Resize_X: NS.Cursor.resizeLeftRightCursor()->set()
	case .Resize_Y: NS.Cursor.resizeUpDownCursor()->set()
	case .Move:     NS.Cursor.closedHandCursor()->set()
	case .Disabled: NS.Cursor.operationNotAllowedCursor()->set()
	}
}

@(private)
native_pump :: proc(w: ^Window, timeout: i32) {
	NS.scoped_autoreleasepool()
	app := NS.Application.sharedApplication()
	deadline := NS.Date.distantFuture() if timeout < 0 else nil
	if timeout > 0 { deadline = NS.Date.dateWithTimeIntervalSinceNow(NS.TimeInterval(timeout) / 1000) }
	for !w.should_close {
		e := app->nextEventMatchingMask(NS.EventMaskAny, deadline, NS.DefaultRunLoopMode, true)
		if e == nil { break }
		deadline = nil
		if e->window() == w.native.window {
			kind := e->type()
			flags := e->modifierFlags()
			w.mods = {}
			if .Shift in flags { w.mods += {.Shift} }
			if .Control in flags { w.mods += {.Ctrl} }
			if .Option in flags { w.mods += {.Alt} }
			if .Command in flags { w.mods += {.Command} }
			#partial switch kind {
			case .LeftMouseDown, .LeftMouseUp, .RightMouseDown, .RightMouseUp, .OtherMouseDown, .OtherMouseUp:
				p := e->locationInWindow()
				down := kind == .LeftMouseDown || kind == .RightMouseDown || kind == .OtherMouseDown
				size := w.native.window->contentView()->bounds().size
				// Leave the outer point to native sizing, even over a scrollbar.
				if !down || (p.x > 1 && p.x < size.width - 1 && p.y > 1 && p.y < size.height) {
					w.mouse = [2]f32{f32(p.x), f32(size.height - p.y)} * w.scale
					switch e->buttonNumber() {
					case 0: button(w, .MouseLeft, down)
					case 1: button(w, .MouseRight, down)
					case 2: button(w, .MouseMiddle, down)
					}
				}
			case .ScrollWheel:
				p := e->locationInWindow()
				height := w.native.window->contentView()->bounds().size.height
				w.mouse = [2]f32{f32(p.x), f32(height - p.y)} * w.scale
				unit: f32 = 10 if e->hasPreciseScrollingDeltas() else 1
				scroll(w, [2]f32{-f32(e->scrollingDeltaX()), f32(e->scrollingDeltaY())} / unit)
			case .KeyDown, .KeyUp:
				down := kind == .KeyDown
				@static keys := #partial #sparse[NS.kVK]Button{
					.ANSI_A = .A, .ANSI_B = .B, .ANSI_C = .C, .ANSI_D = .D,
					.ANSI_E = .E, .ANSI_F = .F, .ANSI_G = .G, .ANSI_H = .H,
					.ANSI_I = .I, .ANSI_J = .J, .ANSI_K = .K, .ANSI_L = .L,
					.ANSI_M = .M, .ANSI_N = .N, .ANSI_O = .O, .ANSI_P = .P,
					.ANSI_Q = .Q, .ANSI_R = .R, .ANSI_S = .S, .ANSI_T = .T,
					.ANSI_U = .U, .ANSI_V = .V, .ANSI_W = .W, .ANSI_X = .X,
					.ANSI_Y = .Y, .ANSI_Z = .Z,
					.Delete = .Backspace, .ForwardDelete = .Delete, .Help = .Insert,
					.ANSI_Minus = .Minus, .ANSI_Equal = .Equal, .ANSI_Comma = .Comma,
					.ANSI_0 = .Zero, .ANSI_1 = .One, .ANSI_2 = .Two, .ANSI_3 = .Three,
					.ANSI_4 = .Four, .ANSI_5 = .Five, .ANSI_6 = .Six, .ANSI_7 = .Seven,
					.ANSI_8 = .Eight, .ANSI_9 = .Nine,
					.F1 = .F1, .F2 = .F2, .F3 = .F3, .F4 = .F4,
					.F5 = .F5, .F6 = .F6, .F7 = .F7, .F8 = .F8,
					.F9 = .F9, .F10 = .F10, .F11 = .F11, .F12 = .F12,
					.PageUp = .PageUp, .PageDown = .PageDown, .Home = .Home, .End = .End,
					.Escape = .Escape, .Return = .Enter, .ANSI_KeypadEnter = .Enter,
					.Space = .Space, .Tab = .Tab,
					.LeftArrow = .Left, .RightArrow = .Right, .UpArrow = .Up, .DownArrow = .Down,
				}
				if code := NS.kVK(e->keyCode()); code >= min(NS.kVK) && code <= max(NS.kVK) {
					// Unmapped entries are zero (.MouseLeft), never a keyboard binding.
					if key := keys[code]; key != .MouseLeft { button(w, key, down) }
				}
				// Unhandled key-down events would trigger AppKit's alert sound.
				if down && .Command not_in w.mods {
					if chars := e->characters(); chars != nil && .Ctrl not_in w.mods {
						for c in string(chars->UTF8String()) {
							if c < 0xf700 || c > 0xf8ff { text(w, c) }
						}
					}
					continue
				}
			}
		}
		app->sendEvent(e)
	}
	app->updateWindows()
	if !w.should_close { update_geometry(w) }
}
