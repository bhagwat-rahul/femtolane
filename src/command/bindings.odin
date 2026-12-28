package command

import "../platform"
import "../profile"

Chord :: struct { key: platform.Button, mods: platform.Modifiers }
Keymap :: [platform.Button][1 << len(platform.Modifier)]Maybe(ID)

DEFAULT_BINDINGS :: [?]struct { key: platform.Button, mods: platform.Modifiers, id: ID }{
	{.Enter, {}, .Accept}, {.Space, {}, .Activate}, {.Escape, {}, .Cancel},
	{.Tab, {}, .FocusNext}, {.Tab, {.Shift}, .FocusPrevious},
	{.Left, {}, .Left}, {.Right, {}, .Right}, {.Up, {}, .Up}, {.Down, {}, .Down},
	{.PageUp, {}, .PageUp}, {.PageDown, {}, .PageDown},
	{.Home, {}, .LineStart}, {.End, {}, .LineEnd},
	{.Home, {.Ctrl}, .Start}, {.End, {.Ctrl}, .End},
	{.Left, {.Command}, .Start}, {.Right, {.Command}, .End},
	{.Backspace, {}, .DeleteLeft}, {.Delete, {}, .DeleteRight},
	{.Backspace, {.Command}, .DeleteToStart}, {.Delete, {.Command}, .DeleteToEnd},
	{.Left, {.Ctrl}, .WordLeft}, {.Right, {.Ctrl}, .WordRight},
	{.Left, {.Alt}, .WordLeft}, {.Right, {.Alt}, .WordRight},
	{.Backspace, {.Ctrl}, .DeleteWordLeft}, {.Delete, {.Ctrl}, .DeleteWordRight},
	{.Backspace, {.Alt}, .DeleteWordLeft}, {.Delete, {.Alt}, .DeleteWordRight},
	{.A, {.Ctrl}, .SelectAll}, {.C, {.Ctrl}, .Copy}, {.X, {.Ctrl}, .Cut}, {.V, {.Ctrl}, .Paste},
	{.A, {.Command}, .SelectAll}, {.C, {.Command}, .Copy}, {.X, {.Command}, .Cut}, {.V, {.Command}, .Paste},
	{.Insert, {.Ctrl}, .Copy}, {.Insert, {.Shift}, .Paste}, {.Delete, {.Shift}, .Cut},
	{.Equal, {.Alt}, .ScaleUp}, {.Minus, {.Alt}, .ScaleDown}, {.Zero, {.Alt}, .ResetScale},
	{.Equal, {.Command}, .ScaleUp}, {.Minus, {.Command}, .ScaleDown}, {.Zero, {.Command}, .ResetScale},
	// Dock commands use Control even on macOS. Command+W belongs to AppKit.
	{.P, {.Ctrl}, .SplitRight}, {.Minus, {.Ctrl}, .SplitDown}, {.P, {.Ctrl, .Alt, .Shift}, .ClosePanel},
	{.T, {.Ctrl}, .ViewMenu}, {.T, {.Ctrl, .Alt}, .TabMenu}, {.W, {.Ctrl}, .CloseTab},
	{.Left, {.Ctrl, .Alt}, .PanelLeft}, {.Right, {.Ctrl, .Alt}, .PanelRight},
	{.Up, {.Ctrl, .Alt}, .PanelUp}, {.Down, {.Ctrl, .Alt}, .PanelDown},
	{.Up, {.Ctrl, .Alt, .Shift}, .BarTop}, {.Down, {.Ctrl, .Alt, .Shift}, .BarBottom},
	{.Comma, {.Ctrl}, .NextPanel}, {.Comma, {.Ctrl, .Shift}, .PreviousPanel},
	{.Two, {.Ctrl}, .RotatePanels}, {.Tab, {.Ctrl}, .NextTab}, {.Tab, {.Ctrl, .Shift}, .PreviousTab},
	{.PageUp, {.Ctrl}, .PreviousTab}, {.PageDown, {.Ctrl}, .NextTab},
	{.PageUp, {.Ctrl, .Shift}, .MoveTabLeft}, {.PageDown, {.Ctrl, .Shift}, .MoveTabRight},
}

default_keys := make_default_keys()

@(private)
make_default_keys :: proc "contextless" () -> (keys: Keymap) {
	for b in DEFAULT_BINDINGS { keys[b.key][transmute(u8)b.mods] = b.id }
	keys[.F1][0] = .OpenPalette
	when ODIN_OS == .Darwin {
		keys[.P][transmute(u8)platform.Modifiers{.Command, .Shift}] = .OpenPalette
	} else {
		keys[.K][transmute(u8)platform.Modifiers{.Ctrl, .Shift}] = .OpenPalette
	}
	when profile.ENABLED {
		keys[.P][transmute(u8)platform.Modifiers{.Ctrl, .Shift}] = .ToggleCapture
		dev_mods := platform.Modifiers{.Command, .Shift} when ODIN_OS == .Darwin else platform.Modifiers{.Ctrl, .Shift, .Alt}
		keys[.D][transmute(u8)dev_mods] = .ToggleDevMenu
	}
	return
}
