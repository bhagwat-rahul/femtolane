package platform

import "base:runtime"
import "core:unicode/utf16"
import win "core:sys/windows"

Native :: struct {
	hwnd: win.HWND,
	instance: win.HINSTANCE,
	high_surrogate: rune,
	cursor: win.HCURSOR,
}

@(private)
CLASS_NAME :: "FemtolaneWindow"

@(init, private)
init_dpi_awareness :: proc "contextless" () {
	win.SetProcessDpiAwarenessContext(win.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
}

clipboard_write :: proc(value: string) -> bool {
	if !win.OpenClipboard(state.native.hwnd) { return false }
	defer win.CloseClipboard()
	units := win.utf8_to_utf16(value)
	h := win.GlobalAlloc(win.GHND, win.SIZE_T(len(units)+1) * 2)
	if h == nil { return false }
	p := cast([^]u16)win.GlobalLock(win.HGLOBAL(h))
	if p != nil {
		copy(p[:len(units)], units)
		win.GlobalUnlock(win.HGLOBAL(h))
		if win.EmptyClipboard() && win.SetClipboardData(win.CF_UNICODETEXT, win.HANDLE(h)) != nil { return true }
	}
	win.GlobalFree(h)
	return false
}

clipboard_read :: proc() -> string {
	if !win.OpenClipboard(state.native.hwnd) { return "" }
	defer win.CloseClipboard()
	h := win.GetClipboardData(win.CF_UNICODETEXT)
	if h == nil { return "" }
	p := cast([^]u16)win.GlobalLock(win.HGLOBAL(h))
	if p == nil { return "" }
	defer win.GlobalUnlock(win.HGLOBAL(h))
	for c, i in p[:int(win.GlobalSize(rawptr(h))/2)] {
		if c == 0 {
			value, _ := win.utf16_to_utf8(p[:i])
			return value
		}
	}
	return ""
}

@(private)
native_open :: proc(w: ^Window, title: cstring) -> string {
	instance := win.HINSTANCE(win.GetModuleHandleW(nil))
	cls := win.WNDCLASSW {
		lpfnWndProc = window_proc,
		lpszClassName = CLASS_NAME,
		hInstance = instance,
		hCursor = win.LoadCursorA(nil, win.IDC_ARROW),
		hbrBackground = win.GetSysColorBrush(win.COLOR_WINDOW),
	}
	if win.RegisterClassW(&cls) == 0 { return "could not register Win32 window class" }
	dpi := win.GetDpiForSystem()
	w.scale = f32(dpi) / 96
	r := win.RECT{right = i32(f32(w.pixels.x) * w.scale), bottom = i32(f32(w.pixels.y) * w.scale)}
	win.AdjustWindowRectExForDpi(&r, win.WS_OVERLAPPEDWINDOW, false, 0, dpi)
	h := win.CreateWindowW(CLASS_NAME, win.utf8_to_wstring(string(title)), win.WS_OVERLAPPEDWINDOW,
		win.CW_USEDEFAULT, 0, r.right - r.left, r.bottom - r.top, nil, nil, instance, nil)
	if h == nil {
		win.UnregisterClassW(CLASS_NAME, instance)
		return "could not create Win32 window"
	}
	w.native = {hwnd = h, instance = instance}
	w.scale = f32(win.GetDpiForWindow(h)) / 96
	win.ShowWindow(h, win.SW_SHOWDEFAULT)
	return ""
}

@(private)
native_close :: proc(w: ^Window) {
	win.DestroyWindow(w.native.hwnd)
	win.UnregisterClassW(CLASS_NAME, w.native.instance)
}

set_cursor :: proc(cursor: Cursor) {
	ids := [Cursor]cstring{
		.Arrow = win.IDC_ARROW, .Hand = win.IDC_HAND, .Text = win.IDC_IBEAM,
		.Resize_X = win.IDC_SIZEWE, .Resize_Y = win.IDC_SIZENS,
		.Move = win.IDC_SIZEALL, .Disabled = win.IDC_NO,
	}
	w := &state
	w.native.cursor = win.LoadCursorA(nil, ids[cursor])
	if win.GetCapture() == w.native.hwnd || (w.focused && w.mouse.x >= 0 && w.mouse.y >= 0 &&
	   w.mouse.x < f32(w.pixels.x) && w.mouse.y < f32(w.pixels.y)) {
		win.SetCursor(w.native.cursor)
	}
}

@(private)
native_pump :: proc(w: ^Window, timeout: i32) {
	msg: win.MSG
	if timeout != 0 && !win.PeekMessageW(&msg, nil, 0, 0, win.PM_NOREMOVE) && !w.should_close {
		win.MsgWaitForMultipleObjects(0, nil, false, win.INFINITE if timeout < 0 else win.DWORD(timeout), win.QS_ALLINPUT)
	}
	for win.PeekMessageW(&msg, nil, 0, 0, win.PM_REMOVE) {
		if msg.message == win.WM_QUIT { w.should_close = true; break }
		win.TranslateMessage(&msg)
		win.DispatchMessageW(&msg)
	}
	p: win.POINT
	win.GetCursorPos(&p)
	win.ScreenToClient(w.native.hwnd, &p)
	w.mouse = {f32(p.x), f32(p.y)}
}

@(private)
modifiers :: proc() -> (mods: Modifiers) {
	if win.GetKeyState(win.VK_CONTROL) < 0 { mods += {.Ctrl} }
	if win.GetKeyState(win.VK_SHIFT) < 0 { mods += {.Shift} }
	if win.GetKeyState(win.VK_MENU) < 0 { mods += {.Alt} }
	return
}

@(private)
window_proc :: proc "system" (h: win.HWND, msg: win.UINT, wp: win.WPARAM, lp: win.LPARAM) -> win.LRESULT {
	context = runtime.default_context()
	w := &state
	switch msg {
	case win.WM_SETCURSOR:
		if lp & 0xffff == win.HTCLIENT && w.native.cursor != nil {
			win.SetCursor(w.native.cursor)
			return 1
		}
	case win.WM_CLOSE:
		w.should_close = true
		return 0
	case win.WM_SIZE:
		w.minimized = wp == win.SIZE_MINIMIZED
		r: win.RECT
		win.GetClientRect(h, &r)
		w.pixels = {r.right, r.bottom}
		redraw_resize(w)
	case win.WM_DPICHANGED:
		w.scale = f32(wp & 0xffff) / 96
		r := cast(^win.RECT)uintptr(lp)
		win.SetWindowPos(h, nil, r.left, r.top, r.right - r.left, r.bottom - r.top, win.SWP_NOZORDER | win.SWP_NOACTIVATE)
		return 0
	case win.WM_SETFOCUS: focus(w, true)
	case win.WM_KILLFOCUS:
		focus(w, false)
		w.native.high_surrogate = 0
		if win.GetCapture() == h { win.ReleaseCapture() }
	case win.WM_CHAR:
		c := rune(wp)
		if c >= 0xd800 && c <= 0xdbff {
			w.native.high_surrogate = c
			return 0
		}
		if c >= 0xdc00 && c <= 0xdfff { c = utf16.decode_surrogate_pair(w.native.high_surrogate, c) }
		w.native.high_surrogate = 0
		w.mods = modifiers()
		for _ in 0..<int(lp & 0xffff) { text(w, c) }
		return 0
	case win.WM_KEYDOWN, win.WM_KEYUP, win.WM_SYSKEYDOWN, win.WM_SYSKEYUP:
		down := msg == win.WM_KEYDOWN || msg == win.WM_SYSKEYDOWN
		w.mods = modifiers()
		key: Button
		switch wp {
		case 'A'..='Z': key = Button(wp - 'A' + uintptr(Button.A))
		case '0'..='9': key = Button(wp - '0' + uintptr(Button.Zero))
		case win.VK_F1..=win.VK_F12: key = Button(wp - win.VK_F1 + uintptr(Button.F1))
		case win.VK_BACK: key = .Backspace
		case win.VK_DELETE: key = .Delete
		case win.VK_INSERT: key = .Insert
		case win.VK_OEM_MINUS: key = .Minus
		case win.VK_OEM_PLUS: key = .Equal
		case win.VK_OEM_COMMA: key = .Comma
		case win.VK_PRIOR: key = .PageUp
		case win.VK_NEXT: key = .PageDown
		case win.VK_HOME: key = .Home
		case win.VK_END: key = .End
		case win.VK_ESCAPE: key = .Escape
		case win.VK_RETURN: key = .Enter
		case win.VK_SPACE: key = .Space
		case win.VK_TAB: key = .Tab
		case win.VK_LEFT: key = .Left
		case win.VK_RIGHT: key = .Right
		case win.VK_UP: key = .Up
		case win.VK_DOWN: key = .Down
		case: return win.DefWindowProcW(h, msg, wp, lp)
		}
		for _ in 0..<int(lp & 0xffff) { button(w, key, down) }
	case win.WM_MOUSEWHEEL, win.WM_MOUSEHWHEEL:
		p := win.POINT{i32(i16(lp)), i32(i16(lp >> 16))}
		win.ScreenToClient(h, &p)
		w.mouse, w.mods = {f32(p.x), f32(p.y)}, modifiers()
		delta: [2]f32
		delta[int(msg == win.WM_MOUSEWHEEL)] = f32(i16(wp >> 16)) / 120
		scroll(w, delta)
	case win.WM_CAPTURECHANGED:
		button(w, .MouseLeft, false)
		button(w, .MouseRight, false)
		button(w, .MouseMiddle, false)
	case win.WM_LBUTTONDOWN, win.WM_LBUTTONUP, win.WM_RBUTTONDOWN, win.WM_RBUTTONUP, win.WM_MBUTTONDOWN, win.WM_MBUTTONUP:
		w.mouse = {f32(i16(lp)), f32(i16(lp >> 16))}
		w.mods = modifiers()
		switch msg {
		case win.WM_LBUTTONDOWN, win.WM_LBUTTONUP: button(w, .MouseLeft, msg == win.WM_LBUTTONDOWN)
		case win.WM_RBUTTONDOWN, win.WM_RBUTTONUP: button(w, .MouseRight, msg == win.WM_RBUTTONDOWN)
		case win.WM_MBUTTONDOWN, win.WM_MBUTTONUP: button(w, .MouseMiddle, msg == win.WM_MBUTTONDOWN)
		}
		MOUSE_BUTTONS :: Buttons{.MouseLeft, .MouseMiddle, .MouseRight}
		if w.down & MOUSE_BUTTONS != {} {
			win.SetCapture(h)
		} else {
			win.ReleaseCapture()
		}
	}
	return win.DefWindowProcW(h, msg, wp, lp)
}
