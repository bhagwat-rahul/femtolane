package main

import "core:strconv"

// One module per parse. Token spans borrow the compilation unit. Children
// precede parents; each assignment occupies a contiguous run of expressions.
SVExpr :: struct {
	token:    SVToken,
	lhs, rhs: u32,
}
SVSignal :: struct {
	name:        SVToken,
	left, right: i32,
	direction:   enum {
		Input,
		Output,
		Local,
	},
	signed:      bool,
}
SVAssign :: struct {
	target: SVToken,
	root:   u32,
}
SVModule :: struct {
	name:    SVToken,
	signals: [dynamic]SVSignal,
	exprs:   [dynamic]SVExpr,
	assigns: [dynamic]SVAssign,
}
SVParser :: struct {
	pp:     ^SVPreprocessor,
	tok:    SVToken,
	module: SVModule,
}

sv_expect :: proc(p: ^SVParser, kind: SVTokenKind, message: string) -> (SVToken, bool) {
	t := p.tok
	if t.kind != kind {
		if p.pp.error == "" { sv_fail(p.pp, t, message) }
		return t, false
	}
	p.tok = sv_next_token(p.pp)
	return t, true
}

// Precedence climbing, as in the older recursive-descent branch, but pulling
// from one lookahead token. Zero means the caller owns the next token.
SV_PRECEDENCE := #partial #sparse[SVTokenKind]u8 {
	.Or    = 1,
	.Xor   = 2,
	.And   = 3,
	.Shr   = 4,
	.Ashr  = 4,
	.Shl   = 4,
	.Plus  = 5,
	.Minus = 5,
}
sv_parse_expr :: proc(p: ^SVParser, precedence: u8 = 1, depth := 0) -> (id: u32, ok: bool) {
	t := p.tok
	if depth == 256 { sv_fail(p.pp, t, "expression nesting limit"); return 0, false }
	lhs: u32
	#partial switch t.kind {
	case .LParen:
		p.tok = sv_next_token(p.pp)
		lhs = sv_parse_expr(p, 1, depth + 1) or_return
		_ = sv_expect(p, .RParen, "expected ')' after expression") or_return
	case .Ident, .Number:
		p.tok = sv_next_token(p.pp)
		lhs = u32(len(p.module.exprs)); append(&p.module.exprs, SVExpr{token = t})
	case:
		if p.pp.error == "" { sv_fail(p.pp, t, "expected name, integer, or parenthesized expression") }
		return 0, false
	}
	for SV_PRECEDENCE[p.tok.kind] >= precedence {
		op := p.tok; p.tok = sv_next_token(p.pp)
		rhs := sv_parse_expr(p, SV_PRECEDENCE[op.kind] + 1, depth + 1) or_return
		append(&p.module.exprs, SVExpr{op, lhs, rhs}); lhs = u32(len(p.module.exprs) - 1)
	}
	return lhs, true
}

sv_bound :: proc(p: ^SVParser) -> (value: i32, valid: bool) {
	t := sv_expect(p, .Number, "expected nonnegative decimal packed bound") or_return
	v, ok := strconv.parse_u64(sv_text(p.pp, t), 10)
	if !ok || v > u64(max(i32)) { sv_fail(p.pp, t, "unsupported packed bound"); return 0, false }
	return i32(v), true
}

sv_parse_shape :: proc(p: ^SVParser, s: ^SVSignal) -> bool {
	if sv_text(p.pp, p.tok) == "logic" { p.tok = sv_next_token(p.pp) }
	sign := sv_text(p.pp, p.tok)
	if sign == "signed" || sign == "unsigned" { s.signed = sign == "signed"; p.tok = sv_next_token(p.pp) }
	if p.tok.kind == .LBracket {
		p.tok = sv_next_token(p.pp)
		s.left = sv_bound(p) or_return
		_ = sv_expect(p, .Colon, "expected ':' in packed range") or_return
		s.right = sv_bound(p) or_return
		_ = sv_expect(p, .RBracket, "expected ']'") or_return
	}
	return true
}

sv_parse_module :: proc(pp: ^SVPreprocessor) -> (module: SVModule, ok: bool) {
	context.allocator = pp.arena
	p := SVParser {
		pp  = pp,
		tok = sv_next_token(pp),
	}
	if sv_text(pp, p.tok) != "module" {
		if pp.error == "" { sv_fail(pp, p.tok, "expected module") }; return
	}
	p.tok = sv_next_token(pp)
	p.module.name = sv_expect(&p, .Ident, "expected module name") or_return
	if p.tok.kind == .LParen {
		p.tok = sv_next_token(pp)
		s: SVSignal
		for p.tok.kind != .RParen {
			kw := sv_text(pp, p.tok)
			if kw == "input" || kw == "output" {
				s = {
					direction = .Input if kw == "input" else .Output,
				}; p.tok = sv_next_token(pp)
				if sv_text(pp, p.tok) == "wire" { p.tok = sv_next_token(pp) }
				if !sv_parse_shape(&p, &s) { return }
			} else if len(p.module.signals) == 0 { sv_fail(pp, p.tok, "expected ANSI input or output"); return }
			s.name = sv_expect(&p, .Ident, "expected port name") or_return
			append(&p.module.signals, s)
			if p.tok.kind != .Comma { break }; p.tok = sv_next_token(pp)
			if p.tok.kind == .RParen { sv_fail(pp, p.tok, "expected port after comma"); return }
		}
		_ = sv_expect(&p, .RParen, "expected ')' after ports") or_return
	}
	_ = sv_expect(&p, .Semicolon, "expected ';' after module header") or_return
	for {
		kw := sv_text(pp, p.tok)
		if kw == "endmodule" { break }
		if kw != "wire" && kw != "assign" {
			if pp.error == "" { sv_fail(pp, p.tok, "expected wire, assign, or endmodule") }; return
		}
		p.tok = sv_next_token(pp)
		s := SVSignal {
			direction = .Local,
		}
		if kw == "wire" && !sv_parse_shape(&p, &s) { return }
		s.name = sv_expect(&p, .Ident, "expected signal name") or_return
		if kw == "wire" { append(&p.module.signals, s) }
		if kw == "assign" || p.tok.kind == .Assign {
			_ = sv_expect(&p, .Assign, "expected '=' in continuous assignment") or_return
			root := sv_parse_expr(&p) or_return
			append(&p.module.assigns, SVAssign{s.name, root})
		}
		_ = sv_expect(&p, .Semicolon, "expected ';' after module item") or_return
	}
	p.tok = sv_next_token(pp)
	if p.tok.kind != .EOF {
		if pp.error == "" { sv_fail(pp, p.tok, "only one module per input supported") }; return
	}
	return p.module, true
}
