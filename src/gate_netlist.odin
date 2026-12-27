/*
# Femtolane Lexer
Fast, single-pass 'lexer' to convert verilog netlists into a hypergraph of nets representation.
We only care about the ASIC synthesizable gate level RTL version of verilog since this will process things after they have gone through a yosys style frontend.
This representation will then directly be used along with sdc timing constraints, etc. to do floorplan, place and route for a digital ASIC.
We want this internal graph representation to be fully GUI viewable and debuggable, so things map to their source files using attributes from the netlist.
This has to be performant, not just in runtime but in the way that we represent this graph since that is what will be read from millions++ of times for PnR.
*/

package main

import "core:fmt"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:strconv"
import "file_picker"

// IDs for fast lookup
CellID :: distinct u32
InstanceID :: distinct u32
PinID :: distinct u32
CellPinID :: distinct u32
NetID :: distinct u32
NetConstant :: enum u8 { None, Zero, One, X, Z }

CellHashMap :: map[string]CellID
InstanceHashMap :: map[string]InstanceID
NetHashMap :: map[string]NetID

ModulePort :: struct {
	name:      string,
	direction: enum {
		Input,
		Output,
		Inout,
	},
	net:       NetID,
}

// Pins are consecutive within each instance. Only net traversal needs a permutation.
NetlistConnectivity :: struct {
	instance_cell:        []CellID,
	instance_pin_offsets: []u32,
	pin_instance:         []InstanceID,
	pin_cell_pin:         []CellPinID,
	pin_net:              []NetID,
	net_pin_offsets:      []u32,
	net_pins:             []PinID,
}

NetlistHyperGraph :: struct {
	connectivity:      NetlistConnectivity,
	module_name:       string,
	ports:             []ModulePort,
	instance_names:    []string,
	nets:              []string, // Literal pins have distinct NetIDs but no name.
	constants:         []NetConstant, // Indexed by final NetID, independent of physical connectivity.
	instance_hash_map: InstanceHashMap,
	net_hash_map:      NetHashMap,
}

NetlistBuilder :: struct {
	using graph:   NetlistHyperGraph,
	cell_hash_map: CellHashMap,
	macros:        []LefMacro,
	inst_names:    [dynamic]string,
	cells:         [dynamic]CellID,
	first_pins:    [dynamic]u32,
	pin_instances: [dynamic]InstanceID,
	cell_pins:     [dynamic]CellPinID,
	pin_nets:      [dynamic]NetID,
	names:         [dynamic]string,
	module_ports:  [dynamic]ModulePort,
	buses:         map[string]struct {
		first:       NetID,
		left, right: int,
	},
	aliases:       [dynamic][2]NetID,
	drivers:       [dynamic]struct { net: NetID, value: NetConstant },
}

KEYWORD_ASSIGN :: "assign"
KEYWORD_MODULE :: "module"
KEYWORD_ENDMODULE :: "endmodule"
KEYWORD_INPUT :: "input"
KEYWORD_OUTPUT :: "output"
KEYWORD_INOUT :: "inout"
KEYWORD_WIRE :: "wire"
KEYWORD_REG :: "reg"

