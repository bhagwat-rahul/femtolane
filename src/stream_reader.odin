package main

import "core:io"
import "core:sync"
import "core:thread"

// Single producer, single consumer. Keep the reader at a stable address and
// the source open until stream_destroy. The caller owns both backing slices.
StreamReader :: struct {
	source: io.Reader,
	blocks: [2]struct { data: []byte, n: int, err: io.Error },
	free, ready: sync.Sema,
	worker: ^thread.Thread,
	stop: bool,
	next: int,
	err: io.Error,
}

stream_init :: proc(r: ^StreamReader, source: io.Reader, storage: []byte) -> bool {
	half := len(storage)/2
	assert(half > 0)
	r^ = {source = source}
	r.blocks[0].data, r.blocks[1].data = storage[:half], storage[half:]
	sync.sema_post(&r.free, 2)
	r.worker = thread.create_and_start_with_poly_data(r, stream_produce)
	return r.worker != nil
}

stream_produce :: proc(r: ^StreamReader) {
	for i := 0; ; i += 1 {
		sync.sema_wait(&r.free)
		if sync.atomic_load(&r.stop) { return }
		b := &r.blocks[i & 1]
		b.n = 0
		for b.n < len(b.data) {
			n, err := io.read(r.source, b.data[b.n:])
			b.n += n
			if err != nil { b.err = err; break }
			if n == 0 { b.err = .No_Progress; break }
			if sync.atomic_load(&r.stop) { return }
		}
		last := b.err != nil
		sync.sema_post(&r.ready)
		if last { return }
	}
}

// The previous block is released on the next call. Consume any final bytes
// before handling the terminal status, including when it is not EOF.
stream_next :: proc "contextless" (r: ^StreamReader) -> ([]byte, io.Error) {
	if r.err != nil { return nil, r.err }
	if r.next != 0 { sync.sema_post(&r.free) }
	sync.sema_wait(&r.ready)
	b := &r.blocks[r.next & 1]
	r.next += 1
	r.err = b.err
	return b.data[:b.n], b.err
}

stream_destroy :: proc(r: ^StreamReader) {
	sync.atomic_store(&r.stop, true)
	sync.sema_post(&r.free)
	thread.destroy(r.worker) // joins even when the consumer stopped early
}
