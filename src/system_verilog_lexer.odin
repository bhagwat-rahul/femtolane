// Only lexing and preprocessing are fused. Parsing, elaboration and lowering
// to word and bit-level IR consume the resulting stream in separate stages.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"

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

SVTokenKind :: enum u8 {
	EOF,
	Invalid,
	Newline,
	Directive,
	Ident,
	Escaped_Ident,
	Number,
	String,
	Symbol, // unclassified byte
	// Simple delimiters use their source byte as their token kind.
	LParen = LPAREN, RParen = RPAREN, Comma = COMMA, Semicolon = SEMICOLON, Question = '?',
	LBracket = L_SQUARE_BRACKET, RBracket = R_SQUARE_BRACKET, LBrace = LCURLY, RBrace = RCURLY,
	Tick = SINGLE_QUOTE,
	Dot = 128, DotStar, Colon, Scope, ColonEq, ColonSlash, Hash, DoubleHash, HashMinusHash, HashEqHash, At, DoubleAt,
	Plus, Minus, Star, Slash, Percent, Power, Inc, Dec, PlusColon, MinusColon,
	PlusEq, MinusEq, StarEq, SlashEq, PercentEq, Assign, Eq, Ne, CaseEq, CaseNe, WildEq, WildNe,
	Lt, Le, Gt, Ge, Shl, Shr, Ashl, Ashr, ShlEq, ShrEq, AshlEq, AshrEq,
	Not, Tilde, And, Or, Xor, Nand, Nor, Xnor, AndEq, OrEq, XorEq, LogicAnd, LogicOr, TripleAnd,
	Arrow, NonblockingArrow, FatArrow, StarArrow, BidirectionalArrow, PipeArrow, PipeFatArrow,
}
SVToken :: struct {
	start, end:     int, // byte range in sources[source], even inside a macro
	source, origin: u32, // origin == 0 for file text; otherwise expansions[origin-1]
	kind:           SVTokenKind,
}
SVFrame :: struct {
	using l:        Lexer,
	source, origin: u32,
}

sv_eol :: #force_inline proc(c: byte) -> bool { return c == '\n' || c == '\r' }

sv_take :: #force_inline proc(l: ^Lexer, c: byte) -> bool {
	if lexer_peek(l) != c { return false }
	l.idx += 1
	return true
}

