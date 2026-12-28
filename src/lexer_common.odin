package main

import "core:fmt"
import "core:io"
import "core:strings"

WHITESPACE :: ' '
WHITESPACE_TAB :: '\t'
SLASH :: '/'
NEWLINE_CARRIAGE_RETURN :: '\r' // for windows platforms
NEWLINE :: '\n'
ESCAPE_SYMBOL :: '\\'
SEMICOLON :: ';'
COMMA :: ','
LPAREN :: '('
RPAREN :: ')'
LCURLY :: '{'
RCURLY :: '}'
ASTERISK :: '*'
L_SQUARE_BRACKET :: '['
R_SQUARE_BRACKET :: ']'
EQUAL :: '='
COLON :: ':'
DOT :: '.'
SINGLE_QUOTE :: '\''
DOUBLE_QUOTE :: '"'

Lexer :: struct {
	src:      []byte,
	idx:      int,
	newlines: u32,
	filepath: string,
	stream:   ^LexerStream,
	start:    int, // first byte to preserve on refill, or -1 between tokens
}

LexerStream :: struct {
	reader: StreamReader,
	base:   int,
	tail:   []byte,
	spill:  [dynamic]byte,
}

LEXER_BLOCK_SIZE :: 64 * 1024

// The caller's scratch arena owns the stream, its blocks and any token spill.
lexer_stream_init :: proc(l: ^Lexer, source: io.Reader, path: string, block_size := LEXER_BLOCK_SIZE) -> bool {
	l^ = {filepath = path, stream = new(LexerStream), start = -1}
	l.stream.spill.allocator = context.allocator
	return stream_init(&l.stream.reader, source, non_zero_make([]byte, 2 * block_size))
}

lexer_stream_destroy :: proc(l: ^Lexer) {
	stream_destroy(&l.stream.reader)
}

lexer_stream_error :: proc "contextless" (l: ^Lexer) -> io.Error {
	err := l.stream.reader.err
	return nil if err == .EOF else err
}

// Preserve the current token across refills. The returned string is borrowed.
lexer_token_begin :: #force_inline proc "contextless" (l: ^Lexer) { l.start = l.idx }
lexer_token_end :: #force_inline proc "contextless" (l: ^Lexer) { l.start = -1 }
lexer_token :: #force_inline proc "contextless" (l: ^Lexer) -> string { return string(l.src[l.start:l.idx]) }

// Keep the token contiguous for string comparisons and backwards scans. Only
// stitch a small prefix of the next block; resume borrowing once past the seam.
lexer_refill :: #force_no_inline proc(l: ^Lexer, offset: int) -> bool {
	s := l.stream
	for l.idx + offset >= len(l.src) {
		if len(s.tail) == 0 && s.reader.err != nil { return false }
		first := l.start if l.start >= 0 else l.idx
		n := len(l.src) - first
		if n > 0 && (raw_data(l.src) != raw_data(s.spill) || first != 0) {
			resize(&s.spill, n)
			copy(s.spill[:], l.src[first:])
		}
		s.base += first
		l.idx -= first
		if l.start >= 0 { l.start = 0 }
		if len(s.tail) == 0 { s.tail, _ = stream_next(&s.reader) }
		if n == 0 {
			l.src, s.tail = s.tail, nil
		} else {
			count := min(len(s.tail), max(n, 256))
			append(&s.spill, ..s.tail[:count])
			l.src, s.tail = s.spill[:], s.tail[count:]
		}
	}
	return true
}

// TODO(rahul): these ident tables may not apply to all formats, ensure we init and use the right ident tables in is ident start and is ident char (init multiple tables)
IDENT_START, IDENT_CHAR: [256]bool
@(init)
lexer_init_ident_tables :: proc "contextless" () {
	// true for ident start and ident char (this can show up anywhere in ident)
	for c in 'a' ..= 'z' { IDENT_START[c] = true; IDENT_CHAR[c] = true }
	for c in 'A' ..= 'Z' { IDENT_START[c] = true; IDENT_CHAR[c] = true }
	IDENT_START['_'] = true; IDENT_CHAR['_'] = true

	// only true for ident char, cannot see this at the beginning of an ident
	for c in '0' ..= '9' { IDENT_CHAR[c] = true }
	IDENT_CHAR['$'] = true
}

lexer_available :: #force_inline proc(l: ^Lexer, offset := 0) -> bool {
	return l.idx + offset < len(l.src) || l.stream != nil && lexer_refill(l, offset)
}

lexer_peek :: #force_inline proc(l: ^Lexer, offset := 0) -> byte {
	if !lexer_available(l, offset) { return 0 }
	return l.src[l.idx + offset]
}

lexer_is_digit :: #force_inline proc "contextless" (c: byte) -> bool { return '0' <= c && c <= '9' }

