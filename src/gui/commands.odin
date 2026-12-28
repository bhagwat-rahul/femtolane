package gui

import "../command"

@(private)
Command_ID :: command.ID

@(private)
Action :: struct {
	kind: enum u8 {
		Press, Release, Scroll, Scale, Text, Blur, Accept, Activate, Cancel, Focus,
		Navigate, Edit, Paste, Split, ClosePanel, TabMenu, ViewMenu, CloseTab,
		FocusPanel, MoveBar, NextPanel, RotatePanels, CycleTab, MoveTab,
	},
	step: [2]i8,
	unit: enum u8 { Single, Word, Line, Page, Whole },
	flags: bit_set[enum { KeepMark, Copy, Delete }],
}

Command :: struct {
	id: Command_ID,
	extend: bool,
}

// Unmapped commands go to the workspace. A unit is relative to the consumer:
// one character, one row, or one slider step.
@(private, rodata)
command_actions := #partial [Command_ID][dynamic; 2]Action{
	.Accept = {{kind = .Accept}},
	.Activate = {{kind = .Activate}},
	.Cancel = {{kind = .Cancel}},
	.FocusNext = {{kind = .Focus, step = {1, 0}}},
	.FocusPrevious = {{kind = .Focus, step = {-1, 0}}},
	.Left = {{kind = .Navigate, step = {-1, 0}}},
	.Right = {{kind = .Navigate, step = {1, 0}}},
	.Up = {{kind = .Navigate, step = {0, -1}}},
	.Down = {{kind = .Navigate, step = {0, 1}}},
	.PageUp = {{kind = .Navigate, step = {0, -1}, unit = .Page}},
	.PageDown = {{kind = .Navigate, step = {0, 1}, unit = .Page}},
	.LineStart = {{kind = .Navigate, step = {-1, 0}, unit = .Line}},
	.LineEnd = {{kind = .Navigate, step = {1, 0}, unit = .Line}},
	.Start = {{kind = .Navigate, step = {-1, 0}, unit = .Whole}},
	.End = {{kind = .Navigate, step = {1, 0}, unit = .Whole}},
	.WordLeft = {{kind = .Navigate, step = {-1, 0}, unit = .Word}},
	.WordRight = {{kind = .Navigate, step = {1, 0}, unit = .Word}},
	.DeleteLeft = {{kind = .Edit, step = {-1, 0}, flags = {.Delete}}},
	.DeleteRight = {{kind = .Edit, step = {1, 0}, flags = {.Delete}}},
	.DeleteToStart = {{kind = .Edit, step = {-1, 0}, unit = .Whole, flags = {.Delete}}},
	.DeleteToEnd = {{kind = .Edit, step = {1, 0}, unit = .Whole, flags = {.Delete}}},
	.DeleteWordLeft = {{kind = .Edit, step = {-1, 0}, unit = .Word, flags = {.Delete}}},
	.DeleteWordRight = {{kind = .Edit, step = {1, 0}, unit = .Word, flags = {.Delete}}},
	.SelectAll = {
		{kind = .Navigate, step = {-1, 0}, unit = .Whole},
		{kind = .Navigate, step = {1, 0}, unit = .Whole, flags = {.KeepMark}},
	},
	.Copy = {{kind = .Edit, flags = {.Copy, .KeepMark}}},
	.Cut = {{kind = .Edit, flags = {.Copy, .Delete}}},
	.Paste = {{kind = .Paste}},
	.ScaleUp = {{kind = .Scale, step = {0, 1}}},
	.ScaleDown = {{kind = .Scale, step = {0, -1}}},
	.ResetScale = {{kind = .Scale}},
	.SplitRight = {{kind = .Split, step = {1, 0}}},
	.SplitDown = {{kind = .Split, step = {0, 1}}},
	.ClosePanel = {{kind = .ClosePanel}},
	.ViewMenu = {{kind = .ViewMenu}},
	.TabMenu = {{kind = .TabMenu}},
	.CloseTab = {{kind = .CloseTab}},
	.PanelLeft = {{kind = .FocusPanel, step = {-1, 0}}},
	.PanelRight = {{kind = .FocusPanel, step = {1, 0}}},
	.PanelUp = {{kind = .FocusPanel, step = {0, -1}}},
	.PanelDown = {{kind = .FocusPanel, step = {0, 1}}},
	.BarTop = {{kind = .MoveBar, step = {0, -1}}},
	.BarBottom = {{kind = .MoveBar, step = {0, 1}}},
	.NextPanel = {{kind = .NextPanel, step = {1, 0}}},
	.PreviousPanel = {{kind = .NextPanel, step = {-1, 0}}},
	.RotatePanels = {{kind = .RotatePanels}},
	.NextTab = {{kind = .CycleTab, step = {1, 0}}},
	.PreviousTab = {{kind = .CycleTab, step = {-1, 0}}},
	.MoveTabLeft = {{kind = .MoveTab, step = {-1, 0}}},
	.MoveTabRight = {{kind = .MoveTab, step = {1, 0}}},
}
