package gui

import "core:encoding/hex"
import "core:encoding/json"
import "core:fmt"
import "core:math/bits"
import "core:reflect"
import "core:slice"
import "core:strings"
import "draw"

Theme_Mode :: enum { Dark, Light }
Color_Role :: enum {
	Background, Panel, PanelAlt, Toolbar, Button, Border, Text, TextWeak, Accent, OnAccent,
	Selected, Hover, Active, Focus, Cursor, Selection, Match, Inactive, Scrim, Drop,
	Success, Warning, Error, Info,
}
Tag :: enum { Toolbar, Panel, Pop, Tooltip, Button, Selected, Weak, Bad, Hover, Active, Focus, Disabled }
Tags :: bit_set[Tag; u16]
Theme_Settings :: struct {
	mode: Theme_Mode,
	custom: [Theme_Mode]^Theme,
}

active_theme :: proc(settings: Theme_Settings) -> ^Theme {
	if custom := settings.custom[settings.mode]; custom != nil { return custom }
	return &themes[settings.mode]
}

Theme :: struct {
	colors: [Color_Role]draw.Color,
	rules: ^[Color_Role][]Color_Rule,
}
@(private)
Color_Rule :: struct { tags: Tags, value: draw.Color }

@(rodata)
themes := [Theme_Mode]Theme{
	.Dark = {colors = {
		.Background = {0.055,0.067,0.09,1}, .Panel = {0.065,0.078,0.105,1}, .PanelAlt = {0.08,0.095,0.125,1},
		.Toolbar = {0.10,0.12,0.155,1}, .Button = {0.15,0.18,0.23,1}, .Border = {0.18,0.21,0.26,1},
		.Text = {0.78,0.83,0.90,1}, .TextWeak = {0.68,0.76,0.86,1},
		.Accent = {0.44,0.94,0.83,1}, .OnAccent = {0.06,0.08,0.11,1}, .Selected = {0.085,0.23,0.23,1},
		.Hover = {1,1,1,0.07}, .Active = {0,0,0,0.25}, .Focus = {0.44,0.94,0.83,1},
		.Cursor = {0.44,0.94,0.83,1}, .Selection = {0.44,0.94,0.83,0.18}, .Match = {0.44,0.94,0.83,0.12},
		.Inactive = {0,0,0,0.12}, .Scrim = {0,0,0,0.50}, .Drop = {0.27,0.88,0.78,0.15},
		.Success = {0.4,1,0.48,1}, .Warning = {1,0.66,0.28,1}, .Error = {1,0.55,0.48,1}, .Info = {0.35,0.72,1,1},
	}},
	.Light = {colors = {
		.Background = {0.93,0.95,0.97,1}, .Panel = {1,1,1,1}, .PanelAlt = {0.965,0.976,0.985,1},
		.Toolbar = {0.92,0.94,0.96,1}, .Button = {0.855,0.89,0.925,1}, .Border = {0.69,0.74,0.80,1},
		.Text = {0.09,0.15,0.22,1}, .TextWeak = {0.28,0.34,0.41,1},
		.Accent = {0,0.34,0.33,1}, .OnAccent = {1,1,1,1}, .Selected = {0.72,0.91,0.88,1},
		.Hover = {0,0.18,0.25,0.08}, .Active = {0,0.18,0.25,0.15}, .Focus = {0,0.40,0.38,1},
		.Cursor = {0,0.34,0.33,1}, .Selection = {0,0.46,0.48,0.22}, .Match = {1,0.65,0,0.34},
		.Inactive = {0.22,0.30,0.40,0.045}, .Scrim = {0.07,0.12,0.18,0.35}, .Drop = {0,0.5,0.46,0.18},
		.Success = {0,0.40,0.19,1}, .Warning = {0.62,0.31,0,1}, .Error = {0.70,0.12,0.12,1}, .Info = {0.05,0.35,0.68,1},
	}},
}

// Boxes retain the head of this immutable frame-local stack through painting.
@(private)
Color_Override :: struct { parent: ^Color_Override, role: Color_Role, value: draw.Color }

@(private)
restore_color :: proc(previous: ^Color_Override) { frame.overrides = previous }

@(deferred_out=restore_color)
color_scope :: proc(role: Color_Role, value: draw.Color) -> ^Color_Override {
	previous := frame.overrides
	frame.overrides = new_clone(Color_Override{previous, role, value}, context.temp_allocator)
	return previous
}