lexer_advance :: #force_inline proc(l: ^Lexer, advance_by: int = 1) {
	lexer_ensure(l, lexer_available(l, advance_by-1), "Unexpected EOF")
	for i in 0 ..< advance_by { if l.src[l.idx+i] == NEWLINE { l.newlines += 1 } }
	l.idx += advance_by
}

lexer_panic :: #force_inline proc(l: ^Lexer, err_msg: string) {
	pos := l.idx + (l.stream.base if l.stream != nil else 0)
	panic(fmt.tprintfln("Error: %s at byte %d for char %r in file '%s' on line %d", err_msg, pos, lexer_peek(l), l.filepath, l.newlines + 1))
}

lexer_ensure :: #force_inline proc(l: ^Lexer, condition: bool, err_msg: string) { if !condition { lexer_panic(l, err_msg) } }

lexer_consume :: #force_inline proc(l: ^Lexer, c: byte) {
	lexer_ensure(l = l, condition = lexer_peek(l) == c, err_msg = "Unexpected Char")
	lexer_advance(l)
}

// The enclosing token or statement keeps the opening quote and any split escapes.
lexer_scan_quoted :: proc(l: ^Lexer, escapes: bool) {
	lexer_consume(l, DOUBLE_QUOTE)
	for lexer_available(l) {
		n := strings.index_byte(string(l.src[l.idx:]), DOUBLE_QUOTE)
		if n < 0 { lexer_advance(l, len(l.src)-l.idx); continue }
		quote := l.idx + n
		i := quote
		if escapes { for i > 0 && l.src[i-1] == ESCAPE_SYMBOL { i -= 1 } }
		lexer_advance(l, n+1)
		if (quote-i)%2 == 0 { return }
	}
	lexer_panic(l, "Unterminated string")
}

lexer_is_ident_start :: #force_inline proc "contextless" (b: byte) -> bool { return IDENT_START[b] }
lexer_is_ident_char :: #force_inline proc "contextless" (b: byte) -> bool { return IDENT_CHAR[b] }

// Borrowed until the next refill. Keep the escape prefix for canonicalization.
lexer_read_ident :: #force_inline proc(l: ^Lexer) -> string {
	escaped := lexer_peek(l) == ESCAPE_SYMBOL
	lexer_token_begin(l)
	defer lexer_token_end(l)
	lexer_scan_ident(l, escaped)
	return lexer_token(l)[int(escaped):]
}

lexer_scan_ident :: #force_inline proc(l: ^Lexer, escaped: bool) {
	if escaped {
		lexer_consume(l, ESCAPE_SYMBOL)
		for {
			c := lexer_peek(l)
			if c == WHITESPACE || c == WHITESPACE_TAB || c == NEWLINE || c == NEWLINE_CARRIAGE_RETURN || c == 0 { break }
			lexer_advance(l)
		}
	} else {
		lexer_ensure(l, lexer_is_ident_start(lexer_peek(l)), "Invalid identifier start")
		for {
			i := l.idx
			for i < len(l.src) && lexer_is_ident_char(l.src[i]) { i += 1 }
			l.idx = i
			if i < len(l.src) || !lexer_available(l) { break }
		}
	}
}

lexer_skip_newlines_and_whitespaces :: #force_inline proc(l: ^Lexer) {
	for {
		c := lexer_peek(l)
		if c != NEWLINE && c != NEWLINE_CARRIAGE_RETURN && c != WHITESPACE && c != WHITESPACE_TAB { break }
		lexer_advance(l)
	}
}

// SV and Liberty use C-style comments. Leave a bare slash for the grammar.
lexer_skip_c_trivia :: #force_inline proc(l: ^Lexer) {
	if l.idx < len(l.src) {
		c := l.src[l.idx]
		if c > WHITESPACE && c != SLASH { return }
	}
	lexer_skip_trivia_slow(l)
}

lexer_skip_trivia_slow :: #force_no_inline proc(l: ^Lexer) {
	for {
		lexer_skip_newlines_and_whitespaces(l)
		if lexer_peek(l) != SLASH { return }
		switch lexer_peek(l, 1) {
		case SLASH:
			lexer_advance(l, 2)
			for lexer_available(l) && lexer_peek(l) != NEWLINE && lexer_peek(l) != NEWLINE_CARRIAGE_RETURN { lexer_advance(l) }
		case ASTERISK:
			lexer_advance(l, 2)
			for lexer_peek(l) != ASTERISK || lexer_peek(l, 1) != SLASH {
				lexer_ensure(l, l.idx < len(l.src), "Unterminated block comment")
				lexer_advance(l)
			}
			lexer_advance(l, 2)
		case: return
		}
	}
}