// Main lexer function to single pass lex -> convert netlist to hypergraph,
// use slices instead of allocating a scratch buf and the byte_idx always goes ahead by the amount of bytes we just consumed to identify a token
// That is what makes this 'single pass' and O(n) where n = len(src_bytes)
// also use lookup-tables instead of branch heavy code for predictable memacc's
netlist_read_gate_netlist_build_hypergraph :: proc(
	gate_netlist_path: string,
	macros: []LefMacro,
	lex_graph_arena_allocator: mem.Allocator,
) -> (
	hgr: NetlistHyperGraph,
	diagnostic: string,
) {
	resolved_gate_netlist_path := gate_netlist_path
	if len(resolved_gate_netlist_path) == 0 {
		fmt.println("Please select a gate-level verilog netlist file")
		file_picker_request := file_picker.File_Picker_Request {
			mode  = .Open_File,
			title = "Select Gate-Level Netlist",
		}
		resolved_gate_netlist_path = file_picker.pick_path(file_picker_request)
	}
	ensure(len(resolved_gate_netlist_path) > 0, "Program terminated as you did not select a file to lexgraph")
	data, err := os.read_entire_file_from_path(resolved_gate_netlist_path, lex_graph_arena_allocator)
	ensure(err == nil, fmt.tprintln("FileReadError:", err))
	l: Lexer = {
		filepath = resolved_gate_netlist_path,
		src      = data,
		idx      = 0,
	} // gl netlist data, start from byte 0

	scratch: virtual.Arena
	ensure(virtual.arena_init_growing(&scratch) == nil)
	defer virtual.arena_destroy(&scratch)
	context.allocator = virtual.arena_allocator(&scratch)
	b := NetlistBuilder {
		macros        = macros,
		cell_hash_map = make(CellHashMap, len(macros)),
	}
	estimated_count := len(data) / 100
	estimated_nets := len(data) / 80
	b.instance_hash_map = make(InstanceHashMap, estimated_count, lex_graph_arena_allocator)
	b.net_hash_map = make(NetHashMap, estimated_nets, lex_graph_arena_allocator)
	// These arrays back the returned slices and must outlive the scratch arena.
	estimated_pins := estimated_count * 4
	b.inst_names = make([dynamic]string, 0, estimated_count, lex_graph_arena_allocator)
	b.cells = make([dynamic]CellID, 0, estimated_count, lex_graph_arena_allocator)
	b.first_pins = make([dynamic]u32, 0, estimated_count + 1, lex_graph_arena_allocator)
	b.pin_instances = make([dynamic]InstanceID, 0, estimated_pins, lex_graph_arena_allocator)
	b.cell_pins = make([dynamic]CellPinID, 0, estimated_pins, lex_graph_arena_allocator)
	b.pin_nets = make([dynamic]NetID, 0, estimated_pins, lex_graph_arena_allocator)
	b.names = make([dynamic]string, 0, estimated_nets, lex_graph_arena_allocator)
	b.module_ports = make([dynamic]ModulePort, lex_graph_arena_allocator)
	seen_pins: map[string]bool
	for &macro, i in macros {
		if macro.name in b.cell_hash_map { return {}, fmt.tprintf("Duplicate LEF macro %q", macro.name) }
		b.cell_hash_map[macro.name] = CellID(i)
		clear(&seen_pins)
		for &pin in macro.pins {
			if pin.name in seen_pins { return {}, fmt.tprintf("Duplicate LEF pin %s.%s", macro.name, pin.name) }
			seen_pins[pin.name] = true
		}
	}

	// NOTE(rahul): this loop never changes idx only handler functions do
	for l.idx < len(l.src) {
		byte := lexer_peek(&l)

		switch byte {
		case SLASH, NEWLINE, NEWLINE_CARRIAGE_RETURN, WHITESPACE, WHITESPACE_TAB:
			lexer_skip_c_trivia(&l)
			lexer_ensure(&l, lexer_peek(&l) != SLASH, "Expected a comment")
		case LPAREN:
			lexer_ensure(&l, lexer_peek(&l, 1) == ASTERISK, "Invalid attribute")
			check_for_and_handle_attribute(&l)
		case: if msg := handle_ident(&l, &b, lex_graph_arena_allocator); msg != "" { return {}, msg }
		}
	}

	return build_hypergraph(&b, lex_graph_arena_allocator)
}

handle_ident :: proc(l: ^Lexer, b: ^NetlistBuilder, arena_alloc: mem.Allocator) -> string {
	ident := lexer_scan_ident(l)
	lexer_skip_c_trivia(l)
	switch ident {
	case KEYWORD_ASSIGN: return handle_assign_statement(l, b)
	case KEYWORD_MODULE: handle_module_statement(l, b)
	case KEYWORD_ENDMODULE:
	case KEYWORD_WIRE, KEYWORD_REG, KEYWORD_INPUT, KEYWORD_OUTPUT, KEYWORD_INOUT: handle_net_creation(l, b, ident, arena_alloc)
	case: return handle_instantiation(l, b, ident)
	}
	return ""
}

