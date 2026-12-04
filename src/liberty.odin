// Metadata import, following the Liberty Reference Manual (2020.09): library,
// cell, pg_pin, pin, bus, and bundle. Timing and power tables are not retained.

package main

import "core:compress"
import "core:compress/deflate"
import "core:fmt"
import "core:mem"
import "core:os"
import "base:runtime"
import "core:strconv"
import "core:strings"
import "core:time/datetime"
import "file_picker"

LibertyProcessCorner :: distinct string
LibertyPVTCorner :: struct {
	temperature_celsius: i16,
	voltage_millivolts:  u32, // 1000 = 1 V
	process_corner:      LibertyProcessCorner, // not an enum since pdk's define their custom ones apart from common
	source_lib_filepath: string,
}

LibraryType :: enum {
	CMOS,
	FPGA,
}

TimeUnit :: enum {
	PS_1,
	PS_10,
	PS_100,
	NS_1,
} /* 1ps , 10ps , 100ps , 1ns */
VoltageUnit :: enum {
	MV_1,
	MV_10,
	MV_100,
	V_1,
} /* 1mV , 10mV , 100mV , 1V */

/* Trip Point : A float between 0.0 - 100.0 default 50.0 */
TripPoint :: distinct f64

TRIP_POINT_MIN :: 0.0
TRIP_POINT_MAX :: 100.0
TRIP_POINT_DEFAULT :: TripPoint(50.0)
/* End Trip Point Type */

LibertyLibrary :: struct {
	name:                          string,
	type:                          LibraryType,
	pvt_corner:                    LibertyPVTCorner,
	cells:                         [dynamic]LibertyCell,

	/* START: Simple Attributes */
	altitude_unit:                 LibraryAltitudeUnit,
	bus_naming_style:              string,
	comment:                       string,
	current_unit:                  LibraryCurrentUnit,
	date:                          datetime.Date,
	delay_model:                   LibraryDelayModel,
	em_temp_degradation_factor:    f64,
	input_threshold_pct_fall:      TripPoint,
	input_threshold_pct_rise:      TripPoint,
	is_soi:                        bool,
	leakage_power_unit:            LibraryLeakagePowerUnit,
	nom_process:                   f64,
	nom_temperature:               f64,
	nom_voltage:                   f64,
	output_threshold_pct_fall:     TripPoint,
	output_threshold_pct_rise:     TripPoint,
	power_model:                   TableLookup,
	pulling_resistance_unit:       PullingResistanceUnit,
	revision:                      union {
		f64,
		string,
	},
	slew_derate_from_library:      LibertyDerateValue,
	slew_lower_threshold_pct_fall: TripPoint,
	slew_lower_threshold_pct_rise: TripPoint,
	slew_upper_threshold_pct_fall: TripPoint,
	slew_upper_threshold_pct_rise: TripPoint,
	soft_error_rate_confidence:    f64,
	time_unit:                     TimeUnit,
	voltage_unit:                  VoltageUnit,

	/* Library Description: Default Attributes */
	/* These attributes define default values at the library level for attributes that normally belong to lower-level groups (cell, pin, timing, etc). Individual groups can override these by specifying the corresponding attribute within that group. */
	default_cell_leakage_power:    f64,
	default_connection_class:      string, // name | name_liststring
	default_fanout_load:           f64,
	default_inout_pin_cap:         f64,
	default_input_pin_cap:         f64,
	default_max_capacitance:       f64,
	default_max_fanout:            f64,
	default_max_transition:        f64,
	default_operating_conditions:  string, // namestring ;
	default_output_pin_cap:        f64,
	default_wire_load:             string, //namestring ;
	default_wire_load_area:        f64,
	default_wire_load_capacitance: f64,
	default_wire_load_mode:        WireLoadMode,
	default_wire_load_resistance:  f64,
	default_wire_load_selection:   string, // namestring ;
	/* Scaling Attributes */
	k_process_cell_fall:           f64, /* nonlinear model only */
	k_process_cell_rise:           f64, /* nonlinear model only */
	k_process_fall_propagation:    f64, /* nonlinear model only */
	k_process_fall_transition:     f64, /* nonlinear model only */
	k_process_pin_cap:             f64,
	k_process_rise_propagation:    f64, /* nonlinear model only */
	k_process_rise_transition:     f64, /* nonlinear model only */
	k_process_wire_cap:            f64,
	k_temp_cell_rise:              f64, /* nonlinear model only */
	k_temp_cell_fall:              f64, /* nonlinear model only */
	k_temp_fall_propagation:       f64, /* nonlinear model only */
	k_temp_fall_transition:        f64, /* nonlinear model only */
	k_temp_pin_cap:                f64,
	k_temp_rise_propagation:       f64, /* nonlinear model only */
	k_temp_rise_transition:        f64, /* nonlinear model only */
	k_temp_rise_wire_resistance:   f64,
	k_temp_wire_cap:               f64,
	k_volt_cell_fall:              f64, /* nonlinear model only */
	k_volt_cell_rise:              f64, /* nonlinear model only */
	k_volt_fall_propagation:       f64, /* nonlinear model only */
	k_volt_fall_transition:        f64, /* nonlinear model only */
	k_volt_pin_cap:                f64,
	k_volt_rise_propagation:       f64, /* nonlinear model only */
	k_volt_rise_transition:        f64, /* nonlinear model only */
	k_volt_wire_cap:               f64,
	/* END: Simple Attributes */

	/* START: Complex Attributes */
	// capacitive_load_unit : CapacitiveLoadSpec,
	// default_part (default_part_nameid, speed_gradeid) ;
	// define (name, object, type) ; /*user—defined attributes only */
	// define_cell_area (area_name, resource_type) ;
	// define_group (attribute_namestring, group_namestring,attribute_typestring ;
	// library_features (value_1, value_2, ..., value_n) ;
	// receiver_capacitance_rise_threshold_pct ("float, float, ...") ;
	// receiver_capacitance_fall_threshold_pct ("float, float, ...") ;
	// technology ("name") ;
	/* END: Complex Attributes */

	/* START: Group Statements */
	// cell (name) { }
	// dc_current_template (template_nameid) { }
	// default_soft_error_rate (name) { }
	// em_lut_template (name) { }
	// fall_net_delay : name ;
	// fall_transition_degradation (name) { }
	// input_voltage (name) { }
	// lu_table_template (name) { }
	// ocv_derate (name) { }
	// ocv_table_template (template_name) { }
	// operating_conditions (name) { }
	// output_voltage (name) { }
	// part (name){ }
	// power_lut_template (template_nameid ) { }
	// rise_net_delay : name ;
	// rise_transition_degradation () { }
	// soft_error_rate_template (name) { }
	// timing (name | name_list) { }
	// type (name) { }
	// voltage_state_range_list
	// wire_load (name) { }
	// wire_load_selection (name)
	/* END: Group Statements */
}