// Flat roles are preset fallbacks. A matching state background replaces the
// legacy tint, whereas ordinary backgrounds still receive hover feedback.
color :: proc(role: Color_Role, extra: Tags = {}) -> draw.Color {
	theme := frame.theme
	tags := frame.tags + extra
	property, fallback := role, role
	#partial switch role {
	case .TextWeak: property = .Text; tags += {.Weak}
	case .Text:
		if .Bad in tags { fallback = .Error }
		else if .Weak in tags { fallback = .TextWeak }
		else if .Selected in tags { fallback = .Accent }
	case .Border: if .Focus in tags { fallback = .Focus }
	case .Button: property = .Background; tags += {.Button}
	case .Toolbar: property = .Background; tags += {.Toolbar}
	case .Panel: property = .Background; tags += {.Panel}
	case .Selected: property = .Background; tags += {.Selected}
	}
	for o := frame.overrides; o != nil; o = o.parent {
		if o.role == property || o.role == fallback { return o.value }
	}
	value := theme.colors[fallback]
	if theme.rules != nil {
		for rule in theme.rules[property] {
			if rule.tags <= tags {
				if property != .Background || .Hover in rule.tags || .Active in rule.tags { return rule.value }
				value = rule.value
				break
			}
		}
		// Selected text, errors and focus borders can inherit contextual roles.
		if fallback != role && len(theme.rules[fallback]) != 0 { return color(fallback, tags) }
	}
	if property == .Background && (.Hover in tags || .Active in tags) {
		tint := color(.Active if .Active in tags else .Hover, tags)
		value.rgb += (tint.rgb - value.rgb) * tint.a
	}
	return value
}

@(private)
restore_tags :: proc(tags: Tags) { frame.tags = tags }

@(deferred_out=restore_tags)
tag_scope :: proc(tags: Tags, reset := false) -> Tags {
	previous := frame.tags
	frame.tags = tags if reset else previous + tags
	return previous
}

// Resolve names only at load time. Publish the complete palette or leave it untouched.
configure_theme :: proc(settings: ^Theme_Settings, data: string) -> (mode: Theme_Mode, problem: string) {
	value, err := json.parse_string(data, .JSON, allocator = context.temp_allocator)
	if err != nil { return .Dark, fmt.tprintf("invalid theme: %v", err) }
	obj, ok := value.(json.Object)
	if !ok { return .Dark, "expected a JSON theme object" }
	if base, present := obj["Base"]; present {
		mode, ok = reflect.enum_from_name(Theme_Mode, base.(string) or_else "")
		if !ok { return .Dark, "Base must be Dark or Light" }
	}
	palette := themes[mode]
	entries := obj
	if colors, present := obj["Colors"]; present {
		entries, ok = colors.(json.Object)
		if !ok { return .Dark, "Colors must be an object" }
		for key in obj { if key != "Base" && key != "Colors" { return .Dark, "put all color overrides inside Colors" } }
	} else { delete_key(&entries, "Base") }
	rules: [Color_Role][dynamic]Color_Rule
	for name, v in entries {
		words := strings.fields(name, context.temp_allocator)
		if len(words) == 0 { return .Dark, "empty color selector" }
		role, found := reflect.enum_from_name(Color_Role, words[len(words)-1])
		if !found { return .Dark, fmt.tprintf("unknown theme role %q", name) }
		tags: Tags
		for word in words[:len(words)-1] {
			tag, valid := reflect.enum_from_name(Tag, word)
			if !valid || tag in tags { return .Dark, fmt.tprintf("unknown or repeated tag %q", word) }
			tags += {tag}
		}
		s := v.(string) or_else ""
		if (len(s) != 7 && len(s) != 9) || s[0] != '#' { return .Dark, fmt.tprintf("expected #RRGGBB or #RRGGBBAA for %s", name) }
		rgba, problem := hex.decode(transmute([]byte)s[1:], context.temp_allocator)
		if problem != nil { return .Dark, fmt.tprintf("invalid hex color for %s", name) }
		value := draw.Color{0,0,0,1}
		for channel, i in rgba { value[i] = f32(channel) / 255 }
		if tags == {} { palette.colors[role] = value; continue }
		if role == .TextWeak || role == .Button || role == .Toolbar || role == .Panel || role == .Selected {
			return .Dark, "use tags before Text or Background instead of a contextual role"
		}
		if rules[role] == nil { rules[role] = make([dynamic]Color_Rule, context.temp_allocator) }
		append(&rules[role], Color_Rule{tags, value})
	}
	// JSON object iteration is unordered. Break specificity ties by tag mask.
	for group in rules {
		slice.sort_by(group[:], proc(a, b: Color_Rule) -> bool {
			x, y := transmute(u16)a.tags, transmute(u16)b.tags
			if bits.count_ones(x) == bits.count_ones(y) { return x > y }
			return bits.count_ones(x) > bits.count_ones(y)
		})
		for r, i in group {
			if i > 0 && group[i-1].tags == r.tags { return .Dark, "duplicate theme selector" }
		}
	}
	for group, role in rules {
		if len(group) == 0 { continue }
		if palette.rules == nil { palette.rules = new([Color_Role][]Color_Rule) }
		palette.rules[role] = slice.clone(group[:])
	}
	settings.custom[mode] = new_clone(palette)
	settings.mode = mode
	return
}
