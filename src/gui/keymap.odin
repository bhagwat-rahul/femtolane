package gui

import "core:encoding/json"
import "core:fmt"
import "core:reflect"
import "core:slice"
import "core:strings"
import "../command"
import "../platform"
import "search"

@(private)
Chord :: command.Chord

@(private)
Keymap :: command.Keymap

@(private)
parse_chord :: proc(name: string) -> (chord: Chord, ok: bool) {
	rest := name
	for {
		i := strings.index_byte(rest, '+')
		if i < 0 { break }
		mod := reflect.enum_from_name(platform.Modifier, rest[:i]) or_return
		if mod in chord.mods { return {}, false }
		chord.mods += {mod}
		rest = rest[i+1:]
	}
	chord.key = reflect.enum_from_name(platform.Button, rest) or_return
	return chord, chord.key > .MouseMiddle
}

// Build a complete table before publishing it. No strings or JSON survive startup.
configure_keys :: proc(u: ^UI, data: string) -> string {
	value, err := json.parse_string(data, .JSON, allocator = context.temp_allocator)
	if err != nil { return fmt.tprintf("invalid keymap: %v", err) }
	obj, ok := value.(json.Object)
	if !ok { return "expected a JSON object of shortcuts" }
	keys := command.default_keys
	seen := make(map[Chord]bool, context.temp_allocator)
	for name, v in obj {
		chord, valid := parse_chord(name)
		if !valid || seen[chord] { return fmt.tprintf("invalid or repeated shortcut %q", name) }
		seen[chord] = true
		id, found := reflect.enum_from_name(Command_ID, v.(string) or_else "")
		if !found || id != .None && command.info[id].label == "" { return fmt.tprintf("unknown command %v for %s", v, name) }
		keys[chord.key][transmute(u8)chord.mods] = id
	}
	if u.keys == nil { u.keys = new(Keymap) }
	u.keys^ = keys
	if u.shortcuts != nil { build_shortcuts(u) }
	return ""
}

command_for :: proc(u: ^UI, chord: Chord) -> Command {
	keys := u.keys if u.keys != nil else &command.default_keys
	bindings := &keys[chord.key]
	if id, ok := bindings[transmute(u8)chord.mods].?; ok { return {id = id} }
	if .Shift in chord.mods {
		base := chord.mods - {.Shift}
		id := bindings[transmute(u8)base].? or_else Command_ID.None
		ops := command_actions[id]
		if len(ops) == 1 && ops[0].kind == .Navigate { return {id, true} }
	}
	return {}
}

@(private)
Shortcut_Cache :: struct {
	text: strings.Builder,
	labels: [dynamic][2]int,
	ranges: [Command_ID][2]int,
}

// Keep bindings in key order within each command, independent of display punctuation.
@(private)
build_shortcuts :: proc(u: ^UI) {
	Binding :: struct { id: Command_ID, chord: Chord }
	bindings := make([dynamic]Binding, context.temp_allocator)
	keys := u.keys if u.keys != nil else &command.default_keys
	for row, key in keys^ {
		for cmd, mask in row {
			id := cmd.? or_continue
			mods := transmute(platform.Modifiers)u8(mask)
			when ODIN_OS != .Darwin { if .Command in mods { continue } }
			if id != .None { append(&bindings, Binding{id, {key, mods}}) }
		}
	}
	slice.stable_sort_by(bindings[:], proc(a, b: Binding) -> bool { return a.id < b.id })
	names := [platform.Modifier]string{.Ctrl = "Ctrl+", .Shift = "Shift+", .Alt = "Opt+" when ODIN_OS == .Darwin else "Alt+", .Command = "Cmd+"}
	b := &u.shortcuts.text
	strings.builder_reset(b)
	clear(&u.shortcuts.labels)
	reserve(&u.shortcuts.labels, len(bindings))
	for id in Command_ID {
		first := len(u.shortcuts.labels)
		for i := first; i < len(bindings) && bindings[i].id == id; i += 1 {
			chord := bindings[i].chord
			if i != first { strings.write_string(b, "  /  ") }
			start := strings.builder_len(b^)
			for mod in chord.mods { strings.write_string(b, names[mod]) }
			#partial switch chord.key {
			case .Minus: strings.write_byte(b, '-')
			case .Equal: strings.write_byte(b, '=')
			case .Comma: strings.write_byte(b, ',')
			case .Zero..=.Nine: strings.write_byte(b, '0' + u8(chord.key) - u8(platform.Button.Zero))
			case: fmt.sbprint(b, chord.key)
			}
			append(&u.shortcuts.labels, [2]int{start, strings.builder_len(b^)})
		}
		u.shortcuts.ranges[id] = {first, len(u.shortcuts.labels)}
	}
}

@(private)
shortcut_labels :: proc(id: Command_ID) -> (string, [][2]int) {
	u := root_frame().ui
	if u.shortcuts == nil {
		u.shortcuts = new(Shortcut_Cache)
		build_shortcuts(u)
	}
	r := u.shortcuts.ranges[id]
	return strings.to_string(u.shortcuts.text), u.shortcuts.labels[r.x:r.y]
}

shortcut_text :: proc(id: Command_ID) -> string {
	text, labels := shortcut_labels(id)
	if len(labels) == 0 { return "" }
	return text[labels[0].x:labels[len(labels)-1].y]
}

// Terms must match one binding, never a combination of alternative shortcuts.
shortcut_matches :: proc(id: Command_ID, q: ^search.Query) -> bool {
	text, labels := shortcut_labels(id)
	for r in labels {
		if search.matches_any(q, text[r.x:r.y]) { return true }
	}
	return false
}
