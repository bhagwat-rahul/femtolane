# femtolane

A performant, simple *physical design tool* to convert your RTL (Register-Transfer Level) design to an OASIS (Open Artwork System Interchange Standard) binary.

Written in Odin, with 0 external dependencies except Odin stdlib and what's shipped in Odin's `vendor` packages.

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
- On Linux, install the X11, EGL and D-Bus development packages (`libx11-dev libegl1-mesa-dev libdbus-1-dev` on Ubuntu). Odin links X11 and EGL automatically. Pass the D-Bus flag for native file dialogs: `odin build src -extra-linker-flags:"-ldbus-1"` or `odin run src -extra-linker-flags:"-ldbus-1" -- --gui`.
- It may also be good to compile it as position independent code by passing `-reloc-mode:pic`, this allows running on Android/iOS and other platforms.

### Tests

Run from the repository root. On Linux, append `-extra-linker-flags:"-ldbus-1"`.

```sh
odin test tests -all-packages -overlay:tests/overlay.json  # Full suite
odin test tests/lef                                       # One subsystem
odin test src -all-packages -overlay:tests/overlay.json    # GUI, palette, drawing and platform
```

[tests/test.odin](tests/test.odin) only imports test packages. Use `-all-packages` to run their tests. Add new subsystem packages there with `@(require) import`. The [overlay](tests/overlay.json) maps tests that need private declarations into their source packages for test builds only.

Self-contained tests run without a PDK. Odin automatically includes GT2N and SKY130 integration tests when it finds their technology LEFs under `.references/test-data/gt2n` and `.references/sky130-reference-files`. Override those directories with `-define:GT2N_DIR=...` and `-define:SKY130_LEF_DIR=...`. To enable the other integration tests, pass `-define:ASAP7_LEF_DIR=...`, `-define:ASAP7_LIB_DIR=...` (the directory containing `NLDM/`), or `-define:IHP_TECH_LEF=...` (the technology LEF file).

### CLI and in-process commands

`odin run src -- --help` lists the registered operations. Each invocation starts an empty session. Use `--then` to run several commands against the same database:

```sh
odin run src -- read-lef tech.tlef cells.lef --then read-liberty typical.lib.gz --then read-netlist top.v
```

Run `read-lef` before `read-netlist`, with technology LEF before cell LEF. A session accepts one LEF stack and one flattened, mapped netlist. Each instance and named pin must match a macro and pin in that stack. Liberty libraries are optional for netlist import. The CLI prints the resulting database counts and exits; it does not save a project or run synthesis.

Use `--then print-design-summary` to print counts at any point in a command chain. It takes no arguments. If it ends the chain, the CLI prints the summary only once.

Odin callers can enumerate `COMMANDS` and call `command_execute(&session, name, paths)` directly. Initialize `CommandSession.allocator` with a caller-owned arena; `session.db` remains valid until that arena is destroyed. Command validation returns a diagnostic string (empty on success). The underlying parsers can still panic on malformed input; this is a local API, not a network service.

## Codebase Naming / Styling Conventions

1. Constants are all caps with `_` for spaces like `EXAMPLE_CONSTANT`
2. Functions are all lowercase with `_` spaces like `example_function`
3. Variables are all lowercase with `_` spaces like `example_var` (same as functions)
4. Filenames are all lowercase with `_` like `example_file.odin`
5. Spaces between operators like `c = a + b` and not `c=a+b`
6. Types capitalize each word with no underscore like `MyType`
