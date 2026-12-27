package main

// Each column grows in its own virtual arena. No geometric slack is needed
// to amortize copying when the backing allocation grows in place.
column_reserve :: #force_inline proc(column: ^[dynamic]$T, extra: int) {
	needed := len(column^) + extra
	if needed > cap(column^) {
		step :: max(1, (1 << 20) / size_of(T))
		ensure(reserve(column, (needed + step - 1) / step * step) == nil, "Cannot grow column")
	}
}

column_push :: #force_inline proc(column: ^[dynamic]$T, value: T) {
	column_reserve(column, 1)
	append(column, value)
}
