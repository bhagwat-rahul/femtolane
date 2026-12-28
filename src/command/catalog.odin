package command

import "../gui/draw"
import "../profile"

// Enum names are persistent keymap identifiers. Display labels may change.
ID :: enum u8 {
	None, Accept, Activate, Cancel, FocusNext, FocusPrevious,
	Left, Right, Up, Down, PageUp, PageDown, LineStart, LineEnd, Start, End, WordLeft, WordRight,
	DeleteLeft, DeleteRight, DeleteToStart, DeleteToEnd, DeleteWordLeft, DeleteWordRight,
	SelectAll, Copy, Cut, Paste,
	ScaleUp, ScaleDown, ResetScale,
	SplitRight, SplitDown, ClosePanel, ViewMenu, TabMenu, CloseTab,
	PanelLeft, PanelRight, PanelUp, PanelDown, BarTop, BarBottom, NextPanel, PreviousPanel,
	RotatePanels, NextTab, PreviousTab, MoveTabLeft, MoveTabRight,
	ToggleGrid, ResetLayout, ShowLayout, ShowDesign, ShowView, ShowSample,
	ToggleCapture, ToggleDevMenu, OpenPalette, ToggleTheme,
}

Info :: struct {
	label: string,
	hint: string, // Only commands with a hint appear in the palette.
	tags: string,
	icon: Maybe(draw.Icon),
}

@(rodata)
info := [ID]Info{
	.None = {},
	.Accept = {label = "Accept"}, .Activate = {label = "Activate"}, .Cancel = {label = "Cancel"},
	.FocusNext = {label = "Focus next"}, .FocusPrevious = {label = "Focus previous"},
	.Left = {label = "Move left"}, .Right = {label = "Move right"},
	.Up = {label = "Move up"}, .Down = {label = "Move down"},
	.PageUp = {label = "Page up"}, .PageDown = {label = "Page down"},
	.LineStart = {label = "Line start"}, .LineEnd = {label = "Line end"},
	.Start = {label = "Go to start"}, .End = {label = "Go to end"},
	.WordLeft = {label = "Previous word"}, .WordRight = {label = "Next word"},
	.DeleteLeft = {label = "Backspace"}, .DeleteRight = {label = "Delete"},
	.DeleteToStart = {label = "Delete to start"}, .DeleteToEnd = {label = "Delete to end"},
	.DeleteWordLeft = {label = "Delete previous word"}, .DeleteWordRight = {label = "Delete next word"},
	.SelectAll = {label = "Select all"}, .Copy = {label = "Copy"},
	.Cut = {label = "Cut"}, .Paste = {label = "Paste"},
	.ScaleUp = {label = "Increase UI scale", hint = "Zoom in on the interface"},
	.ScaleDown = {label = "Decrease UI scale", hint = "Zoom out of the interface"},
	.ResetScale = {label = "Reset UI scale", hint = "Restore the interface to 100%"},
	.SplitRight = {"Split right", "Add a panel to the right", "dock horizontal", .Add},
	.SplitDown = {"Split down", "Add a panel below", "dock vertical", .Add},
	.ClosePanel = {label = "Close panel", hint = "Remove the focused panel and its tabs"},
	.ViewMenu = {label = "View menu", hint = "Choose a view to add to this panel"},
	.TabMenu = {label = "Tab menu", hint = "Open the active tab’s context menu"},
	.CloseTab = {label = "Close tab", hint = "Remove the active tab"},
	.PanelLeft = {label = "Focus left panel", hint = "Move focus to the panel on the left"},
	.PanelRight = {label = "Focus right panel", hint = "Move focus to the panel on the right"},
	.PanelUp = {label = "Focus upper panel", hint = "Move focus to the panel above"},
	.PanelDown = {label = "Focus lower panel", hint = "Move focus to the panel below"},
	.BarTop = {label = "Tab bar on top", hint = "Move tabs above the active view"},
	.BarBottom = {label = "Tab bar on bottom", hint = "Move tabs below the active view"},
	.NextPanel = {label = "Next panel", hint = "Cycle focus forward through panels"},
	.PreviousPanel = {label = "Previous panel", hint = "Cycle focus backward through panels"},
	.RotatePanels = {label = "Rotate panels", hint = "Rotate the panel arrangement"},
	.NextTab = {label = "Next tab", hint = "Switch to the next view in this panel"},
	.PreviousTab = {label = "Previous tab", hint = "Switch to the previous view in this panel"},
	.MoveTabLeft = {label = "Move tab left", hint = "Reorder the active tab toward the left"},
	.MoveTabRight = {label = "Move tab right", hint = "Reorder the active tab toward the right"},
	.ToggleGrid = {label = "Grid", hint = "Show or hide the canvas grid", tags = "dots lines"},
	.ResetLayout = {"Reset layout", "Restore the default panel layout", "workspace docking", .Restore},
	.ShowLayout = {"Layout", "Show layout canvas", "viewport canvas", .Layout},
	.ShowDesign = {"Design", "Show design counts", "statistics summary", .List},
	.ShowView = {"View", "Show view settings", "preferences settings", .Sliders},
	.ShowSample = {"Sample", "Show sample table", "widgets demo table", .Table},
	.ToggleCapture = Info{label = "Toggle profiler capture", hint = "Start or stop a Spall trace", tags = "performance recording"} when profile.ENABLED else Info{},
	.ToggleDevMenu = Info{label = "Toggle developer menu", hint = "Inspect frame timings and memory usage", tags = "diagnostics overlay"} when profile.ENABLED else Info{},
	.OpenPalette = {label = "Command palette"},
	.ToggleTheme = {label = "Toggle theme", hint = "Switch between light and dark colors"},
}