LibraryAltitudeUnit :: enum {}
LibraryCurrentUnit :: enum {}
LibraryDelayModel :: enum {}

LibraryLeakagePowerUnit :: enum {
	// picowatt
	PW_1,
	PW_10,
	PW_100,
	// nanowatt
	NW_1,
	NW_10,
	NW_100,
	// milliwatt
	MW_1,
	MW_10,
	MW_100,
}

PullingResistanceUnit :: enum {
	OHM_1,
	OHM_10,
	OHM_100,
	OHM_1000,
} /*1ohm | 10ohm | 100ohm | 1kohm*/

CapacitiveLoadUnit :: enum {
	FF, // FemtoFarad
	PF, // PicoFarad
}

WireLoadMode :: enum {
	TOP,
	SEGMENTED,
	ENCLOSED,
}

CapacitiveLoadSpec :: struct {
	scale: f64,
	unit:  CapacitiveLoadUnit,
}

LibertyDerateValue :: distinct f64 // float between  0.0 - 1.0

TableLookup :: enum {
	UNKNOWN,
	NLDM,
	CCS,
	ECSM,
}

LibertyCell :: struct {
	name: string,
	area: f64,
	pins: [dynamic]LibertyPin,
	pin_groups: [dynamic]LibertyPinGroup,
}

// A member selector such as DATA[7:0] is a declaration, not eight scalar pins.
LibertyPinGroup :: struct {
	using pin: LibertyPin,
	kind: enum {Bus, Bundle},
	bus_type: string,
	bundle_members: string, // members(...) argument list, in declaration order
	members: [dynamic]LibertyPin,
}

LibertyPin :: struct {
	name:      string,
	direction: string,
	function:  string,
	pg_type:   string,
}

LibertyTokenKind :: enum { EOF, Ident, Atom, Quoted, Colon, Semicolon, Comma, LParen, RParen, LBrace, RBrace }
LibertyToken :: struct { kind: LibertyTokenKind, start, end: int }