// IEEE 1800-2023 §§5, 22.5. Keep physical spans; only a replacement list
// treats backslash-newline as whitespace. Newlines delimit directive operands.
sv_raw_token :: proc(f: ^SVFrame, replacement := false) -> SVToken {
	l := &f.l
	for {
		start := l.idx
		c := lexer_peek(l)
		kind := SVTokenKind.Symbol
		if start == len(l.src) { return {start, start, f.source, f.origin, .EOF} }
		l.idx += 1
		n := lexer_peek(l)
		switch {
		case c == ' ' || c == '\t' || c == '\f' || c == '\v': continue
		case sv_eol(c):
			if c == '\r' && n == '\n' { l.idx += 1 }
			kind = .Newline
		case c == '/' && n == '/':
			for l.idx < len(l.src) && !sv_eol(lexer_peek(l)) {
				if replacement && lexer_peek(l) == '\\' && sv_eol(lexer_peek(l, 1)) { break }
				l.idx += 1
			}
			continue
		case c == '/' && n == '*':
			l.idx += 1
			for l.idx < len(l.src) && !(lexer_peek(l) == '*' && lexer_peek(l, 1) == '/') { l.idx += 1 }
			if l.idx < len(l.src) { l.idx += 2; continue }
			kind = .Invalid
		case replacement && c == '\\' && sv_eol(n):
			l.idx += 1
			if n == '\r' && lexer_peek(l) == '\n' { l.idx += 1 }
			continue
		case c == '\\':
			for l.idx < len(l.src) && lexer_peek(l) > ' ' { l.idx += 1 }
			kind = .Escaped_Ident
		case c == '"':
			kind = .Invalid
			for l.idx < len(l.src) && !sv_eol(lexer_peek(l)) {
				b := lexer_peek(l); l.idx += 1
				if b == '"' { kind = .String; break }
				if b == '\\' && l.idx < len(l.src) {
					if lexer_peek(l) == '\r' && lexer_peek(l, 1) == '\n' { l.idx += 1 }
					l.idx += 1
				}
			}
		case lexer_is_ident_start(c) || c == '$' || c == '`':
			kind = .Directive if c == '`' else .Ident
			for lexer_is_ident_char(lexer_peek(l)) { l.idx += 1 }
		case lexer_is_digit(c) || c == '\'':
			kind = .Tick
			if lexer_is_digit(c) {
				kind = .Number
				for lexer_is_digit(lexer_peek(l)) || lexer_peek(l) == '_' { l.idx += 1 }
				if lexer_peek(l) == '.' && lexer_is_digit(lexer_peek(l, 1)) {
					l.idx += 1
					for lexer_is_digit(lexer_peek(l)) || lexer_peek(l) == '_' { l.idx += 1 }
				}
				if lexer_peek(l) == 'e' || lexer_peek(l) == 'E' {
					i := l.idx + 1
					if i < len(l.src) && (l.src[i] == '+' || l.src[i] == '-') { i += 1 }
					if i < len(l.src) && lexer_is_digit(l.src[i]) {
						l.idx = i + 1
						for lexer_is_digit(lexer_peek(l)) || lexer_peek(l) == '_' { l.idx += 1 }
					}
				}
			}
			if c == '\'' || lexer_peek(l) == '\'' {
				i := 0 if c == '\'' else 1
				if lexer_peek(l, i) == 's' || lexer_peek(l, i) == 'S' { i += 1 }
				base := lexer_peek(l, i)
				switch base {
				case 'b', 'B', 'o', 'O', 'd', 'D', 'h', 'H':
					l.idx += i + 1; kind = .Number
					for {
						b := lexer_peek(l)
						hex_letter := (base == 'h' || base == 'H') && ((b >= 'a' && b <= 'f') || (b >= 'A' && b <= 'F'))
						if !(lexer_is_digit(b) || hex_letter || b == '_' || b == '?' || b == 'x' || b == 'X' || b == 'z' || b == 'Z') { break }
						l.idx += 1
					}
				case '0', '1', 'x', 'X', 'z', 'Z': if c == '\'' && i == 0 { l.idx += 1; kind = .Number }
				}
			}
		case:
			switch c {
			case LPAREN, RPAREN, L_SQUARE_BRACKET, R_SQUARE_BRACKET, LCURLY, RCURLY, COMMA, SEMICOLON, '?': kind = SVTokenKind(c)
			case '.': kind = .DotStar if sv_take(l, '*') else .Dot
			case '@': kind = .DoubleAt if sv_take(l, '@') else .At
			case '/': kind = .SlashEq if sv_take(l, '=') else .Slash
			case '%': kind = .PercentEq if sv_take(l, '=') else .Percent
			case ':':
				kind = .Colon
				switch n {
				case ':': kind = .Scope
				case '=': kind = .ColonEq
				case '/': kind = .ColonSlash
				}
				if kind != .Colon { l.idx += 1 }
			case '#':
				kind = .DoubleHash if sv_take(l, '#') else .Hash
				if (n == '-' || n == '=') && lexer_peek(l, 1) == '#' {
					kind = .HashMinusHash if n == '-' else .HashEqHash; l.idx += 2
				}
			case '+':
				kind = .Plus
				switch n {
				case '+': kind = .Inc
				case '=': kind = .PlusEq
				case ':': kind = .PlusColon
				}
				if kind != .Plus { l.idx += 1 }
			case '-':
				kind = .Minus
				switch n {
				case '-': kind = .Dec; l.idx += 1
				case '=': kind = .MinusEq; l.idx += 1
				case ':': kind = .MinusColon; l.idx += 1
				case '>': l.idx += 1; kind = .NonblockingArrow if sv_take(l, '>') else .Arrow
				}
			case '*':
				kind = .Star
				switch n {
				case '*': kind = .Power
				case '=': kind = .StarEq
				case '>': kind = .StarArrow
				}
				if kind != .Star { l.idx += 1 }
			case '=', '!':
				kind = .Assign if c == '=' else .Not
				if sv_take(l, '=') {
					kind = .Eq if c == '=' else .Ne
					if sv_take(l, '=') { kind = .CaseEq if c == '=' else .CaseNe }
					else if sv_take(l, '?') { kind = .WildEq if c == '=' else .WildNe }
				} else if c == '=' && sv_take(l, '>') { kind = .FatArrow }
			case '<', '>':
				left := c == '<'
				if sv_take(l, c) {
					if sv_take(l, c) {
						kind = .Ashl if left else .Ashr
						if sv_take(l, '=') { kind = .AshlEq if left else .AshrEq }
					} else {
						kind = .Shl if left else .Shr
						if sv_take(l, '=') { kind = .ShlEq if left else .ShrEq }
					}
				} else if sv_take(l, '=') { kind = .Le if left else .Ge }
				else if left && n == '-' && lexer_peek(l, 1) == '>' { l.idx += 2; kind = .BidirectionalArrow }
				else { kind = .Lt if left else .Gt }
			case '&':
				if sv_take(l, '&') { kind = .TripleAnd if sv_take(l, '&') else .LogicAnd }
				else { kind = .AndEq if sv_take(l, '=') else .And }
			case '|':
				if (n == '-' || n == '=') && lexer_peek(l, 1) == '>' {
					l.idx += 2; kind = .PipeArrow if n == '-' else .PipeFatArrow
				} else if sv_take(l, '|') { kind = .LogicOr }
				else { kind = .OrEq if sv_take(l, '=') else .Or }
			case '^':
				if sv_take(l, '~') { kind = .Xnor }
				else { kind = .XorEq if sv_take(l, '=') else .Xor }
			case '~':
				kind = .Tilde
				switch n {
				case '&': kind = .Nand
				case '|': kind = .Nor
				case '^': kind = .Xnor
				}
				if kind != .Tilde { l.idx += 1 }
			}
		}
		return {start, l.idx, f.source, f.origin, kind}
	}
}

