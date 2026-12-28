package gui

import "core:fmt"
import "core:strconv"
import "../profile"

Validator :: proc(text: string) -> string

@(private)
Number_Rule :: struct($T: typeid) { value: ^T, low, high: T }

@(private)
Field_Rule :: union {Validator, Number_Rule(int), Number_Rule(f64)}

@(private)
check_field :: proc(rule: Field_Rule, text: string, commit := false) -> string {
	switch r in rule {
	case Validator: return r(text)
	case Number_Rule(int): return check_number(r, text, commit)
	case Number_Rule(f64): return check_number(r, text, commit)
	}
	return ""
}

@(private)
parse_number :: proc($T: typeid, text: string) -> (value: T, ok: bool) {
	// strconv also accepts source literals (separators, hex floats, NaN and Inf).
	for c in text {
		if '0' <= c && c <= '9' || c == '+' || c == '-' { continue }
		when T == f64 { if c == '.' || c == 'e' || c == 'E' { continue } }
		return
	}
	when T == int {
		return strconv.parse_int(text, 10)
	} else {
		value, ok = strconv.parse_f64(text)
		// Reject a nonzero significand that underflows to zero.
		if ok && value == 0 {
			for c in text {
				if c == 'e' || c == 'E' { break }
				if '1' <= c && c <= '9' { return 0, false }
			}
		}
		return
	}
}

@(private)
check_number :: proc(rule: Number_Rule($T), text: string, commit: bool) -> string {
	x, ok := parse_number(T, text)
	if !ok { return "Enter a whole number" if T == int else "Enter a number" }
	if x < rule.low || x > rule.high { return fmt.tprintf("Range: %v to %v", rule.low, rule.high) }
	if commit { rule.value^ = x }
	return ""
}

// A field is ordinary layout. The visible label can change independently of ###id.
@(private)
field :: proc(name: string, d: ^Line_Edit, initial: string, rule: Field_Rule) -> Edit_Signal {
	profile.scope(#procedure)
	key, caption := identity(name)
	column(fill(), gap = 4, align = .Start)
	st := style()
	st.width = fill()
	style_scope(st)
	label(caption)
	form := frame.owner != nil && frame.owner.ui.menu.modal
	s := edit_control(key, d, initial, .Form if form else .Standalone, rule)
	if form && is_interactive() {
		if !d.editing && !s.committed { s.problem = check_field(rule, s.value) }
		if s.problem != "" { frame.invalid_form = true }
	}
	if s.problem != "" {
		tag_scope({.Bad})
		label(s.problem, size = st.font_size * 0.88)
	}
	return s
}

text_field :: proc(name: string, d: ^Line_Edit, initial: string, validate: Validator = nil) -> Edit_Signal {
	rule: Field_Rule
	if validate != nil { rule = validate }
	return field(name, d, initial, rule)
}

number_field :: proc(name: string, d: ^Line_Edit, value: ^$T, low, high: T) -> Edit_Signal where T == int || T == f64 {
	assert(low <= high)
	initial: string
	when T == int { initial = fmt.tprint(value^) }
	else { initial = strconv.write_float(make([]byte, 32, context.temp_allocator), value^, 'g', -1, 64) }
	return field(name, d, initial, Number_Rule(T){value, low, high})
}
