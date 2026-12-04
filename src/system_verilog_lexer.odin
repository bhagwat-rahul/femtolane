/*
Due to system verilog's C like nature we need to preprocess it as well since it can have includes, def's etc.
So the flow is (fused preprocess + lex) -> parse -> elaborate -> lower to world level IR -> bitbang (lower to bit level IR) -> lower to graph (XMG, MIG, AIG)
Each IR may have different optimization opportunities, and some places may have opt opportunities for different objectives and different parts of the flow. Fusing preproc/lex is fine since there aren't really and opt opportunities there and sv pre-proc is pretty thin anyway so let's go fast there
Therefore we are writing this ourselves instead of using slang to discover all the opt opportunities in the preproc through elaborate layer
*/

package main

import "core:fmt"
import "core:mem"
import "core:os"

SystemVerilogDatabase :: struct {
	current_module: ^SVModule,
	modules:        [dynamic]SVModule,
	timescale:      SVTimeScales,
}

SVTimeScales :: enum {}

SVModule :: struct {
	name:       string,
	interfaces: [dynamic]SVInterface,
}

SVInterface :: struct {}

system_verilog_lexer :: proc(filepath: string, allocator: mem.Allocator) {
	data, err := os.read_entire_file_from_path(filepath, allocator)
	ensure(err == nil, fmt.tprint("Error reading system verilog file", err))

	l := Lexer {
		filepath = filepath,
		src      = data,
		idx      = 0,
		newlines = 0,
	}

	for {
		token := sv_next_token(&l)
		text := string(l.src[token.start:token.end])
		switch token.kind {
		case .EOF: return
		case .Directive: sv_handle_compiler_directive(&l, text[1:])
		case .Ident: sv_lexer_handle_ident(&l, text)
		case .Escaped_Ident, .Symbol: lexer_panic(&l, fmt.tprint("Unhandled SV token", text))
		}
	}
}

SVTokenKind :: enum { EOF, Directive, Ident, Escaped_Ident, Symbol }
SVToken :: struct { kind: SVTokenKind, start, end: int }

sv_next_token :: proc(l: ^Lexer) -> SVToken {
	lexer_skip_c_trivia(l)
	start := l.idx
	if start == len(l.src) { return {.EOF, start, start} }
	c := lexer_peek(l)
	kind: SVTokenKind
	if c == BACKTICK {
		kind = .Directive
		lexer_advance(l)
		lexer_scan_ident(l)
	} else if lexer_is_ident_start(c) || c == ESCAPE_SYMBOL {
		kind = .Escaped_Ident if c == ESCAPE_SYMBOL else .Ident
		lexer_scan_ident(l)
	} else {
		kind = .Symbol
		lexer_advance(l)
	}
	return {kind, start, l.idx}
}

sv_handle_compiler_directive :: proc(l: ^Lexer, directive: string) {
	switch directive {
	case "__FILE__": // expand to filename
	case "__LINE__": // expand to line in file
	case "begin_keywords", "end_keywords": // specify which version of verilog the module/construct following this supports, model as enum
	case "celldefine", "endcelldefine": // tag a module as cell module (resetall includes effects of endcelldefine and celldefine/endcelldefine maybe used independently)
	case "default_nettype": // what net created for implicit declarations (`default nettype_none/uwire, etc.)
	case "define", "undef", "undefineall": // define something & friends, unaffected by `resetall
	case "ifdef", "else", "elsif", "endif", "ifndef": // conditionally include something
	case "include": // insert entire contents of source file into another file during compilation
	case "line": // linenum
	case "unconnected_drive", "nounconnected_drive": // all unconnected ports between these directives pulled up or down instead of defaults
	case "pragma": // alters source, pragma expression syntax
	case "resetall": // all compiler dir's set to default vals
	case "timescale": // set timescale (timescale time_unit/time_precision eg `timescale 1ns / 1ps)
	case: lexer_panic(l, fmt.tprint("Unkown compiler directive", directive))
	}
}

sv_lexer_handle_ident :: proc(l: ^Lexer, ident: string) {
	switch ident {
	case "module":
	case "endmodule":
	case "wire":
	case "reg":
	case "logic":
	case: lexer_panic(l, fmt.tprint("Unhandled identifier", ident))
	}
}

sv_lex_number_literal :: proc() {  }
