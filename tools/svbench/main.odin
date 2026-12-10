// odin run tools/svbench -o:speed -- [--tokens] [--unit] [-Idir] files...
// Default: independent compilation units. --unit: one ordered file list.
// Times include reading source, not reporting or arena setup/teardown.
package svbench

import sv "../../src"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:time"

main :: proc() {
	files, dirs: [dynamic]string
	grouped, tokens: bool
	for arg in os.args[1:] {
		switch {
		case arg == "--unit": grouped = true
		case arg == "--tokens": tokens = true
		case strings.has_prefix(arg, "-I"): append(&dirs, arg[2:])
		case: append(&files, arg)
		}
	}
	if len(files) == 0 { fmt.eprintln("svbench [--tokens] [--unit] [-Idir] files..."); os.exit(2) }
	parsed_units, passed, units, bytes, rows: int
	success_time: time.Duration
	for i := 0; i < len(files); {
		end := len(files) if grouped else i + 1
		arena: virtual.Arena
		if err := virtual.arena_init_growing(&arena); err != nil { fmt.eprintln(err); os.exit(1) }
		defer virtual.arena_destroy(&arena)
		pp := sv.SVPreprocessor {
			files        = files[i:end],
			include_dirs = dirs[:],
			arena        = virtual.arena_allocator(&arena),
		}
		stage := "parse"
		count := 0
		start := time.tick_now()
		if tokens {
			stage = "preprocess"
			for { t := sv.sv_next_token(&pp); if t.kind == .EOF || t.kind == .Invalid { break }; count += 1 }
		} else if m, parsed := sv.sv_parse_module(&pp); parsed {
			parsed_units += 1
			stage = "elaborate"
			if el, resolved := sv.sv_elaborate(&pp, &m); resolved {
				ir := sv.sv_lower_words(&m, el, pp.arena); count = len(ir.words)
			}
		}
		duration := time.tick_since(start)
		if pp.error == "" {
			passed += 1; rows += count; success_time += duration
			for s in pp.sources { bytes += len(s.data) }
		} else {
			t := pp.error_token; path := files[i]
			if len(pp.sources) > 0 { path = pp.sources[t.source].path }
			fmt.printf("%s:%d %s: %s [%s]\n", path, t.start, stage, pp.error, sv.sv_text(&pp, t))
		}
		units += 1; i = end; free_all(context.temp_allocator)
	}
	if !tokens { fmt.printf("%d/%d parsed; ", parsed_units, units) }
	fmt.printf(
		"%d/%d units reached %s; successful units: %d source bytes, %d %s, %.3f ms\n",
		passed,
		units,
		"preprocessed EOF" if tokens else "word IR",
		bytes,
		rows,
		"tokens" if tokens else "words",
		time.duration_milliseconds(success_time),
	)
}
