// Liberty Reference Manual R-2020.09: library/cell metadata and scalar-pin NLDM.

package main

import "core:compress"
import "core:compress/deflate"
import "core:fmt"
import "core:io"
import "core:mem"
import "core:mem/virtual"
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
	nldm: LibertyTimingDB,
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
	arcs: LibertySpan, // incoming characterized arcs, in nldm.arcs
	logic: LibertySpan, // compiled scalar-pin function, when resolvable
	capacitance_ff: f64,
	has_capacitance: bool,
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
	// Spans are relative to the preserved statement (or the whole in-memory argument).
	start := len(lexer_token(l))
	if !lexer_available(l) { return {.EOF, start, start} }
	c := lexer_peek(l)
	if lexer_is_ident_start(c) || c == ESCAPE_SYMBOL {
		lexer_scan_ident(l, c == ESCAPE_SYMBOL)
		return {.Ident, start, len(lexer_token(l))}
	}
	if c == DOUBLE_QUOTE {
		lexer_scan_quoted(l, escapes = true)
		return {.Quoted, start, len(lexer_token(l))}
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
	case:
		kind = .Atom
		if lexer_is_ident_char(c) { for lexer_is_ident_char(lexer_peek(l)) { lexer_advance(l) } }
	}
	return {kind, start, len(lexer_token(l))}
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

// Name and value borrow one contiguous header until the next refill.
LibertyStatement :: struct { name, value: string, group: bool, arg_count: int }
liberty_statement :: proc(l: ^Lexer) -> (s: LibertyStatement, more: bool) {
	liberty_skip_trivia(l)
	lexer_token_begin(l)
	defer lexer_token_end(l)
	n := liberty_next_token(l)
	for n.kind == .Semicolon { n = liberty_next_token(l) }
	if n.kind == .RBrace { return {}, false }
	lexer_ensure(l, n.kind == .Ident, "Expected Liberty statement name")
	op := liberty_next_token(l)
	simple := op.kind == .Colon || (op.kind == .Atom && lexer_token(l)[op.start] == '=')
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
		line := l.newlines
		t = liberty_next_token(l)
		// Some released ASAP7 and SKY130 libraries omit ';' before the next statement.
		if simple && depth == 0 && l.newlines != line {
			if t.kind == .Ident { liberty_skip_trivia(l) }
			if t.kind == .RBrace || t.kind == .Ident && (lexer_peek(l) == COLON || lexer_peek(l) == LPAREN) {
				// Rewind within the preserved header, never rewind the reader.
				l.idx, l.newlines = l.start + end, line
				break
			}
		}
	}
	if !simple {
		if end > start { s.arg_count += 1 }
		liberty_skip_trivia(l)
		s.group = lexer_peek(l) == '{'
		if s.group { lexer_advance(l) }
	}
	header := lexer_token(l)
	s.name, s.value = header[n.start:n.end], header[start:end]
	if simple { s.value = liberty_unquote(s.value) }
	return s, true
}

// Unprojected groups (e.g. internal_power, test_cell) only retain one token.
// Their braces still nest; the lexer hides delimiters inside strings and comments.
liberty_skip_body :: proc(l: ^Lexer) {
	depth := 1
	for depth > 0 {
		lexer_token_begin(l)
		defer lexer_token_end(l)
		#partial switch liberty_next_token(l).kind {
		case .LBrace: depth += 1
		case .RBrace: depth -= 1
		case .EOF: lexer_panic(l, "Unterminated Liberty group")
		}
	}
}