SVSource :: struct {
	path: string,
	data: []byte,
}
SVConditional :: struct {
	opening:                         SVToken,
	parent, taken, active, saw_else: bool,
}

// One instance per compilation unit (IEEE 1800-2023 §3.12.1). Paths and
// search dirs are borrowed. Use a unit-lifetime arena for everything else,
// including the source/expansion tables referenced by downstream syntax.
SVPreprocessor :: struct {
	files, include_dirs: []string,
	next_file:           int,
	arena:               mem.Allocator,
	sources:             [dynamic]SVSource,
	source_ids:          map[string]u32,
	frames:              [dynamic]SVFrame,
	macros:              map[string]SVToken, // replacement range, not a copy of its bytes
	conditions:          [dynamic]SVConditional,
	expansions:          [dynamic]SVToken, // one invocation per expansion, not per token
	error:               string,
	error_token:         SVToken,
}

sv_text :: proc(pp: ^SVPreprocessor, t: SVToken) -> string {
	if t.start == t.end { return "" }
	return string(pp.sources[t.source].data[t.start:t.end])
}

sv_fail :: proc(pp: ^SVPreprocessor, site: SVToken, message: string) -> SVToken {
	pp.error_token = site
	pp.error_token.kind = .Invalid
	pp.error = strings.clone(message, pp.arena)
	return pp.error_token
}

sv_push_file :: proc(pp: ^SVPreprocessor, path: string, site: SVToken) -> bool {
	if len(pp.frames) >= 256 { sv_fail(pp, site, "include nesting limit exceeded"); return false }
	id, found := pp.source_ids[path]
	if !found {
		data, err := os.read_entire_file_from_path(path, pp.arena)
		if err != nil { sv_fail(pp, site, fmt.tprintf("cannot read %s: %v", path, err)); return false }
		id = u32(len(pp.sources))
		key := strings.clone(path, pp.arena)
		pp.source_ids[key] = id
		append(&pp.sources, SVSource{key, data})
	}
	append(&pp.frames, SVFrame{l = {src = pp.sources[id].data}, source = id})
	return true
}

// §22.4: quoted includes search the working directory, then user paths.
// Also allow source-relative headers as a final fallback.
sv_include :: proc(pp: ^SVPreprocessor, site: SVToken, path: string) -> bool {
	if !os.is_absolute_path(path) && !os.exists(path) {
		for i in 0 ..= len(pp.include_dirs) {
			base := pp.include_dirs[i] if i < len(pp.include_dirs) else os.dir(pp.sources[site.source].path)
			candidate, _ := os.join_path({base, path}, context.temp_allocator)
			if os.exists(candidate) { return sv_push_file(pp, candidate, site) }
		}
	}
	return sv_push_file(pp, path, site)
}

sv_reserved_directive :: proc(name: string) -> bool {
	switch name {
	case "define",
		 "undef",
		 "undefineall",
		 "include",
		 "ifdef",
		 "ifndef",
		 "else",
		 "elsif",
		 "endif",
		 "resetall",
		 "timescale",
		 "begin_keywords",
		 "end_keywords",
		 "celldefine",
		 "endcelldefine",
		 "default_nettype",
		 "line",
		 "unconnected_drive",
		 "nounconnected_drive",
		 "pragma",
		 "__FILE__",
		 "__LINE__":
		return true
	}
	return false
}