handle_module_statement :: proc(l: ^Lexer, b: ^NetlistBuilder) {
	lexer_ensure(l, b.module_name == "", "Expected one flattened module")
	b.module_name = lexer_scan_ident(l)
	// Yosys repeats the port declarations in the module body.
	for lexer_peek(l) != SEMICOLON { lexer_advance(l) }
	lexer_consume(l, SEMICOLON)
}

handle_assign_statement :: proc(l: ^Lexer, b: ^NetlistBuilder) -> string {
	lhs, width, msg := netlist_parse_net_reference(l, b)
	if msg != "" { return msg }
	lexer_skip_c_trivia(l)
	if lexer_peek(l) != EQUAL { return fmt.tprintf("%s:%d: expected a net assignment", l.filepath, l.newlines+1) }
	lexer_consume(l, EQUAL)
	lexer_skip_c_trivia(l)
	if lexer_is_digit(lexer_peek(l)) || lexer_peek(l) == SINGLE_QUOTE {
		if err := netlist_read_constant(l, b, lhs, width); err != "" { return err }
	} else {
		rhs, rhs_width, err := netlist_parse_net_reference(l, b)
		if err != "" { return err }
		if width != rhs_width { return fmt.tprintf("%s:%d: expected equal-width net aliases", l.filepath, l.newlines+1) }
		for i in 0 ..< width { append(&b.aliases, [2]NetID{lhs + NetID(i), rhs + NetID(i)}) }
	}
	lexer_skip_c_trivia(l)
	if lexer_peek(l) != SEMICOLON { return fmt.tprintf("%s:%d: unsupported assignment expression", l.filepath, l.newlines+1) }
	lexer_consume(l, SEMICOLON)
	return ""
}

// TODO(rahul): map attributes to source lines on the following statement or pin connection.
check_for_and_handle_attribute :: proc(l: ^Lexer) {
	for lexer_peek(l) == LPAREN && lexer_peek(l, 1) == ASTERISK {
		lexer_advance(l, 2)
		for {
			lexer_skip_c_trivia(l)
			lexer_ensure(l, l.idx < len(l.src), "Unterminated Verilog attribute")
			if lexer_peek(l) == ASTERISK && lexer_peek(l, 1) == RPAREN { break }
			if lexer_peek(l) == DOUBLE_QUOTE {
				lexer_advance(l)
				for lexer_peek(l) != DOUBLE_QUOTE {
					if lexer_peek(l) == ESCAPE_SYMBOL { lexer_advance(l) }
					lexer_advance(l)
				}
			}
			lexer_advance(l)
		}
		lexer_advance(l, 2)
		lexer_skip_c_trivia(l)
	}
}

parse_bus :: proc(l: ^Lexer) -> (left, right: int) {
	parse_index :: proc(l: ^Lexer) -> (value: int) {
		lexer_ensure(l, lexer_is_digit(lexer_peek(l)), "Expected a bit index")
		for lexer_is_digit(lexer_peek(l)) {
			value = value * 10 + int(lexer_peek(l) - '0')
			lexer_advance(l)
		}
		return
	}
	lexer_consume(l, L_SQUARE_BRACKET)
	lexer_skip_c_trivia(l)
	left = parse_index(l)
	lexer_skip_c_trivia(l)
	right = left
	if lexer_peek(l) == COLON {
		lexer_consume(l, COLON)
		lexer_skip_c_trivia(l)
		right = parse_index(l)
		lexer_skip_c_trivia(l)
	}
	lexer_consume(l, R_SQUARE_BRACKET)
	return
}

// Simple names have the same identity with or without an escape. Terminate
// other escapes canonically so \a[0]  and a[0] (and their selects) stay distinct.
netlist_scan_name :: proc(l: ^Lexer, a: mem.Allocator) -> string {
	start := l.idx
	name := lexer_scan_ident(l)
	if l.src[start] != ESCAPE_SYMBOL { return name }
	simple := len(name) > 0 && lexer_is_ident_start(name[0])
	for c in transmute([]byte)name { if !lexer_is_ident_char(c) { simple = false; break } }
	if simple { return name }
	if lexer_peek(l) == WHITESPACE { return string(l.src[start:l.idx+1]) }
	return fmt.aprintf("\\%s ", name, allocator = a)
}