liberty_pin_body :: proc(l: ^Lexer, p: ^LibertyPin, group: ^LibertyPinGroup, a: mem.Allocator, timing: ^LibertyTimingImport = nil) {
	if timing != nil { p.arcs.first = len(timing.pending) }
	for {
		s, ok := liberty_statement(l); if !ok { break }
		if s.group {
			if group != nil && s.name == "pin" { liberty_read_pins(l, s.value, &group.members, a) } else if timing != nil && s.name == "timing" {
				if arc, characterized := liberty_read_timing(l, timing); characterized {
					append(&timing.pending, arc)
					p.arcs.count += 1
				}
			} else { liberty_skip_body(l) }
			continue
		}
		switch s.name {
		case "direction": p.direction = strings.clone(s.value, a)
		case "function": p.function = strings.clone(s.value, a)
		case "pg_type": p.pg_type = strings.clone(s.value, a)
		case "capacitance": if timing != nil { p.capacitance_ff = liberty_number(l, s.value); p.has_capacitance = true }
		case "bus_type": if group != nil && group.kind == .Bus { group.bus_type = strings.clone(s.value, a) }
		case "members": if group != nil && group.kind == .Bundle { group.bundle_members = strings.clone(s.value, a) }
		}
	}
}

liberty_read_pins :: proc(l: ^Lexer, args: string, pins: ^[dynamic]LibertyPin, a: mem.Allocator, timing: ^LibertyTimingImport = nil) {
	first := len(pins^)
	// Split at comma tokens, not at punctuation in a bus selector or a quoted name.
	names := Lexer{src = transmute([]byte)args, filepath = l.filepath}
	for {
		t := liberty_next_token(&names)
		start, end := t.start, t.start
		for t.kind != .Comma && t.kind != .EOF { end = t.end; t = liberty_next_token(&names) }
		lexer_ensure(l, end > start, "Missing Liberty pin name")
		append(pins, LibertyPin{name = strings.clone(liberty_unquote(args[start:end]), a)})
		if t.kind == .EOF { break }
	}
	p: LibertyPin
	liberty_pin_body(l, &p, nil, a, timing)
	for &pin in pins^[first:] { p.name = pin.name; pin = p }
}

