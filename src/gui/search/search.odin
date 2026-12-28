package search

import "core:slice"
import "core:strings"
import "../../profile"

// One frame-local workspace per query. Only displayed matches keep their spans.
Query :: struct {
	terms: []string,
	buf: [dynamic]byte,
	spans: [][2]int,
}

@(private)
normalize :: proc(text: string, buf: ^[dynamic]byte) -> string {
	resize(buf, len(text))
	for &c, i in buf^ {
		c = text[i]
		if 'A' <= c && c <= 'Z' { c += 'a' - 'A' }
		if c == '\\' { c = '/' }
	}
	return string(buf^[:])
}

prepare :: proc(query: string) -> ^Query {
	if query == "" { return nil }
	context.allocator = context.temp_allocator
	buf := make([dynamic]byte, 0, len(query))
	terms := strings.fields(normalize(query, &buf))
	if len(terms) == 0 { return nil }
	q := new(Query)
	q.terms = terms
	q.buf = make([dynamic]byte)
	q.spans = make([][2]int, len(terms))
	return q
}

// As in RAD, each term searches from the beginning, skipping starts already used.
@(private)
match :: proc(q: ^Query, field: string) -> bool {
	text := normalize(field, &q.buf)
	for term, i in q.terms {
		from := 0
		retry: for {
			at := strings.index(text[from:], term)
			if at < 0 { return false }
			at += from
			for r in q.spans[:i] {
				if r.x <= at && at < r.y {
					from = r.y
					continue retry
				}
			}
			q.spans[i] = {at, at+len(term)}
			break
		}
	}
	return true
}

// Every term must occur in the same field, e.g. the name or the description.
matches_any :: proc(q: ^Query, fields: ..string) -> bool {
	if q == nil { return true }
	for text in fields {
		if match(q, text) { return true }
	}
	return false
}

// Only the caller-owned indices survive the frame. Keep registry order by default.
filter :: proc(q: ^Query, names: []string, indices: []int) -> []int {
	profile.scope(#procedure)
	assert(len(indices) >= len(names))
	n := 0
	for text, i in names {
		if q == nil || match(q, text) {
			indices[n] = i
			n += 1
		}
	}
	return indices[:n]
}

// Optional for short lists. Compute each distance once, never in the comparator.
rank_by_distance :: proc(q: ^Query, names: []string, hits: []int) {
	if q == nil || len(hits) < 2 { return }
	profile.scope(#procedure)
	Score :: struct { index, distance: int }
	scores := make([]Score, len(hits), context.temp_allocator)
	needle := strings.join(q.terms, " ", context.temp_allocator)
	for index, i in hits {
		text := normalize(names[index], &q.buf)
		scores[i] = {index, strings.levenshtein_distance(text, needle, context.temp_allocator)}
	}
	slice.sort_by(scores, proc(a, b: Score) -> bool {
		return a.index < b.index if a.distance == b.distance else a.distance < b.distance
	})
	for score, i in scores { hits[i] = score.index }
}

// Materialize sorted, half-open byte ranges only for text about to be displayed.
ranges :: proc(q: ^Query, text: string) -> [][2]int {
	if q == nil || !match(q, text) { return nil }
	spans := slice.clone(q.spans, context.temp_allocator)
	slice.sort_by(spans, proc(a, b: [2]int) -> bool { return a.x < b.x })
	return spans
}