netlist_get_or_create_net :: proc(b: ^NetlistBuilder, name: string) -> NetID {
	if id, ok := b.net_hash_map[name]; ok { return id }
	id := NetID(len(b.names))
	b.net_hash_map[name] = id
	append(&b.names, name)
	return id
}

handle_net_creation :: proc(l: ^Lexer, b: ^NetlistBuilder, kind: string, arena_alloc: mem.Allocator) {
	vector := lexer_peek(l) == L_SQUARE_BRACKET
	left, right := 0, 0
	if vector { left, right = parse_bus(l) }
	for {
		lexer_skip_c_trivia(l)
		name := netlist_scan_name(l, arena_alloc)
		first := NetID(0)
		if vector {
			bus, exists := b.buses[name]
			if !exists {
				bus = {NetID(len(b.names)), left, right}
				b.buses[name] = bus
				step := 1 if left < right else -1
				for i in 0 ..= abs(right - left) {
					bit := fmt.aprintf("%s[%d]", name, left + i * step, allocator = arena_alloc)
					id := netlist_get_or_create_net(b, bit)
					lexer_ensure(l, id == bus.first + NetID(i), "Conflicting bit name")
				}
			}
			lexer_ensure(l, bus.left == left && bus.right == right, "Inconsistent bus declaration")
			first = bus.first
		} else {
			first = netlist_get_or_create_net(b, name)
		}
		if kind != "wire" && kind != "reg" {
			for i in 0 ..= abs(right - left) {
				id := first + NetID(i)
				port := ModulePort {
					name = b.names[id],
					net  = id,
				}
				switch kind {
				case "input": port.direction = .Input
				case "output": port.direction = .Output
				case "inout": port.direction = .Inout
				}
				append(&b.module_ports, port)
			}
		}
		lexer_skip_c_trivia(l)
		if lexer_peek(l) != COMMA { break }
		lexer_consume(l, COMMA)
	}
	lexer_consume(l, SEMICOLON)
}

// A scalar, bus, or part select occupies a contiguous run of temporary IDs in declaration order.
netlist_parse_net_reference :: proc(l: ^Lexer, b: ^NetlistBuilder) -> (first: NetID, width: int, msg: string) {
	if !lexer_is_ident_start(lexer_peek(l)) && lexer_peek(l) != ESCAPE_SYMBOL {
		return 0, 0, fmt.tprintf("%s:%d: expected a net reference", l.filepath, l.newlines+1)
	}
	name := netlist_scan_name(l, b.names.allocator)
	bus, vector := b.buses[name]
	if !vector { return netlist_get_or_create_net(b, name), 1, "" }
	lexer_skip_c_trivia(l)
	left, right := bus.left, bus.right
	if lexer_peek(l) == L_SQUARE_BRACKET { left, right = parse_bus(l) }
	lo, hi := min(bus.left, bus.right), max(bus.left, bus.right)
	lexer_ensure(l, min(left, right) >= lo && max(left, right) <= hi, "Bit select outside bus")
	lexer_ensure(l, left == right || (left < right) == (bus.left < bus.right), "Reversed part select")
	return bus.first + NetID(abs(left - bus.left)), abs(right - left) + 1, ""
}

