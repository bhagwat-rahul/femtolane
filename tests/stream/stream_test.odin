package test_stream

import main "../../src"
import "core:io"
import "core:testing"

@(test)
test_stream_short_reads :: proc(t: ^testing.T) {
	read :: proc(data: rawptr, mode: io.Stream_Mode, dst: []byte, _: i64, _: io.Seek_From) -> (i64, io.Error) {
		if mode != .Read { return 0, .Unsupported }
		s := cast(^string)data
		n := copy(dst, transmute([]byte)s^[:min(2,len(s^))])
		s^ = s^[n:]
		return i64(n), .Unknown if s^ == "" else nil
	}
	source := "abcdefghijk"
	storage: [6]byte
	r: main.StreamReader
	ensure(main.stream_init(&r, {read, &source}, storage[:]))
	defer main.stream_destroy(&r)
	for expected in ([]string{"abc", "def", "ghi", "jk"}) {
		block, err := main.stream_next(&r)
		testing.expect_value(t, string(block), expected)
		testing.expect_value(t, err, io.Error.Unknown if expected == "jk" else io.Error.None)
	}
}