// Pull until one grammar token is available. EOF and Invalid are terminal;
// inspect error and error_token on Invalid. No token list or preprocessed text.
sv_next_token :: proc(pp: ^SVPreprocessor) -> SVToken {
	context.allocator = pp.arena
	if pp.error != "" { return pp.error_token }
	for {
		if len(pp.frames) == 0 {
			if pp.next_file == len(pp.files) {
				if len(pp.conditions) > 0 { return sv_fail(pp, pp.conditions[len(pp.conditions) - 1].opening, "missing `endif") }
				return {kind = .EOF}
			}
			if !sv_push_file(pp, pp.files[pp.next_file], {}) { return pp.error_token }
			pp.next_file += 1
		}
		f := &pp.frames[len(pp.frames) - 1]
		t := sv_raw_token(f, f.origin != 0)
		if t.kind == .EOF { pop(&pp.frames); continue }
		if t.kind == .Newline { continue }
		n := len(pp.conditions)
		active := n == 0 || pp.conditions[n - 1].active
		if t.kind != .Directive {
			if t.kind == .Invalid { return sv_fail(pp, t, "unterminated string or block comment") }
			if !active { continue }
			return t
		}
		directive := sv_text(pp, t)[1:]
		switch directive {
		case "define", "undef", "ifdef", "ifndef", "elsif":
			name_token := sv_raw_token(f)
			name := sv_text(pp, name_token)
			if name_token.kind != .Ident || !lexer_is_ident_start(name[0]) { return sv_fail(pp, t, "expected simple macro name") }
			switch directive {
			case "define":
				if active && sv_reserved_directive(name) { return sv_fail(pp, name_token, "cannot redefine compiler directive") }
				if active && lexer_peek(&f.l) == '(' { return sv_fail(pp, name_token, "function-like macros not supported yet") }
				body := name_token
				body.start = f.idx
				for {
					piece := sv_raw_token(f, true)
					if piece.kind == .EOF || piece.kind == .Newline { body.end = piece.start; break }
					if piece.kind == .Invalid { return sv_fail(pp, piece, "invalid macro replacement text") }
				}
				if active { pp.macros[name] = body }
			case "undef": if active { delete_key(&pp.macros, name) }
			case "ifdef", "ifndef":
				take := (name in pp.macros) != (directive == "ifndef")
				append(&pp.conditions, SVConditional{t, active, take, active && take, false})
			case "elsif":
				if n == 0 || pp.conditions[n - 1].saw_else { return sv_fail(pp, t, "unexpected `elsif") }
				c := &pp.conditions[n - 1]
				c.active = c.parent && !c.taken && name in pp.macros
				c.taken ||= c.active
			}
		case "else":
			if n == 0 || pp.conditions[n - 1].saw_else { return sv_fail(pp, t, "unexpected `else") }
			c := &pp.conditions[n - 1]; c.saw_else = true; c.active = c.parent && !c.taken
		case "endif":
			if n == 0 { return sv_fail(pp, t, "unexpected `endif") }
			pop(&pp.conditions)
		case "undefineall": if active { clear(&pp.macros) }
		case "include":
			if !active { continue }
			arg := sv_raw_token(f)
			if arg.kind != .String { return sv_fail(pp, t, "expected quoted include path") }
			end := sv_raw_token(f)
			if end.kind != .Newline && end.kind != .EOF { return sv_fail(pp, end, "unexpected text after `include") }
			path := sv_text(pp, arg)
			if !sv_include(pp, t, path[1:len(path) - 1]) { return pp.error_token }
		case:
			if !active { continue }
			body, found := pp.macros[directive]
			if !found { return sv_fail(pp, t, fmt.tprintf("%s `%s", "unsupported directive" if sv_reserved_directive(directive) else "unknown macro", directive)) }
			for call := t; call.origin != 0; {
				call = pp.expansions[call.origin - 1]
				if sv_text(pp, call)[1:] == directive { return sv_fail(pp, t, "recursive macro expansion") }
			}
			append(&pp.expansions, t)
			append(
				&pp.frames,
				SVFrame {
					l = {src = pp.sources[body.source].data[:body.end], idx = body.start},
					source = body.source,
					origin = u32(len(pp.expansions)),
				},
			)
		}
	}
}