// Decode from the least significant end. Only the destination width costs
// storage, even for very wide literals. Unsigned extension happens after sizing.
netlist_read_constant :: proc(l: ^Lexer, b: ^NetlistBuilder, first: NetID, width: int) -> string {
	digit :: proc(c: byte) -> (value: byte, state: NetConstant) {
		switch c {
		case '0'..='9': return c-'0', .Zero
		case 'a'..='f': return c-'a'+10, .Zero
		case 'A'..='F': return c-'A'+10, .Zero
		case 'x', 'X': return 0, .X
		case 'z', 'Z', '?': return 0, .Z
		}
		return 0, .None
	}
	start := l.idx
	for lexer_is_digit(lexer_peek(l)) || lexer_peek(l) == '_' { lexer_advance(l) }
	size := string(l.src[start:l.idx])
	bits, stride := 1, 1
	fill := false
	if lexer_peek(l) == SINGLE_QUOTE {
		lexer_advance(l)
		if size == "" {
			fill = true // SystemVerilog '0, '1, 'x, 'z
			bits = width
		} else {
			n, ok := strconv.parse_int(size, 10)
			if !ok || n <= 0 { return fmt.tprintf("%s:%d: invalid constant width", l.filepath, l.newlines+1) }
			switch lexer_peek(l) {
			case 'b', 'B': stride = 1
			case 'h', 'H': stride = 4
			case: return fmt.tprintf("%s:%d: expected a binary or hexadecimal constant", l.filepath, l.newlines+1)
			}
			bits = n
			lexer_advance(l)
			lexer_skip_c_trivia(l)
		}
		start = l.idx
		for lexer_is_ident_char(lexer_peek(l)) || lexer_peek(l) == '?' {
			c := lexer_peek(l)
			if c != '_' || l.idx == start {
				v, state := digit(c)
				if state == .None || stride == 1 && v > 1 {
					return fmt.tprintf("%s:%d: invalid constant digit %c", l.filepath, l.newlines+1, c)
				}
			}
			lexer_advance(l)
		}
		if start == l.idx || fill && (l.idx-start != 1 || l.src[start] == '?') {
			return fmt.tprintf("%s:%d: invalid constant", l.filepath, l.newlines+1)
		}
	} else if size != "0" && size != "1" {
		return fmt.tprintf("%s:%d: expected 0, 1 or a sized constant", l.filepath, l.newlines+1)
	}
	v, pad := digit(l.src[start])
	if fill && v == 1 { pad = .One }
	j := l.idx
	state := pad
	for i in 0..<width {
		value := NetConstant.Zero
		if i < bits {
			if i % stride == 0 {
				for j > start && l.src[j-1] == '_' { j -= 1 }
				v, state = 0, pad
				if j > start { j -= 1; v, state = digit(l.src[j]) }
			}
			value = .One if v & 1 != 0 else state
			v >>= 1
		}
		append(&b.drivers, {first + NetID(width-1-i), value})
	}
	return ""
}

handle_instantiation :: proc(l: ^Lexer, b: ^NetlistBuilder, cell_name: string) -> string {
	name := lexer_scan_ident(l)
	cell, exists := b.cell_hash_map[cell_name]
	if !exists { return fmt.tprintf("%s:%d: missing LEF macro %q for instance %q", l.filepath, l.newlines + 1, cell_name, name) }
	instance := InstanceID(len(b.cells))
	b.instance_hash_map[name] = instance
	append(&b.inst_names, name)
	append(&b.cells, cell)
	append(&b.first_pins, u32(len(b.pin_nets)))
	ports := b.macros[cell].pins
	lexer_skip_c_trivia(l)
	lexer_consume(l, LPAREN)
	lexer_skip_c_trivia(l)
	for lexer_peek(l) != RPAREN {
		check_for_and_handle_attribute(l)
		lexer_consume(l, DOT)
		lexer_skip_c_trivia(l)
		pin := lexer_scan_ident(l)
		index := 0
		for index < len(ports) && ports[index].name != pin { index += 1 }
		if index ==
		   len(ports) { return fmt.tprintf("%s:%d: missing LEF pin %s.%s for instance %q", l.filepath, l.newlines + 1, cell_name, pin, name) }
		lexer_skip_c_trivia(l)
		lexer_consume(l, LPAREN)
		lexer_skip_c_trivia(l)
		if lexer_peek(l) != RPAREN {
			id: NetID
			if lexer_is_digit(lexer_peek(l)) || lexer_peek(l) == SINGLE_QUOTE {
				id = NetID(len(b.names))
				append(&b.names, "")
				if err := netlist_read_constant(l, b, id, 1); err != "" { return err }
			} else {
				net, width, err := netlist_parse_net_reference(l, b)
				if err != "" { return err }
				if width != 1 { return fmt.tprintf("%s:%d: expected a scalar cell pin", l.filepath, l.newlines+1) }
				id = net
			}
			append(&b.pin_instances, instance)
			append(&b.cell_pins, CellPinID(index))
			append(&b.pin_nets, id)
			lexer_skip_c_trivia(l)
			if lexer_peek(l) != RPAREN { return fmt.tprintf("%s:%d: unsupported pin expression", l.filepath, l.newlines+1) }
		}
		lexer_consume(l, RPAREN)
		lexer_skip_c_trivia(l)
		if lexer_peek(l) != COMMA { break }
		lexer_consume(l, COMMA)
		lexer_skip_c_trivia(l)
	}
	lexer_consume(l, RPAREN)
	lexer_skip_c_trivia(l)
	lexer_consume(l, SEMICOLON)
	return ""
}

