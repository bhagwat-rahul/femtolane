# femtolane

A performant, simple *physical design tool* to convert your RTL (Register-Transfer Level) design to an OASIS (Open Artwork System Interchange Standard) binary.

Will be written in Odin with no dependencies except odin stdlib, and *maybe* `vendor:raylib` for the rendering since it handles platform specific rendering.
Platform native, statically linked binaries will be shipped for frictionless use.

Meant to be a more performant and simpler alternative to:
1. [OpenROAD](https://github.com/The-OpenROAD-Project/OpenROAD)
2. [Cadence Genus/Innovus](https://www.cadence.com/en_US/home/resources/white-papers/innovus-plus-synthesis-implementation-system-wp.html)
3. [Synopsys Design Compiler](https://www.synopsys.com/content/dam/synopsys/implementation&signoff/datasheets/design-compiler-nxt-ds.pdf)

## Usage (Download a release or build from source)

### 1. Download

We will ship binaries for all major operating systems (windows, linux/unix based OSes, macOS) once the software is in alpha stage

### 2. From source (if you would like to inspect the code / run experiments or make changes)

- To build the project you will need the Odin compiler and stdlib.
- You can install it by following the instuctions on [Odin's Official Website](https://odin-lang.org/docs/install/)
- Once Odin is installed you can either run the program by running `odin run src` or build it using `odin build src` (both from repository root)
- On Linux, you need to explicitly pass a linker flag for dbus like `--extra-linker-flags:"-ldbus-1"` since that is what we use to show native file dialogs. (eg. `odin run src --extra-linker-flags:"-ldbus-1"` / `odin build src --extra-linker-flags:"-ldbus-1"`)
- It may also be good to compile it as position independent code by passing `-reloc-mode:pic`, this will allow it run on Android/iOS and some other platforms.

### CLI and in-process commands

`odin run src -- --help` lists the registered operations. Each invocation starts an empty session. Use `--then` to run several commands against the same database:

```sh
odin run src -- read-lef tech.tlef cells.lef --then read-liberty typical.lib.gz --then read-netlist top.v
```

Supply technology LEF before cell LEF. A session accepts one LEF stack, one mapped netlist, and any number of Liberty libraries. The CLI prints the resulting database counts and exits; it does not save a project or run synthesis.

Odin callers can enumerate `COMMANDS` and call `command_execute(&session, name, paths)` directly. Initialize `CommandSession.allocator` with a caller-owned arena; `session.db` remains valid until that arena is destroyed. Command validation returns a diagnostic string (empty on success). The underlying parsers can still panic on malformed input; this is a local API, not a network service.

### Experimental SystemVerilog frontend

`sv_parse_module` pulls one module from an `SVPreprocessor`. `sv_elaborate` resolves its names and annotates the syntax rows with evaluation widths and signs. `sv_lower_words` emits word operations and a signal-to-driver table. The syntax and elaboration borrow the compilation-unit arena; lowering takes a destination arena. This is separate from `read-netlist` and does not synthesize gates.

| IEEE 1800-2023 construct | Parsed / elaborated / lowered subset | Behavior checked |
|---|---|---|
| §23.2 ANSI ports, §7.4 packed dimensions | One module, input/output, inherited port shape, one constant nonnegative decimal range | Scalar and vector ports; mixed signed/unsigned operands |
| §10.3 continuous assignments | One declared signal per target; `wire w = expr` and `assign w = expr`; one driver | Inputs to outputs, including width extension and truncation |
| §§11.3–11.8 expressions | Names, nonnegative signed 32-bit decimal constants, parentheses, binary `+ - & ^ \| << >> >>>` | Carry loss versus widening; arithmetic versus logical shift; self-determined shift count. Known bits only, not X/Z simulation |
| §23 parameterized instances, §27 generate, §§9–12 procedural RTL | Not implemented | — |

To measure acceptance, run `odin run tools/svbench -o:speed -- FILES...`. The default tries each file as an independent unit; `--unit` groups an ordered file list, `-Idir` adds an include path, and `--tokens` drains only the preprocessor. For example, use `.references/sv-tests/tests/chapter-10/*.sv` as the file list. Timings cover successful units only, including file reads. Raw acceptance counts include negative and simulation-only fixtures: they are not a conformance score.

## Codebase Naming / Styling Conventions

1. Constants are all caps with `_` for spaces like `EXAMPLE_CONSTANT`
2. Functions are all lowercase with `_` spaces like `example_function`
3. Variables are all lowercase with `_` spaces like `example_var` (same as functions)
4. Filenames are all lowercase with `_` like `example_file.odin`
5. Spaces between operators like `c = a + b` and not `c=a+b`
6. Types capitalize each word with no underscore like `MyType`
7. Don't alias imports so don't import like `import ex "example"` just `import `example` (exception for name collision / super long name but unlikely cz we're low dependency)
