package main

import "core:mem"
import "core:strconv"

// Elaboration annotates the syntax rows; no copied tree. leaf is a resolved
// signal ID or integer value; width/signed are the final evaluation type.
SVTypedExpr :: struct {
	leaf, width: u32,
	signed:      bool,
}
SVElaboration :: struct {
	exprs:   []SVTypedExpr,
	targets: []u32,
}

sv_width :: proc(s: SVSignal) -> u32 { return u32(abs(s.left - s.right)) + 1 }

sv_elaborate :: proc(pp: ^SVPreprocessor, m: ^SVModule) -> (el: SVElaboration, ok: bool) {
	context.allocator = pp.arena
	ids := make(map[string]u32, len(m.signals), context.temp_allocator)
	driven := make([]bool, len(m.signals), context.temp_allocator)
	for s, i in m.signals {
		name := sv_text(pp, s.name)
		if name in ids { sv_fail(pp, s.name, "duplicate signal"); return }
		ids[name] = u32(i)
	}
	el.exprs = make([]SVTypedExpr, len(m.exprs))
	el.targets = make([]u32, len(m.assigns))
	// IEEE 1800-2023 Table 11-21: first infer intrinsic size and sign.
	for e, i in m.exprs {
		t := &el.exprs[i]
		#partial switch e.token.kind {
		case .Ident:
			id, found := ids[sv_text(pp, e.token)]
			if !found { sv_fail(pp, e.token, "unresolved signal (implicit nets not supported)"); return }
			s := m.signals[id]; t^ = {id, sv_width(s), s.signed}
		case .Number:
			v, valid := strconv.parse_u64(sv_text(pp, e.token), 10)
			if !valid || v > u64(max(i32)) { sv_fail(pp, e.token, "expected an unsized nonnegative signed 32-bit decimal literal"); return }
			t^ = {u32(v), 32, true}
		case .Shr, .Ashr, .Shl: t^ = el.exprs[e.lhs]
		case:
			l, r := el.exprs[e.lhs], el.exprs[e.rhs]
			t^ = {0, max(l.width, r.width), l.signed && r.signed}
		}
	}
	for a, i in m.assigns {
		id, found := ids[sv_text(pp, a.target)]
		if !found { sv_fail(pp, a.target, "undeclared assignment target"); return }
		if driven[id] || m.signals[id].direction == .Input { sv_fail(pp, a.target, "only single-driver outputs and wires supported"); return }
		driven[id] = true; el.targets[i] = id
		t := &el.exprs[a.root]; t.width = max(t.width, sv_width(m.signals[id]))
	}
	// §11.8.2: walk parents before children. Shift distances are self-
	// determined: never widen them or propagate their sign into the result.
	for i := len(m.exprs) - 1; i >= 0; i -= 1 {
		e := m.exprs[i]
		if e.token.kind == .Ident || e.token.kind == .Number { continue }
		t := el.exprs[i]
		el.exprs[e.lhs].width = t.width; el.exprs[e.lhs].signed = t.signed
		if e.token.kind != .Shr && e.token.kind != .Shl && e.token.kind != .Ashr {
			el.exprs[e.rhs].width = t.width; el.exprs[e.rhs].signed = t.signed
		}
	}
	return el, true
}

// Fixed-size word operations. Read addresses a signal, Const an immediate,
// all other operands are earlier word IDs. Drivers connect signals to words
// independently of the order in which continuous assignments were written.
SVWordOp :: enum u8 {
	Read,
	Const,
	ZeroExtend,
	SignExtend,
	Truncate,
	Add,
	Sub,
	And,
	Or,
	Xor,
	Shl,
	Shr,
	Ashr,
}
SVWord :: struct {
	op:          SVWordOp,
	width, a, b: u32,
}
SVWordIR :: struct {
	words:      [dynamic]SVWord,
	drivers:    []u32, // indexed by signal ID; max(u32) = no continuous driver
	expr_words: []u32, // indexed by syntax/typed expression ID, for provenance
}

sv_lower_words :: proc(m: ^SVModule, el: SVElaboration, arena: mem.Allocator) -> (ir: SVWordIR) {
	context.allocator = arena
	ir.expr_words = make([]u32, len(m.exprs))
	ir.drivers = make([]u32, len(m.signals)); for &d in ir.drivers { d = max(u32) }
	for e, i in m.exprs {
		t := el.exprs[i]
		w := SVWord {
			width = t.width,
		}
		#partial switch e.token.kind {
		case .Ident:
			w.op = .Read; w.a = t.leaf; w.width = sv_width(m.signals[t.leaf])
		case .Number:
			w.op = .Const; w.a = t.leaf; w.width = 32
		case:
			w.a = ir.expr_words[e.lhs]; w.b = ir.expr_words[e.rhs]
			#partial switch e.token.kind {
			case .Plus: w.op = .Add
			case .Minus: w.op = .Sub
			case .And: w.op = .And
			case .Or: w.op = .Or
			case .Xor: w.op = .Xor
			case .Shl: w.op = .Shl
			case .Shr: w.op = .Shr
			case .Ashr: w.op = .Ashr if t.signed else .Shr
			case: unreachable()
			}
		}
		append(&ir.words, w)
		if w.width < t.width {
			append(&ir.words, SVWord{.SignExtend if t.signed else .ZeroExtend, t.width, u32(len(ir.words) - 1), 0})
		}
		ir.expr_words[i] = u32(len(ir.words) - 1)
	}
	for a, i in m.assigns {
		id := ir.expr_words[a.root]; target := el.targets[i]; width := sv_width(m.signals[target])
		if width < ir.words[id].width { append(&ir.words, SVWord{.Truncate, width, id, 0}); id = u32(len(ir.words) - 1) }
		ir.drivers[target] = id
	}
	return
}