// A self-parent is the temporary representative. Skip every other ancestor on the way up.
netlist_find_alias_root :: proc(parents: []NetID, id: NetID) -> NetID {
	n := id
	for parents[n] != n {
		parents[n] = parents[parents[n]]
		n = parents[n]
	}
	return n
}

// Assigns can follow their users. Keep declaration IDs stable until all slices have been parsed.
merge_net_aliases :: proc(b: ^NetlistBuilder) {
	if len(b.aliases) == 0 { return }
	parents := make([]NetID, len(b.names))
	ranks := make([]u8, len(b.names))
	for &parent, i in parents { parent = NetID(i) }
	for pair in b.aliases {
		x := netlist_find_alias_root(parents, pair[0])
		y := netlist_find_alias_root(parents, pair[1])
		if x == y { continue }
		if ranks[x] < ranks[y] { x, y = y, x }
		parents[y] = x
		if ranks[x] == ranks[y] { ranks[x] += 1 }
	}

	// Compact names in first-seen order. Zero denotes a group without an ID yet.
	root_id_plus_one := make([]NetID, len(b.names))
	canonical := make([]NetID, len(b.names))
	count := 0
	for name, i in b.names {
		root := netlist_find_alias_root(parents, NetID(i))
		if root_id_plus_one[root] == 0 {
			b.names[count] = name
			count += 1
			root_id_plus_one[root] = NetID(count)
		}
		canonical[i] = root_id_plus_one[root] - 1
		if name != "" && canonical[i] != NetID(i) { b.net_hash_map[name] = canonical[i] }
	}
	resize(&b.names, count)
	for &port in b.module_ports { port.net = canonical[port.net] }
	for &net in b.pin_nets { net = canonical[net] }
	for &driver in b.drivers { driver.net = canonical[driver.net] }
}

build_hypergraph :: proc(b: ^NetlistBuilder, a: mem.Allocator) -> (NetlistHyperGraph, string) {
	merge_net_aliases(b)
	b.constants = make([]NetConstant, len(b.names), a)
	for driver in b.drivers {
		if old := b.constants[driver.net]; old != .None && old != driver.value {
			return {}, fmt.tprintf("Conflicting constant drivers on net %q", b.names[driver.net])
		}
		b.constants[driver.net] = driver.value
	}
	append(&b.first_pins, u32(len(b.pin_nets)))
	b.nets = b.names[:]
	b.ports = b.module_ports[:]
	b.instance_names = b.inst_names[:]
	c := &b.connectivity
	c.instance_cell = b.cells[:]
	c.instance_pin_offsets = b.first_pins[:]
	c.pin_instance = b.pin_instances[:]
	c.pin_cell_pin = b.cell_pins[:]
	c.pin_net = b.pin_nets[:]
	c.net_pin_offsets, c.net_pins = build_net_pin_ranges(c.pin_net, len(b.nets), a)
	return b.graph, ""
}

build_net_pin_ranges :: proc(pin_net: []NetID, net_count: int, allocator: mem.Allocator) -> (offsets: []u32, pins: []PinID) {
	ensure(u64(len(pin_net)) <= u64(max(u32)), "Pin count exceeds 32-bit offsets")
	offsets = make([]u32, net_count + 1, allocator)
	pins = make([]PinID, len(pin_net), allocator)
	for net in pin_net { offsets[net] += 1 }
	for i in 0 ..< net_count { offsets[i + 1] += offsets[i] }
	// Scatter backwards so each end offset becomes its start, preserving pin order without a cursor array.
	#reverse for net, i in pin_net {
		offsets[net] -= 1
		pins[offsets[net]] = PinID(i)
	}
	return
}