liberty_skip_trivia :: proc(l: ^Lexer) {
	for {
		lexer_skip_c_trivia(l)
		if lexer_peek(l) != ESCAPE_SYMBOL || (lexer_peek(l, 1) != NEWLINE && lexer_peek(l, 1) != NEWLINE_CARRIAGE_RETURN) { break }
		lexer_advance(l, 2)
	}
}

liberty_next_token :: proc(l: ^Lexer) -> LibertyToken {
	liberty_skip_trivia(l)
	start := l.idx
	if start == len(l.src) { return {.EOF, start, start} }
	c := lexer_peek(l)
	if lexer_is_ident_start(c) || c == ESCAPE_SYMBOL {
		lexer_scan_ident(l)
		return {.Ident, start, l.idx}
	}
	lexer_advance(l)
	kind: LibertyTokenKind
	switch c {
	case COLON: kind = .Colon
	case SEMICOLON: kind = .Semicolon
	case COMMA: kind = .Comma
	case LPAREN: kind = .LParen
	case RPAREN: kind = .RParen
	case LCURLY: kind = .LBrace
	case RCURLY: kind = .RBrace
	case DOUBLE_QUOTE:
		kind = .Quoted
		// LUT rows are long strings. Search a contiguous span, then count its
		// newlines in bulk; only an odd run of backslashes escapes the quote.
		for {
			n := strings.index_byte(string(l.src[l.idx:]), DOUBLE_QUOTE)
			lexer_ensure(l, n >= 0, "Unterminated Liberty string")
			i := l.idx + n
			for i > l.idx && l.src[i-1] == ESCAPE_SYMBOL { i -= 1 }
			escaped := (l.idx + n - i) % 2 != 0
			lexer_advance(l, n+1)
			if !escaped { break }
		}
	case:
		kind = .Atom
		if lexer_is_ident_char(c) { for lexer_is_ident_char(lexer_peek(l)) { lexer_advance(l) } }
	}
	return {kind, start, l.idx}
}

liberty_parse_trip_point :: proc(v: f64) -> TripPoint {
	if v < TRIP_POINT_MIN || v > TRIP_POINT_MAX { panic("trip_point out of range") }
	return TripPoint(v)
}

liberty_unquote :: proc(value: string) -> string {
	if len(value) >= 2 && value[0] == DOUBLE_QUOTE && value[len(value) - 1] == DOUBLE_QUOTE {
		return value[1:len(value) - 1]
	}
	return value
}

liberty_number :: proc(l: ^Lexer, text: string) -> f64 {
	value, ok := strconv.parse_f64(text)
	lexer_ensure(l, ok, "Invalid numeric Liberty attribute")
	return value
}

// Pull one statement header. Values and argument lists borrow input only until import ends.
LibertyStatement :: struct { name, value: string, group: bool, arg_count: int }
liberty_statement :: proc(l: ^Lexer) -> (s: LibertyStatement, more: bool) {
	n := liberty_next_token(l)
	for n.kind == .Semicolon { n = liberty_next_token(l) }
	if n.kind == .RBrace { return {}, false }
	lexer_ensure(l, n.kind == .Ident, "Expected Liberty statement name")
	s.name = string(l.src[n.start:n.end])
	op := liberty_next_token(l)
	simple := op.kind == .Colon || (op.kind == .Atom && l.src[op.start] == '=')
	lexer_ensure(l, simple || op.kind == .LParen, "Expected ':', '=' or '('")
	t := liberty_next_token(l)
	start, end := t.start, t.start
	depth := 0
	for {
		if simple && t.kind == .Semicolon || !simple && depth == 0 && t.kind == .RParen { break }
		lexer_ensure(l, t.kind != .EOF && t.kind != .RBrace && t.kind != .LBrace, "Unterminated Liberty statement")
		if !simple && depth == 0 && t.kind == .Comma { s.arg_count += 1 }
		if t.kind == .LParen { depth += 1 } else if t.kind == .RParen { depth -= 1 }
		end = t.end
		previous := l^
		t = liberty_next_token(l)
		// Some released ASAP7 and SKY130 libraries omit ';' before the next statement.
		if simple && depth == 0 && l.newlines != previous.newlines {
			next := l^
			if t.kind == .RBrace || (t.kind == .Ident && liberty_next_token(&next).kind in bit_set[LibertyTokenKind]{.Colon, .LParen}) {
				l^ = previous
				break
			}
		}
	}
	s.value = string(l.src[start:end])
	if simple { s.value = liberty_unquote(s.value) } else {
		if end > start { s.arg_count += 1 }
		liberty_skip_trivia(l)
		s.group = lexer_peek(l) == '{'
		if s.group { lexer_advance(l) }
	}
	return s, true
}

