package test_system_verilog

import main "../../src"
import "../common"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
test_sv_token_stream :: proc(t: ^testing.T) {
	source := "`resetall /*a*//*b*/wire/\\escaped.name 8'shF0 >>>= '0 1.5e-3 \"`NOT_A_MACRO\"\nassign y=a>>2; a+-b |-> c|-d ==?x // eof"
	l := main.SVFrame {
		l = {src = transmute([]byte)source},
	}
	expected := [?]struct {
		kind: main.SVTokenKind,
		text: string,
	} {
		{.Directive, "`resetall"},
		{.Ident, "wire"},
		{.Slash, "/"},
		{.Escaped_Ident, "\\escaped.name"},
		{.Number, "8'shF0"},
		{.AshrEq, ">>>="},
		{.Number, "'0"},
		{.Number, "1.5e-3"},
		{.String, "\"`NOT_A_MACRO\""},
		{.Newline, "\n"},
		{.Ident, "assign"},
		{.Ident, "y"},
		{.Assign, "="},
		{.Ident, "a"},
		{.Shr, ">>"},
		{.Number, "2"},
		{.Semicolon, ";"},
		{.Ident, "a"},
		{.Plus, "+"},
		{.Minus, "-"},
		{.Ident, "b"},
		{.PipeArrow, "|->"},
		{.Ident, "c"},
		{.Or, "|"},
		{.Minus, "-"},
		{.Ident, "d"},
		{.WildEq, "==?"},
		{.Ident, "x"},
		{.EOF, ""},
		{.EOF, ""},
	}
	for want in expected {
		token := main.sv_raw_token(&l)
		testing.expect_value(t, token.kind, want.kind)
		testing.expect_value(t, string(l.src[token.start:token.end]), want.text)
	}
}

@(test)
test_sv_compilation_unit :: proc(t: ^testing.T) {
	arena: virtual.Arena
	a := common.create_arena_allocator(&arena)
	defer virtual.arena_destroy(&arena)
	dir, err := os.make_directory_temp("", "sv-unit", a)
	ensure(err == nil)
	defer os.remove_all(dir)
	first, _ := os.join_path({dir, "first.sv"}, a)
	second, _ := os.join_path({dir, "second.sv"}, a)
	inc, _ := os.join_path({dir, "headers"}, a)
	ensure(os.make_directory(inc) == nil)
	header, _ := os.join_path({inc, "width.svh"}, a)
	defs := "`ifndef INCLUDED\n`define INCLUDED\n`include \"width.svh\"\n`define W 13\n`endif\n"
	ensure(os.write_entire_file_from_bytes(header, transmute([]byte)defs) == nil)
	setup := "`include \"width.svh\" // guarded self-include\n`define WIDTH `W /*multi\nline*/ + \\\r\n2\nmodule"
	ensure(os.write_entire_file_from_bytes(first, transmute([]byte)setup) == nil)
	use := "`ifdef NO\n`include \"missing.svh\"\n`ifdef W\n`undef W\n`endif\n`elsif INCLUDED\nadder #( `WIDTH );\n`else `BAD `endif\n`undef W\n`ifndef W endmodule `endif"
	pp := main.SVPreprocessor {
		files        = {first, second},
		arena        = a,
		include_dirs = {inc},
	}
	// The second root doesn't exist when we pull the first token.
	testing.expect_value(t, main.sv_text(&pp, main.sv_next_token(&pp)), "module")
	ensure(os.write_entire_file_from_bytes(second, transmute([]byte)use) == nil)
	expected := [?]string{"adder", "#", "(", "13", "+", "2", ")", ";", "endmodule"}
	for want in expected {
		token := main.sv_next_token(&pp)
		if !testing.expect_value(t, main.sv_text(&pp, token), want) { return }
		if want == "13" {
			testing.expect(t, pp.sources[token.source].path == header && token.start == strings.index(defs, "13"))
			inner := pp.expansions[token.origin - 1]
			outer := pp.expansions[inner.origin - 1]
			testing.expect(t, pp.sources[inner.source].path == first && inner.start == strings.index(setup, "`W "))
			testing.expect(t, pp.sources[outer.source].path == second && outer.start == strings.index(use, "`WIDTH"))
		}
	}
	testing.expect(t, main.sv_next_token(&pp).kind == .EOF && main.sv_next_token(&pp).kind == .EOF)
	fresh := main.SVPreprocessor {
		files = {second},
		arena = a,
	}
	bad := main.sv_next_token(&fresh)
	testing.expect(t, bad.kind == .Invalid && main.sv_text(&fresh, bad) == "`BAD" && strings.contains(fresh.error, "unknown macro"))
	testing.expect(t, main.sv_next_token(&fresh) == bad)
}