liberty_read_cell :: proc(l: ^Lexer, name: string, a: mem.Allocator, timing: ^LibertyTimingImport) -> LibertyCell {
	c := LibertyCell{name = strings.clone(liberty_unquote(name), a)}
	c.pins.allocator = a
	c.pin_groups.allocator = a
	for {
		s, ok := liberty_statement(l); if !ok { break }
		if !s.group { if s.name == "area" { c.area = liberty_number(l, s.value) }; continue }
		switch s.name {
		case "pin", "pg_pin": liberty_read_pins(l, s.value, &c.pins, a, timing)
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
	liberty_bind_arcs(timing, &c)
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
		window: [compress.CONTEXT_WINDOW_SIZE]byte
		z := compress.init_context_from_stream(os.to_stream(file), buffer = window[:])
		reader: deflate.Reader
		defer deflate.reader_destroy(&reader)
		if err := deflate.reader_init(&reader, &z, .Gzip, allocator = heap); err != nil {
			panic(fmt.tprintf("Cannot decode Liberty gzip file %s: %v", resolved_liberty_path, err))
		}
		// deflate.reader_to_stream loses decoder errors, which can look like a truncated statement.
		GzipSource :: struct { reader: ^deflate.Reader, path: string }
		read_gzip :: proc(data: rawptr, mode: io.Stream_Mode, dst: []byte, _: i64, _: io.Seek_From) -> (i64, io.Error) {
			if mode != .Read { return 0, .Unsupported }
			src := (^GzipSource)(data)
			n, err := deflate.reader_read(src.reader, dst)
			if err == io.Error.EOF { return i64(n), .EOF }
			if err != nil { panic(fmt.tprintf("Cannot decode Liberty gzip file %s: %v", src.path, err)) }
			return i64(n), nil
		}
		source := GzipSource{&reader, resolved_liberty_path}
		lib := liberty_read_stream({read_gzip, &source}, resolved_liberty_path, allocator, process_corner)
		if len(z.window) != 0 { panic(fmt.tprintf("Trailing data in Liberty gzip file %s", resolved_liberty_path)) }
		return lib
	}
	return liberty_read_stream(os.to_stream(file), resolved_liberty_path, allocator, process_corner)
}

liberty_read_stream :: proc(source: io.Reader, resolved_liberty_path: string, allocator: mem.Allocator, process_corner: LibertyProcessCorner, block_size := LEXER_BLOCK_SIZE) -> LibertyLibrary {
	scratch: virtual.Arena
	ensure(virtual.arena_init_growing(&scratch) == nil)
	defer virtual.arena_destroy(&scratch)
	context.allocator = virtual.arena_allocator(&scratch)
	l: Lexer
	ensure(lexer_stream_init(&l, source, resolved_liberty_path, block_size), "Cannot start Liberty reader")
	defer lexer_stream_destroy(&l)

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

	timing := LibertyTimingImport{db = &library.nldm, scratch = context.allocator, templates = make(map[string]LibertyTemplate), axes = make(map[LibertyAxisKey]int)}
	timing.pending.allocator = context.allocator
	timing.samples.allocator = runtime.heap_allocator()
	defer delete(timing.samples)
	context.allocator = allocator
	for {
		s, ok := liberty_statement(&l); if !ok { break }
		if s.group {
			if s.name == "cell" {
				lexer_ensure(&l, s.arg_count == 1, "Expected one Liberty cell name")
				append(&library.cells, liberty_read_cell(&l, s.value, allocator, &timing))
			} else if s.name == "lu_table_template" {
				name := strings.clone(liberty_unquote(s.value), timing.scratch)
				timing.templates[name] = liberty_read_template(&l, timing.scratch)
			} else { liberty_skip_body(&l) }
			continue
		}
		switch s.name {
		case "nom_process": library.nom_process = liberty_number(&l, s.value)
		case "nom_temperature": library.nom_temperature = liberty_number(&l, s.value)
		case "nom_voltage": library.nom_voltage = liberty_number(&l, s.value)
		case "capacitive_load_unit":
			scale, comma, unit := strings.partition(s.value, ",")
			lexer_ensure(&l, comma != "", "Expected capacitance scale and unit")
			library.nldm.ff_per_cap_unit = liberty_number(&l, strings.trim_space(scale))
			args := Lexer{src = transmute([]byte)unit, filepath = l.filepath}
			tok := liberty_next_token(&args) // Some IO libraries continue the argument on the next line.
			unit = liberty_unquote(unit[tok.start:tok.end])
			switch {
			case strings.equal_fold(unit, "pf"): library.nldm.ff_per_cap_unit *= 1000
			case strings.equal_fold(unit, "ff"):
			case: lexer_panic(&l, "Expected ff or pf")
			}
			lexer_ensure(&l, library.nldm.ff_per_cap_unit > 0, "Expected positive capacitance scale")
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
	liberty_normalize_timing(&library, timing.samples[:])
	// The API returns the first library, but don't silently accept a truncated second one.
	for {
		liberty_skip_trivia(&l)
		if !lexer_available(&l) { break }
		if lexer_peek(&l) == ';' { lexer_advance(&l); continue }
		s, ok := liberty_statement(&l)
		lexer_ensure(&l, ok, "Unexpected top-level closing brace")
		if s.group { liberty_skip_body(&l) }
	}
	if err := lexer_stream_error(&l); err != nil { panic(fmt.tprintf("Cannot read Liberty file %s: %v", resolved_liberty_path, err)) }
	return library
}

// One database per library/PVT. Pin IDs are local to a cell. Zero table/axis IDs
// mean absent; valid IDs are one-based. No source slices survive import.
LibertySpan :: struct { first, count: int }
LibertyEdge :: enum u8 { Rise, Fall }
LibertySense :: enum u8 { Unspecified, positive_unate, negative_unate, non_unate }
LibertyArcType :: enum u8 { combinational, combinational_rise, combinational_fall, rising_edge, falling_edge, preset, clear, Other }
LibertyArc :: struct {
	from_pin, to_pin: int,
	kind: LibertyArcType,
	sense: LibertySense,
	default_timing, mode_dependent: bool,
	condition: string,
	guard: LibertySpan,
	delay, slew: [LibertyEdge]int,
}
LibertyAxisKind :: enum u8 { Slew, Load }
LibertyAxis :: struct { kind: LibertyAxisKind, points: LibertySpan }
LibertyTable :: struct { axes: [2]int, values: LibertySpan }
LibertyTimingDB :: struct {
	arcs: [dynamic]LibertyArc,
	tables: [dynamic]LibertyTable,
	axes: [dynamic]LibertyAxis,
	points: [dynamic]f64,
	samples: []f64, // Final size, with no unused capacity or obsolete arena buffers.
	program: [dynamic]i32, // postfix pin indices and negative Boolean opcodes
	ff_per_cap_unit: f64, // zero if unspecified (no Liberty default)
	unbound_arcs: int, // e.g. related_bus_pins, outside the scalar-pin projection
}

// Import-only names and raw index lists live in scratch. Templates must be defined
// before use (R-2020.09, cell_rise/cell_fall); pin references bind at END cell.
LibertyTemplate :: struct { variables, indices: [3]string }
LibertyAxisKey :: struct { kind: LibertyAxisKind, text: string }
LibertyPendingArc :: struct { using arc: LibertyArc, sources: string }
LibertyTimingImport :: struct {
	db: ^LibertyTimingDB,
	scratch: mem.Allocator,
	templates: map[string]LibertyTemplate,
	axes: map[LibertyAxisKey]int,
	pending: [dynamic]LibertyPendingArc,
	samples: [dynamic]f64,
}

liberty_read_template :: proc(l: ^Lexer, scratch: mem.Allocator) -> (t: LibertyTemplate) {
	for {
		s, ok := liberty_statement(l); if !ok { return }
		if s.group { liberty_skip_body(l); continue }
		switch s.name {
		case "variable_1", "variable_2", "variable_3": t.variables[s.name[len(s.name)-1]-'1'] = strings.clone(s.value, scratch)
		case "index_1", "index_2", "index_3": t.indices[s.name[len(s.name)-1]-'1'] = strings.clone(s.value, scratch)
		}
	}
}

liberty_numbers :: proc(l: ^Lexer, raw: string, dest: ^[dynamic]f64) -> int {
	first := len(dest)
	start := 0
	for i in 0..=len(raw) {
		if i == len(raw) || raw[i] <= ' ' || raw[i] == ',' || raw[i] == '"' || raw[i] == '\\' {
			if start < i { append(dest, liberty_number(l, raw[start:i])) }
			start = i+1
		}
	}
	return len(dest)-first
}

liberty_axis :: proc(l: ^Lexer, imp: ^LibertyTimingImport, kind: LibertyAxisKind, raw: string) -> int {
	key := LibertyAxisKey{kind, raw}
	if id, found := imp.axes[key]; found { return id }
	db := imp.db
	start := len(db.points)
	n := liberty_numbers(l, raw, &db.points)
	lexer_ensure(l, n > 0, "Missing NLDM axis")
	for i in start+1 ..< len(db.points) { lexer_ensure(l, db.points[i] > db.points[i-1], "NLDM indices must increase") }
	append(&db.axes, LibertyAxis{kind, {start, n}})
	id := len(db.axes)
	key.text = strings.clone(raw, imp.scratch)
	imp.axes[key] = id
	return id
}

// Manual: lu_table_template and cell_rise/cell_fall, rise/fall_transition.
// Template dimensions are in declaration order, not necessarily slew then load.
liberty_read_delay_table :: proc(l: ^Lexer, imp: ^LibertyTimingImport, name: string) -> int {
	db := imp.db
	t, found := imp.templates[liberty_unquote(name)]
	scalar := liberty_unquote(name) == "scalar"
	lexer_ensure(l, found || scalar, "Undefined timing table template")
	kinds: [2]LibertyAxisKind
	dims := 0
	for variable, i in t.variables {
		if variable == "" { continue }
		if i != dims || i >= 2 { liberty_skip_body(l); return 0 }
		switch variable {
		case "input_net_transition": kinds[i] = .Slew
		case "total_output_net_capacitance": kinds[i] = .Load
		case: liberty_skip_body(l); return 0
		}
		dims += 1
	}
	lexer_ensure(l, scalar || dims > 0, "Missing delay table variables")
	table := LibertyTable{values = {first = len(imp.samples)}}
	for {
		s, ok := liberty_statement(l); if !ok { break }
		if s.group { liberty_skip_body(l); continue }
		switch s.name {
		case "index_1", "index_2":
			i := int(s.name == "index_2")
			lexer_ensure(l, i < dims && table.values.count == 0, "Unexpected timing table index")
			lexer_ensure(l, table.axes[i] == 0, "Duplicate timing table index")
			base_id := 0
			if base := t.indices[i]; base != "" { base_id = liberty_axis(l, imp, kinds[i], base) }
			id := liberty_axis(l, imp, kinds[i], s.value)
			if base_id != 0 {
				lexer_ensure(l, db.axes[id-1].points.count == db.axes[base_id-1].points.count, "Timing index override changes dimensions")
			}
			table.axes[i] = id
		case "values":
			lexer_ensure(l, table.values.count == 0, "Duplicate table values")
			sizes := [2]int{1, 1}
			for i in 0..<dims {
				if table.axes[i] == 0 { table.axes[i] = liberty_axis(l, imp, kinds[i], t.indices[i]) }
				sizes[i] = db.axes[table.axes[i]-1].points.count
			}
			rows := Lexer{src = transmute([]byte)s.value, filepath = l.filepath}
			if dims < 2 {
				// 1-D libraries use either one vector or one quoted scalar per row.
				liberty_numbers(l, s.value, &imp.samples)
			} else {
				for {
					row := liberty_next_token(&rows); if row.kind == .EOF { break }
					lexer_ensure(l, row.kind == .Quoted, "Expected a quoted NLDM row")
					lexer_ensure(l, liberty_numbers(l, s.value[row.start:row.end], &imp.samples) == sizes[1], "Incorrect NLDM row width")
					sep := liberty_next_token(&rows); if sep.kind == .EOF { break }
					lexer_ensure(l, sep.kind == .Comma, "Expected comma between table rows")
				}
			}
			table.values.count = len(imp.samples)-table.values.first
			lexer_ensure(l, table.values.count == sizes[0]*sizes[1], "Incorrect NLDM sample count")
		}
	}
	lexer_ensure(l, table.values.count > 0, "Missing NLDM table values")
	append(&db.tables, table)
	return len(db.tables)
}

liberty_read_timing :: proc(l: ^Lexer, imp: ^LibertyTimingImport) -> (p: LibertyPendingArc, characterized: bool) {
	for {
		s, ok := liberty_statement(l); if !ok { return }
		if s.group {
			switch s.name {
			case "cell_rise": p.delay[.Rise] = liberty_read_delay_table(l, imp, s.value)
			case "cell_fall": p.delay[.Fall] = liberty_read_delay_table(l, imp, s.value)
			case "rise_transition": p.slew[.Rise] = liberty_read_delay_table(l, imp, s.value)
			case "fall_transition": p.slew[.Fall] = liberty_read_delay_table(l, imp, s.value)
			case: liberty_skip_body(l); continue
			}
			characterized = true
			continue
		}
		switch s.name {
		case "related_pin": p.sources = strings.clone(s.value, imp.scratch)
		case "when": p.condition = strings.clone(s.value, imp.scratch)
		case "mode": p.mode_dependent = true // Requires mode selection, not just pin values.
		case "default_timing": p.default_timing = s.value == "true"
		case "timing_sense":
			switch s.value {
			case "positive_unate": p.sense = .positive_unate
			case "negative_unate": p.sense = .negative_unate
			case "non_unate": p.sense = .non_unate
			case: lexer_panic(l, "Unknown timing_sense")
			}
		case "timing_type":
			switch s.value {
			case "combinational": p.kind = .combinational
			case "combinational_rise": p.kind = .combinational_rise
			case "combinational_fall": p.kind = .combinational_fall
			case "rising_edge": p.kind = .rising_edge
			case "falling_edge": p.kind = .falling_edge
			case "preset": p.kind = .preset
			case "clear": p.kind = .clear
			case: p.kind = .Other
			}
		}
	}
}

liberty_pin_id :: proc(cell: ^LibertyCell, name: string) -> int {
	for pin, i in cell.pins { if pin.name == name { return i } }
	return -1
}

liberty_bind_arcs :: proc(imp: ^LibertyTimingImport, cell: ^LibertyCell) {
	db := imp.db
	for &pin, i in cell.pins {
		pin.logic = liberty_compile_logic(db, cell, pin.function)
		r := pin.arcs
		pin.arcs = {first = len(db.arcs)}
		for p in imp.pending[r.first:][:r.count] {
			arc := p.arc
			arc.to_pin = i
			arc.condition = strings.clone(p.condition)
			arc.guard = liberty_compile_logic(db, cell, p.condition)
			if p.sources == "" { db.unbound_arcs += 1 }
			sources := p.sources
			for source in strings.fields_iterator(&sources) {
				arc.from_pin = liberty_pin_id(cell, source)
				if arc.from_pin < 0 { db.unbound_arcs += 1; continue }
				append(&db.arcs, arc)
				pin.arcs.count += 1
			}
		}
	}
	clear(&imp.pending)
}

// Normalize exactly once, after all library attributes are known. An absent
// capacitance unit is not 1 pF: such a load-dependent query is unavailable.
liberty_normalize_timing :: proc(lib: ^LibertyLibrary, samples: []f64) {
	ps_per_unit := [TimeUnit]f64{.PS_1=1, .PS_10=10, .PS_100=100, .NS_1=1000}
	ps := ps_per_unit[lib.time_unit]
	db := &lib.nldm
	db.samples = make([]f64, len(samples))
	for v, i in samples { db.samples[i] = v * ps }
	for a in db.axes {
		scale := ps if a.kind == .Slew else db.ff_per_cap_unit
		for &v in db.points[a.points.first:][:a.points.count] { v *= scale }
	}
	for &cell in lib.cells { for &p in cell.pins {
		p.capacitance_ff *= db.ff_per_cap_unit
		p.has_capacitance = p.has_capacitance && db.ff_per_cap_unit > 0
	} }
}

// Engine policy (not a Liberty extrapolation rule): interpolate only inside
// the characterized domain. IDs, units and dimensions are bound before here.
liberty_lookup_ps :: proc(db: ^LibertyTimingDB, id: int, input_slew_ps, load_ff: f64) -> (f64, bool) {
	if id <= 0 || id > len(db.tables) { return 0, false }
	t := db.tables[id-1]
	lo, hi: [2]int
	f: [2]f64
	stride := 1
	for axis_id, i in t.axes {
		if axis_id == 0 { break }
		a := db.axes[axis_id-1]
		if a.kind == .Load && db.ff_per_cap_unit == 0 { return 0, false }
		x := input_slew_ps if a.kind == .Slew else load_ff
		v := db.points[a.points.first:][:a.points.count]
		if !(v[0] <= x && x <= v[len(v)-1]) { return 0, false }
		if i == 1 { stride = len(v) }
		left, right := 0, len(v)-1
		for left+1 < right { mid := (left+right)/2; if v[mid] <= x { left = mid } else { right = mid } }
		lo[i], hi[i] = left, right
		if left != right { f[i] = (x-v[left])/(v[right]-v[left]) }
	}
	v := db.samples[t.values.first:][:t.values.count]
	a, b := v[lo[0]*stride+lo[1]], v[lo[0]*stride+hi[1]]
	c, d := v[hi[0]*stride+lo[1]], v[hi[0]*stride+hi[1]]
	return (1-f[0])*((1-f[1])*a+f[1]*b) + f[0]*((1-f[1])*c+f[1]*d), true
}

// Caller binds an arc and chooses the output edge using type/sense. This is
// characterization lookup, not timing graph traversal or default-arc selection.
liberty_arc_delay_slew :: proc(db: ^LibertyTimingDB, arc_id: int, edge: LibertyEdge, input_slew_ps, load_ff: f64, pins: []bool = nil, scratch: []bool = nil) -> (delay_ps, slew_ps: f64, available: bool) {
	if arc_id < 0 || arc_id >= len(db.arcs) { return }
	arc := &db.arcs[arc_id]
	if arc.mode_dependent || arc.kind == .Other { return }
	if arc.condition != "" {
		active, ok := liberty_eval_logic(db, arc.guard, pins, scratch)
		if !ok || !active { return }
	}
	delay, d_ok := liberty_lookup_ps(db, arc.delay[edge], input_slew_ps, load_ff)
	slew, s_ok := liberty_lookup_ps(db, arc.slew[edge], input_slew_ps, load_ff)
	if !d_ok || !s_ok { return }
	return delay, slew, true
}

// R-2020.09, function and when: inversion, XOR, AND (including space), OR,
// in decreasing precedence. Nonnegative operands index the cell's scalar pins.
LibertyLogicOp :: enum i32 { Not = -1, Xor = -2, And = -3, Or = -4, Zero = -5, One = -6 }

liberty_compile_logic :: proc(db: ^LibertyTimingDB, cell: ^LibertyCell, text: string) -> LibertySpan {
	if text == "" { return {} }
	start := len(db.program)
	rest := text
	if !liberty_logic_expr(db, cell, &rest, 1) || strings.trim_space(rest) != "" {
		// Bus selectors and sequential state variables need other binding contexts.
		// Keep their source expression, never replace an unresolved guard with true.
		resize(&db.program, start)
		return {}
	}
	return {start, len(db.program)-start}
}

liberty_logic_expr :: proc(db: ^LibertyTimingDB, cell: ^LibertyCell, rest: ^string, precedence: int) -> bool {
	s := strings.trim_left_space(rest^)
	if s == "" { return false }
	switch s[0] {
	case '!':
		rest^ = s[1:]
		if !liberty_logic_expr(db, cell, rest, 4) { return false }
		append(&db.program, i32(LibertyLogicOp.Not))
	case '(':
		rest^ = s[1:]
		if !liberty_logic_expr(db, cell, rest, 1) { return false }
		s = strings.trim_left_space(rest^)
		if s == "" || s[0] != ')' { return false }
		rest^ = s[1:]
	case:
		n := 0
		for n < len(s) && lexer_is_ident_char(s[n]) { n += 1 }
		if n == 0 { return false }
		switch name := s[:n]; name {
		case "0": append(&db.program, i32(LibertyLogicOp.Zero))
		case "1": append(&db.program, i32(LibertyLogicOp.One))
		case:
			id := liberty_pin_id(cell, name); if id < 0 { return false }
			append(&db.program, i32(id))
		}
		rest^ = s[n:]
	}
	for {
		s = strings.trim_left_space(rest^)
		if s == "" || s[0] == ')' { return true }
		op: LibertyLogicOp
		rank, consume := 0, 1
		switch s[0] {
		case '\'': append(&db.program, i32(LibertyLogicOp.Not)); rest^ = s[1:]; continue
		case '^': op, rank = .Xor, 3
		case '*', '&': op, rank = .And, 2
		case '+', '|': op, rank = .Or, 1
		case:
			if len(s) == len(rest^) { return false }
			op, rank, consume = .And, 2, 0
		}
		if rank < precedence { return true }
		rest^ = s[consume:]
		if !liberty_logic_expr(db, cell, rest, rank+1) { return false }
		append(&db.program, i32(op))
	}
}

// Reuse caller scratch between arcs. program.count entries are always enough.
liberty_eval_logic :: proc(db: ^LibertyTimingDB, program: LibertySpan, pins, scratch: []bool) -> (bool, bool) {
	n := 0
	for code in db.program[program.first:][:program.count] {
		if code >= 0 || code == i32(LibertyLogicOp.Zero) || code == i32(LibertyLogicOp.One) {
			if n >= len(scratch) || int(code) >= len(pins) { return false, false }
			scratch[n] = pins[code] if code >= 0 else code == i32(LibertyLogicOp.One)
			n += 1
		} else {
			#partial switch LibertyLogicOp(code) {
			case .Not: scratch[n-1] = !scratch[n-1]
			case .And: n -= 1; scratch[n-1] = scratch[n-1] && scratch[n]
			case .Or: n -= 1; scratch[n-1] = scratch[n-1] || scratch[n]
			case .Xor: n -= 1; scratch[n-1] = scratch[n-1] != scratch[n]
			}
		}
	}
	if n != 1 { return false, false }
	return scratch[0], true
}