// Unprojected groups (e.g. timing, internal_power, test_cell) never allocate.
// Their braces still nest; the lexer hides delimiters inside strings and comments.
liberty_skip_body :: proc(l: ^Lexer) {
	depth := 1
	for depth > 0 {
		#partial switch liberty_next_token(l).kind {
		case .LBrace: depth += 1
		case .RBrace: depth -= 1
		case .EOF: lexer_panic(l, "Unterminated Liberty group")
		}
	}
}

liberty_pin_body :: proc(l: ^Lexer, p: ^LibertyPin, group: ^LibertyPinGroup, a: mem.Allocator) {
	for {
		s, ok := liberty_statement(l); if !ok { break }
		if s.group {
			if group != nil && s.name == "pin" { liberty_read_pins(l, s.value, &group.members, a) } else { liberty_skip_body(l) }
			continue
		}
		switch s.name {
		case "direction": p.direction = strings.clone(s.value, a)
		case "function": p.function = strings.clone(s.value, a)
		case "pg_type": p.pg_type = strings.clone(s.value, a)
		case "bus_type": if group != nil && group.kind == .Bus { group.bus_type = strings.clone(s.value, a) }
		case "members": if group != nil && group.kind == .Bundle { group.bundle_members = strings.clone(s.value, a) }
		}
	}
}

liberty_read_pins :: proc(l: ^Lexer, args: string, pins: ^[dynamic]LibertyPin, a: mem.Allocator) {
	p: LibertyPin
	liberty_pin_body(l, &p, nil, a)
	// Split at comma tokens, not at punctuation in a bus selector or a quoted name.
	names := Lexer{src = transmute([]byte)args, filepath = l.filepath}
	for {
		t := liberty_next_token(&names)
		start, end := t.start, t.start
		for t.kind != .Comma && t.kind != .EOF { end = t.end; t = liberty_next_token(&names) }
		lexer_ensure(l, end > start, "Missing Liberty pin name")
		p.name = strings.clone(liberty_unquote(args[start:end]), a)
		append(pins, p)
		if t.kind == .EOF { break }
	}
}

liberty_read_cell :: proc(l: ^Lexer, name: string, a: mem.Allocator) -> LibertyCell {
	c := LibertyCell{name = strings.clone(liberty_unquote(name), a)}
	c.pins.allocator = a
	c.pin_groups.allocator = a
	for {
		s, ok := liberty_statement(l); if !ok { break }
		if !s.group { if s.name == "area" { c.area = liberty_number(l, s.value) }; continue }
		switch s.name {
		case "pin", "pg_pin": liberty_read_pins(l, s.value, &c.pins, a)
		case "bus", "bundle":
			lexer_ensure(l, s.arg_count == 1, "Expected one bus or bundle name")
			b: LibertyPinGroup
			b.kind = .Bus if s.name == "bus" else .Bundle
			b.name = strings.clone(liberty_unquote(s.value), a)
			b.members.allocator = a
			liberty_pin_body(l, &b.pin, &b, a)
			append(&c.pin_groups, b)
		case: liberty_skip_body(l)
		}
	}
	return c
}

liberty_is_gzip_path :: proc(path: string) -> bool {
	SUFFIX :: ".lib.gz"
	return len(path) >= len(SUFFIX) && strings.equal_fold(path[len(path) - len(SUFFIX):], SUFFIX)
}

liberty_read_file :: proc(liberty_filepath: string, allocator: mem.Allocator, process_corner := LibertyProcessCorner("")) -> LibertyLibrary {
	resolved_liberty_path := liberty_filepath
	if len(resolved_liberty_path) == 0 {
		fmt.println("Please select a liberty file")
		file_picker_request := file_picker.File_Picker_Request {
			mode  = .Open_File,
			title = "Select lib file",
		}
		resolved_liberty_path = file_picker.pick_path(file_picker_request)
	}
	ensure(len(resolved_liberty_path) > 0, "Program terminated as you did not select a liberty file")
	heap := runtime.heap_allocator()
	file, open_err := os.open(resolved_liberty_path)
	if open_err != nil { panic(fmt.tprintf("Cannot open Liberty file %s: %v", resolved_liberty_path, open_err)) }
	defer os.close(file)
	if liberty_is_gzip_path(resolved_liberty_path) {
		output: [dynamic]byte
		output.allocator = heap
		defer delete(output)
		window: [compress.CONTEXT_WINDOW_SIZE]byte
		z := compress.init_context_from_stream(os.to_stream(file), &output, buffer = window[:])
		if err := deflate.decompress_gzip(&z, allocator = heap); err != nil {
			panic(fmt.tprintf("Cannot decode Liberty gzip file %s: %v", resolved_liberty_path, err))
		}
		if len(z.window) != 0 { panic(fmt.tprintf("Trailing data in Liberty gzip file %s", resolved_liberty_path)) }
		return liberty_parse_source(output[:], resolved_liberty_path, allocator, process_corner)
	}
	data, err := os.read_entire_file_from_file(file, heap)
	if err != nil { panic(fmt.tprintf("Cannot read Liberty file %s: %v", resolved_liberty_path, err)) }
	defer delete(data, heap)
	return liberty_parse_source(data, resolved_liberty_path, allocator, process_corner)
}

liberty_parse_source :: proc(data: []byte, resolved_liberty_path: string, allocator: mem.Allocator, process_corner: LibertyProcessCorner) -> LibertyLibrary {
	l: Lexer = {
		src      = data,
		idx      = 0,
		filepath = resolved_liberty_path,
	}

	root, found := liberty_statement(&l)
	lexer_ensure(&l, found && root.group && root.name == "library", "Expected a Liberty library group")
	lexer_ensure(&l, root.arg_count == 1, "Expected one Liberty library name")

	source_lib_filepath := strings.clone(resolved_liberty_path, allocator) or_else panic("Unable to clone Liberty filepath")
	process_corner_string := strings.clone(string(process_corner), allocator) or_else panic("Unable to clone Liberty process corner")
	library := LibertyLibrary {
		name = strings.clone(liberty_unquote(root.value), allocator),
		time_unit = .NS_1, voltage_unit = .V_1,
		cells = make([dynamic]LibertyCell, allocator),
		pvt_corner = {process_corner = LibertyProcessCorner(process_corner_string), source_lib_filepath = source_lib_filepath},
	}

	for {
		s, ok := liberty_statement(&l); if !ok { break }
		if s.group {
			if s.name == "cell" {
				lexer_ensure(&l, s.arg_count == 1, "Expected one Liberty cell name")
				append(&library.cells, liberty_read_cell(&l, s.value, allocator))
			} else { liberty_skip_body(&l) }
			continue
		}
		switch s.name {
		case "nom_process": library.nom_process = liberty_number(&l, s.value)
		case "nom_temperature": library.nom_temperature = liberty_number(&l, s.value)
		case "nom_voltage": library.nom_voltage = liberty_number(&l, s.value)
		case "time_unit":
			switch s.value {
			case "1ps": library.time_unit = .PS_1
			case "10ps": library.time_unit = .PS_10
			case "100ps": library.time_unit = .PS_100
			case "1ns": library.time_unit = .NS_1
			case: lexer_panic(&l, "Unknown Liberty time_unit")
			}
		case "voltage_unit":
			switch s.value {
			case "1mV": library.voltage_unit = .MV_1
			case "10mV": library.voltage_unit = .MV_10
			case "100mV": library.voltage_unit = .MV_100
			case "1V": library.voltage_unit = .V_1
			case: lexer_panic(&l, "Unknown Liberty voltage_unit")
			}
		}
	}
	mv_per_unit := [VoltageUnit]f64{.MV_1 = 1, .MV_10 = 10, .MV_100 = 100, .V_1 = 1000}
	library.pvt_corner.voltage_millivolts = u32(library.nom_voltage * mv_per_unit[library.voltage_unit] + 0.5)
	library.pvt_corner.temperature_celsius = i16(library.nom_temperature)
	// The API returns the first library, but don't silently accept a truncated second one.
	for {
		liberty_skip_trivia(&l)
		if l.idx == len(l.src) { break }
		if lexer_peek(&l) == ';' { lexer_advance(&l); continue }
		s, ok := liberty_statement(&l)
		lexer_ensure(&l, ok, "Unexpected top-level closing brace")
		if s.group { liberty_skip_body(&l) }
	}
	return library
}
