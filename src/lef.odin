// /* tLEF */
// [VERSION statement]
// [BUSBITCHARS statement]
// [DIVIDERCHAR statement]
// [UNITS statement]
// [MANUFACTURINGGRID statement]
// [USEMINSPACING statement]
// [CLEARANCEMEASURE statement ;]
// [PROPERTYDEFINITIONS statement]
// [FIXEDMASK ;]
// [LAYER (Nonrouting) statement
// | LAYER (Routing) statement] ...
// [MAXVIASTACK statement]
// [VIA statement] ...
// [VIARULE statement] ...
// [VIARULE GENERATE statement] ...
// [NONDEFAULTRULE statement] ...
// [SITE statement] ...
// [BEGINEXT statement] ...
// [END LIBRARY]
// /* end tLEF */
// /* LEF */
// [VERSION statement]
// [BUSBITCHARS statement]
// [DIVIDERCHAR statement]
// [VIA statement] ...
// [SITE statement]
// [MACRO statement
// [PIN statement] ...
// [OBS statement ...] ] ...
// [BEGINEXT statement] ...
// [END LIBRARY]
// /* end LEF */

package main

import "core:fmt"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"
import "file_picker"

LEF_COMMENT :: '#'
LEF_DEFAULT_BUS_BIT_CHARS :: "[]"
LEF_DEFAULT_DIVIDER_CHAR :: '/'
LEF_STATEMENT_END_SEMICOLON :: ';'
LEF_DEFAULT_CLEARANCE_MEASURE: LefClearanceMeasure : .EUCLIDEAN

YOCTOFARADS_PER_PICOFARAD: i64 : 1_000_000_000_000

/*
LefKeywords can be used in any order in a lef file, can't use something before defining (no forward declarations.)
The LefKeyword enum is ordered so that if things are defined in this order, all data will be defined before being used.
LefKeyword :: enum {
	VERSION,
	BUSBITCHARS,
	DIVIDERCHAR,
	UNITS,
	MANUFACTURINGGRID,
	USEMINSPACING,
	CLEARANCEMEASURE,
	PROPERTYDEFINITIONS, // applicable to 32/28 nm and below nodes (lef 5.8)
	FIXEDMASK,
	LAYER,
	MAXVIASTACK,
	VIARULE_GENERATE,
	VIA,
	VIARULE,
	NONDEFAULTRULE,
	SITE,
	MACRO,
	BEGINEXT,
	END,
}
*/

@(rodata)
LEF_EXPECTED_UNITS := [LefUnitType]string {
	.TIME        = "NANOSECONDS",
	.CAPACITANCE = "PICOFARADS",
	.RESISTANCE  = "OHMS",
	.POWER       = "MILLIWATTS",
	.CURRENT     = "MILLIAMPS",
	.VOLTAGE     = "VOLTS",
	.DATABASE    = "MICRONS",
	.FREQUENCY   = "MEGAHERTZ",
}

LefExtension :: struct {
	tag:      string,
	contents: string,
}

LefDistance :: distinct i64
LEF_PM_PER_MICRON :: 1_000_000
LefArea :: distinct u64
LefSizeWidthByHeight :: struct {
	size_width_dbu:  LefDistance,
	size_height_dbu: LefDistance,
}

LefTime :: distinct i64
LefCapacitance :: distinct i64 // yoctoFarads
LefResistance :: distinct i64
LefPower :: distinct i64
LefCurrent :: distinct i64
LefVoltage :: distinct i64
LefFrequency :: distinct i64

LefCapacitancePerDistance :: distinct i64 // yF / um
LefCapacitancePerArea :: distinct i64 // yF / um2

LefAntennaModel :: enum u8 {
	OXIDE1, // default
	OXIDE2,
	OXIDE3,
	OXIDE4,
	All, // Partial and diffusion pin areas do not depend on the active oxide.
}

LefMaskNum :: enum {
	SINGLE, // not specified
	DOUBLE_MASK, // 2
	TRIPLE_MASK, // 3
}

LefDatabase :: struct {
	version:                  LefVersion,
	bus_bit_chars:            [2]byte, // delimiters on buses (escape if used elsewhere) (default [])
	clearance_measure:        LefClearanceMeasure, // default euclidean
	units:                    [LefUnitType]LefUnit,
	divider_char:             byte, // express hierarchy when lef names mapped to/from other dbs (default "/", escape if used elsewhere)
	extensions:               [dynamic]LefExtension, // adds customized syntax, can be ignored by tools that don't use this syntax
	use_min_spacing:          bool, // OBS {ON / OFF}
	fixed_mask:               bool, // disallow mask shifting if true. all lef macro pin shapes need MASK assignments if true
	placement_sites:          [dynamic]LefPlacementSite,
	layers:                   [dynamic]LefLayer,
	layer_ids:                map[string]LefLayerIndex,
	shapes:                   []LefShape,
	via_shapes:               []LefShape,
	geometry_spacing:         []LefGeometrySpacing,
	ports:                    []LefPort,
	polygon_points:           [][2]LefDistance,
	pin_antenna_areas:        []LefPinAntennaArea,
	vias:                     [dynamic]LefVia,
	via_rules:                [dynamic]LefViaRule,
	property_definitions:     [dynamic]LefPropertyDefinitions,
	macros:                   []LefMacro,
	manufacturing_grid_value: LefDistance,
	max_via_stack:            LefMaxViaStack,
	same_net_spacing:         [dynamic]LefSameNetSpacing,
	non_default_rules:        [dynamic]LefNonDefaultRule,
}

LefSameNetSpacing :: struct {
	layers:  [2]LefLayerIndex,
	spacing: LefDistance,
	stack:   bool,
}

LefClearanceMeasure :: enum {
	MAXXY, // Uses the largest x or y distances for spacing between objects.
	EUCLIDEAN, // Uses the euclidean distance for spacing between objects, i.e. sqrt(x2 + y2) (default)
}

// Defines placement grids for macro families like I/O, core, block, analog, digital, short, tall, etc.
LefPlacementSiteName :: distinct string // Not sure if i should ref things by name or pointer or pos in arr
LefPlacementSite :: struct {
	site_name:   LefPlacementSiteName,
	unresolved:  bool, // A macro can reference a site supplied by another library.
	site_class:  LefPlacementSiteClass,
	size:        LefSizeWidthByHeight,
	symmetry:    LefPlacementSiteSymmetry,
	row_pattern: []LefPlacementSiteRowPattern, // Empty for a basic site.
}

// Specifies previous sites that together form this site (prev sites have to be "basic" w no pattern)
LefPlacementSiteRowPattern :: struct {
	previous_site_name:   LefPlacementSiteName,
	previous_site_orient: LefPlacementSiteOrient,
}

LefPlacementSiteOrient :: enum {
	N,
	S,
	E,
	W,
	FN,
	FS,
	FE,
	FW,
}

// Created as such so we can OR different values to define combos
LefPlacementSiteSymmetry :: enum u8 {
	None = 0000_0000,
	X    = 0000_0001,
	Y    = 0000_0010,
	R90  = 0000_0100,
}

LefPlacementSiteClass :: enum {
	PAD,
	CORE,
}

LefVia :: struct {
	name:       string,
	resistance: LefResistance,
	default:    bool,
	mask_num:   LefMaskNum,
	enclosures: [4]LefDistance,
	offset:     [4]LefDistance,
	origin:     [2]LefDistance,
	layers:     [3]LefLayerIndex, // Generated via LAYERS; fixed vias carry layer IDs on their shapes.
	shapes:     LefRange, // Range in via_shapes, not macro shapes.
}

LefViaRule :: struct {
	name:       string,
	generate:   bool, // is it a viarule generate? typically yes unless legacy lef
	default:    bool,
	width_pm:   [2][2]i64, // Inclusive limits on the two routing layers; may lie between DBUs.
	mask_num:   LefMaskNum,
	enclosures: [2][2]LefDistance,
	layers:     [3]LefLayerIndex,
	cut_rect:   [4]LefDistance,
	spacing:    [2]LefDistance,
	resistance: LefResistance,
}

// Min cuts allowed for any via using specified cut layer
LefLayerMinCuts :: struct {
	cut_layer_name: ^LefCutLayer, // TODO(rahul): this should only ever point to a cut layer (for now assert, ideally want compile time check)
	num_cuts:       u32, // minimum no. of cuts allowed for layer positive int
}

LefLayerIndex :: distinct i32
LefProperty :: struct {
	definition: int, // index remains valid when another file adds property definitions
	value:      LefPropertyDefinitionPropertyType,
}

LefLayer :: struct {
	name:               string,
	manufacturing_grid: LefDistance,
	mask:               LefMaskNum, // will usually be empty but can be 2 or 3 if specified
	properties:         [dynamic]LefProperty,
	antenna_model:      LefAntennaModel, // most recent model; defaults to OXIDE1
	antenna_rules:      [dynamic]LefLayerAntennaRule,
	current_density:    [dynamic]LefCurrentDensityRule,
	layer_data:         union {
		// nil for an unresolved geometry layer name; never infer its type or rules.
		LefCutLayer,
		LefImplantLayer,
		LefRoutingLayer,
		LefMastersliceOverlapLayer,
	},
}

LefCutLayer :: struct {
	min_width:     LefDistance,
	min_spacing:   LefDistance,
	adjacent:      [dynamic]struct {
		cuts:            int,
		within, spacing: LefDistance,
	},
	array_spacing: [dynamic]struct {
		cuts:                       int,
		cut_spacing, array_spacing: LefDistance,
	},
	enclosures:    [dynamic]LefCutEnclosure,
	resistance:    LefResistance,
}

LefCutEnclosure :: struct {
	side:      enum {
		Either,
		ABOVE,
		BELOW,
	},
	preferred: bool,
	overhang:  [2]LefDistance,
	min_width: LefDistance, // WIDTH threshold; zero means unconditional.
}

LefImplantLayer :: struct {
	layer_name_2: ^LefImplantLayer, // another implant layer requiring extra spacing >= minspacing from this layer
	mask_num:     u8, // how many double / triple patterning masks used here, has to be >= 2, usually 2 or 3
	min_spacing:  LefDistance, // min spacing, float in microns
	min_width:    LefDistance, // float, microns
	width_rule:   LefWidthRule,
}

LefRoutingLayer :: struct {
	direction:            LefRoutingLayerDirection,
	width, height:        LefDistance, // nominal wire width and height above substrate
	spacing_rules:        [dynamic]LefRoutingLayerSpacingRule,
	min_width:            LefDistance,
	max_width:            LefDistance,
	minimum_cuts:         [dynamic]LefMinimumCutRule,
	min_step:             LefDistance,
	min_step_type:        enum {
		Unspecified,
		STEP,
	},
	minimum_density:      f64, // percent
	maximum_density:      f64, // percent
	density_check_window: [2]LefDistance,
	density_check_step:   LefDistance,
	min_enclosed_area:    LefArea,
	pitch:                [2]LefDistance, // if only 1 distance present then both are same x == y
	offset:               [2]LefDistance,
	offset_count:         u8, // 0: unspecified, 1: preferred direction, 2: x/y
	area_pm2:             i64, // rule thresholds need not be on the DBU grid
	spacing_table:        LefSpacingTable,
	thickness:            LefDistance,
	min_size:             [dynamic][2]LefDistance, // array of minwidth, minlength
	edge_capacitance:     LefCapacitancePerDistance,
	capacitance:          LefCapacitancePerArea,
	resistance:           LefResistance,
}

LefSpacingTable :: struct {
	parallel_run_length_pm: [dynamic]i64,
	rows:                   [dynamic]LefSpacingTableRow,
}

LefSpacingTableRow :: struct {
	width_pm: i64,
	spacings: []LefDistance, // one per parallel run length
}

LefRoutingLayerSpacingRule :: struct {
	min_spacing: LefDistance,
	kind:        enum {
		Unconditional,
		Range,
		SameNet,
		SameNetPGOnly,
	},
	width_range: [2]LefDistance,
}

LefMinimumCutRule :: struct {
	count:  int,
	width:  LefDistance,
	within: LefDistance,
	side:   enum {
		Either,
		FROMABOVE,
		FROMBELOW,
	},
}

LefMastersliceOverlapLayer :: struct {
	type: enum {
		MASTERSLICE,
		OVERLAP,
	},
}

LefWidthRule :: struct {
	length: f64, // microns
	width:  f64, // microns
}

LefLayerAntennaRule :: struct {
	model: LefAntennaModel,
	kind:  enum u8 {
		ANTENNADIFFSIDEAREARATIO,
		ANTENNADIFFAREARATIO,
		ANTENNAAREARATIO,
		ANTENNACUMAREARATIO,
		ANTENNACUMDIFFAREARATIO,
		ANTENNASIDEAREARATIO,
		ANTENNAGATEPLUSDIFF,
		ANTENNASIDEAREAFACTOR,
	},
	ratio: union {
		f64,
		[dynamic][2]f64,
	}, 	// scalar or PWL (diffusion area in um², ratio)
}

LefCurrentDensityRule :: struct {
	kind:  enum {
		DC_AVERAGE,
		AC_PEAK,
		AC_AVERAGE,
		AC_RMS,
	},
	value: f64,
}

LefRoutingLayerDirection :: enum {
	HORIZONTAL,
	VERTICAL,
	DIAG45,
	DIAG135,
}

LefVersion :: enum {
	LEF_57,
	LEF_58, // v5.80
	LEF_60, // v6.0 (not supported by us yet)
}

LefLibraryProperties :: enum {
	CELL_EDGE_SPACING,
	LAYER_MASK_SHIFT,
	OA_LAYER_MAP, // Open Access Layer Map
}

LefPropertyDefinitionObjectType :: enum {
	LAYER,
	LIBRARY,
	MACRO,
	NONDEFAULTRULE,
	PIN,
	VIA,
	VIARULE,
}

LefPropertyDefinitionPropertyType :: union {
	int,
	f64,
	string,
}

LefMacroForeignCell :: struct {
	name:   string,
	points: [2]LefDistance, // TODO(rahul): This is orientation not point
}

// [PROPERTYDEFINITIONS
// [objectType propName propType [RANGE min max]
// [value | "stringValue"]
// ;] ...
// END PROPERTYDEFINITIONS]
LefPropertyDefinitions :: struct {
	object_type:           LefPropertyDefinitionObjectType,
	property_name:         string,
	property_type:         LefPropertyDefinitionPropertyType,
	range:                 [2]string,
	value:                 string, // for some things the implementation will select value
	library_property_type: LefLibraryProperties, // prefixed with version num like 'LEF58_' for v5.8
}

LefMacro :: struct {
	name:                string,
	class:               LefMacroClass,
	fixed_mask:          bool,
	foreign_cell:        LefMacroForeignCell,
	origin:              [2]LefDistance, // TODO(rahul): Maybe lefcoord?
	electric_equivalent: ^LefMacro, // `EEG macroName` (Electrically equivalent, used for multiple implementations of same OR gate, etc.)
	size:                LefSizeWidthByHeight,
	symmetry:            LefPlacementSiteSymmetry,
	site:                int, // Index in placement_sites, or -1.
	pins:                []LefMacroPin,
	obstruction:         LefRange,
	properties:          [dynamic]LefProperty,
	// TODO(rahul): Bunch of other things within each macro
}

LefMacroForeignOffsetOrientation :: struct {
	x_value:     i32,
	y_value:     i32,
	orientation: LefPlacementSiteOrient, // Default value is N
}

LefMacroPinUse :: enum {
	SIGNAL, // default
	ANALOG,
	POWER,
	GROUND,
	CLOCK,
}

LefMacroPin :: struct {
	name:          string,
	net_expr:      string,
	direction:     LefMacroPinDirection,
	ports:         LefRange,
	shape:         enum u8 {
		None,
		ABUTMENT,
		RING,
		FEEDTHRU,
	},
	antenna_areas: LefRange,
	use:           LefMacroPinUse,
	// taper_rule: LefTaperRule,
	// other pin statements
}

LefRange :: struct {
	first, count: int,
}
LefPortClass :: enum u8 {
	NONE,
	CORE,
	BUMP,
}
LefPort :: struct {
	using shapes: LefRange,
	class:        LefPortClass,
}
LefGeometrySpacing :: struct {
	shapes:  LefRange,
	spacing: LefDistance,
}
LefRect :: struct {
	lo, hi: [2]LefDistance,
}
LefShape :: struct {
	layer:          LefLayerIndex,
	kind:           enum u8 {
		Rect,
		Polygon,
	},
	using geometry: struct #raw_union {
		rect:    LefRect,
		polygon: LefRange,
	}, 	// Polygon vertices in polygon_points.
}
LefPinAntennaArea :: struct {
	using value: struct #raw_union {
		area:  LefArea,
		ratio: f64,
	},
	layer:       LefLayerIndex, // -1 means all layers
	model:       LefAntennaModel,
	kind:        enum u8 {
		ANTENNAGATEAREA,
		ANTENNADIFFAREA,
		ANTENNAPARTIALCUTAREA,
		ANTENNAPARTIALMETALAREA,
		ANTENNAPARTIALMETALSIDEAREA,
		ANTENNAMAXAREACAR,
		ANTENNAMAXCUTCAR,
		ANTENNAMAXSIDEAREACAR,
	},
}

LefMacroPinDirection :: enum {
	INPUT,
	OUTPUT,
	INOUT,
}

LefMacroClass :: enum {
	// Core types
	CORE, // default class if unspecified
	CORE_FEEDTHRU,
	CORE_TIEHIGH,
	CORE_TIELOW,
	CORE_SPACER,
	CORE_ANTENNACELL,
	CORE_WELLTAP,
	// Cover Types
	COVER,
	COVER_BUMP,
	// Ring Type
	RING,
	// Block Types
	BLOCK,
	BLOCK_BLACKBOX,
	BLOCK_SOFT,
	// Pad Types
	PAD,
	PAD_INPUT,
	PAD_OUTPUT,
	PAD_INOUT,
	PAD_POWER,
	PAD_SPACER,
	PAD_AREAIO,
	// Endcap Types
	ENDCAP_PRE,
	ENDCAP_POST,
	ENDCAP_TOPLEFT,
	ENDCAP_TOPRIGHT,
	ENDCAP_BOTTOMLEFT,
	ENDCAP_BOTTOMRIGHT,
}

LefMaxViaStack :: struct {
	value:            int,
	bottom_top_layer: []LefLayer, // instead of layer index just store slice
}

LefNonDefaultRule :: struct {
	name:          string,
	layers:        [dynamic]struct {
		layer: LefLayerIndex,
		width: LefDistance,
	},
	use_via_rules: [dynamic]string, // retain names even for rules not in the tech file
	diag_width:    f64, // diagonal width for layerName when 45 degree routing used (microns)
	hard_spacing:  bool, // if true, then any spacing values violating requirements are treated as 'hard' violations instead of soft errors
	min_cuts:      LefLayerMinCuts,
}

LefUnit :: distinct i64

// *CURRENTLY* , all LefUnits apart from distance (DATABASE) and CAPACITANCE are fixed
LefUnitType :: enum {
	TIME, // default 1 ns = 1000 DBUs
	CAPACITANCE, // default 1 pF = 1,000,000 DBUs (user can override)
	RESISTANCE, // default 1 ohm = 10,000 DBUs
	POWER, // default 1 milliwatt = 10,000 DBUs
	CURRENT, // default 1 milliamp = 10,000 DBUs
	VOLTAGE, // default 1 volt = 1000 DBUs
	DATABASE, // (distance) User defined
	FREQUENCY, // default 1 ns = 10,000 DBUs
}

// How many units = 1 micron
LefConvertFactorDistanceMicrons :: enum {
	DBU_100,
	DBU_200,
	DBU_400,
	DBU_800,
	DBU_1000,
	DBU_2000,
	DBU_4000,
	DBU_8000,
	DBU_10000,
	DBU_20000,
}

// Grow across the whole ordered tech + cell stack. Persistent ranges use indices, not pointers into these buffers.
LefImport :: struct {
	shapes, via_shapes: [dynamic]LefShape,
	geometry_spacing:   [dynamic]LefGeometrySpacing,
	ports:              [dynamic]LefPort,
	polygon_points:     [dynamic][2]LefDistance,
	pin_antenna_areas:  [dynamic]LefPinAntennaArea,
	macros:             [dynamic]LefMacro,
	pins:               [dynamic]LefMacroPin, // reused for each macro
	row_pattern:        [dynamic]LefPlacementSiteRowPattern, // reused for each site
}

lef_read_files :: proc(filepaths: []string, allocator: mem.Allocator) -> LefDatabase {
	scratch: virtual.Arena
	ensure(virtual.arena_init_growing(&scratch) == nil, "Cannot initialize LEF scratch arena")
	defer virtual.arena_destroy(&scratch)
	build: LefImport
	lef_database := LefDatabase {
		version                  = LefVersion{},
		bus_bit_chars            = LEF_DEFAULT_BUS_BIT_CHARS,
		clearance_measure        = LEF_DEFAULT_CLEARANCE_MEASURE,
		divider_char             = LEF_DEFAULT_DIVIDER_CHAR,
		units                    = [LefUnitType]LefUnit{},
		placement_sites          = make([dynamic]LefPlacementSite, allocator), // TODO(rahul): makes sense for soa but things will be in macros
		use_min_spacing          = false, // default false since reccomended in spec
		extensions               = make([dynamic]LefExtension, allocator), // store all extensions in this
		fixed_mask               = false, // default false, make true if sttmt found
		layers                   = make([dynamic]LefLayer, allocator),
		layer_ids                = make(map[string]LefLayerIndex, allocator),
		vias                     = make([dynamic]LefVia, allocator),
		via_rules                = make([dynamic]LefViaRule, allocator),
		property_definitions     = make([dynamic]LefPropertyDefinitions, allocator),
		manufacturing_grid_value = 0, // not sure yet if good to start w 0 default
		max_via_stack            = LefMaxViaStack{},
		same_net_spacing         = make([dynamic]LefSameNetSpacing, allocator),
		non_default_rules        = make([dynamic]LefNonDefaultRule, allocator),
	}
	{
		context.allocator = virtual.arena_allocator(&scratch) // Build arrays inherit this on first append.
		for path in filepaths { lef_read_file_into_database(path, allocator, &lef_database, &build) }
	}
	lef_database.polygon_points = slice.clone(build.polygon_points[:], allocator) or_else panic("Cannot allocate LEF polygon points")
	lef_database.shapes = slice.clone(build.shapes[:], allocator) or_else panic("Cannot allocate LEF shapes")
	lef_database.via_shapes = slice.clone(build.via_shapes[:], allocator) or_else panic("Cannot allocate LEF via shapes")
	lef_database.geometry_spacing = slice.clone(build.geometry_spacing[:], allocator) or_else panic("Cannot allocate LEF geometry spacing")
	lef_database.ports = slice.clone(build.ports[:], allocator) or_else panic("Cannot allocate LEF ports")
	lef_database.pin_antenna_areas = slice.clone(build.pin_antenna_areas[:], allocator) or_else panic("Cannot allocate LEF antenna areas")
	lef_database.macros = slice.clone(build.macros[:], allocator) or_else panic("Cannot allocate LEF macros")
	return lef_database
}

@(private = "file")
lef_read_file_into_database :: proc(filepath: string, allocator: mem.Allocator, lef_database: ^LefDatabase, build: ^LefImport) {
	resolved_lef_path := filepath
	if len(resolved_lef_path) == 0 {
		fmt.println("Please select a lef file")
		file_picker_request := file_picker.File_Picker_Request {
			mode  = .Open_File,
			title = "Select lef file",
		}
		resolved_lef_path = file_picker.pick_path(file_picker_request)
	}
	ensure(len(resolved_lef_path) > 0, "Program terminated as you did not select a liberty file")

	file, err := os.open(resolved_lef_path)
	if err != nil { panic(fmt.tprintf("Cannot open LEF file %s: %v", resolved_lef_path, err)) }
	defer os.close(file)
	l := LefCursor {
		db_allocator = allocator,
		build        = build,
	}
	scratch: virtual.Arena
	ensure(virtual.arena_init_growing(&scratch) == nil)
	defer virtual.arena_destroy(&scratch)
	{
		context.allocator = virtual.arena_allocator(&scratch)
		ensure(lexer_stream_init(&l.lexer, os.to_stream(file), resolved_lef_path), "Cannot start LEF reader")
	}
	defer lexer_stream_destroy(&l.lexer)
	for lef_peek(&l).kind != .EOF {
		lef_handle_statement(&l, lef_database, allocator)
	}
	if problem := lexer_stream_error(&l.lexer); problem != nil { panic(fmt.tprintf("Cannot read LEF file %s: %v", resolved_lef_path, problem)) }
}

LefTokenKind :: enum {
	EOF,
	Ident,
	Number,
	Quoted,
	Semicolon,
	LParen,
	RParen,
}
LefToken :: struct {
	kind:  LefTokenKind,
	start: int, // Absolute byte offset for diagnostics.
	text:  []byte,
	line:  u32,
}
LefCursor :: struct {
	lexer:        Lexer,
	build:        ^LefImport,
	db_allocator: mem.Allocator, // Token text borrows the input; only stored strings are cloned here.
	token:        LefToken,
	has_token:    bool,
}

lef_next_token :: proc(l: ^Lexer) -> LefToken {
	for {
		lexer_skip_newlines_and_whitespaces(l)
		if lexer_peek(l) != LEF_COMMENT { break }
		for lexer_available(l) && lexer_peek(l) != '\n' && lexer_peek(l) != '\r' { lexer_advance(l) }
	}
	t := LefToken {
		start = l.idx + (l.stream.base if l.stream != nil else 0),
		line  = l.newlines + 1,
	}
	if !lexer_available(l) { return t }
	lexer_token_begin(l)
	defer lexer_token_end(l)
	c := lexer_peek(l)
	switch {
	case c == '"':
		t.kind = .Quoted
		lexer_scan_quoted(l, escapes = false)
	case lexer_is_ident_start(c) || c == '\\':
		t.kind = .Ident
		for lexer_available(l) {
			ch := lexer_peek(l)
			if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == ';' || ch == '(' || ch == ')' || ch == '#' { break }
			if ch == '\\' && lexer_available(l, 1) { lexer_advance(l) }
			lexer_advance(l)
		}
	case lexer_is_digit(c) || c == '.' || c == '-' || c == '+':
		t.kind = .Number
		if c == '-' || c == '+' { lexer_advance(l) }
		digits := 0
		for lexer_is_digit(lexer_peek(l)) { lexer_advance(l); digits += 1 }
		if lexer_peek(l) == '.' {
			lexer_advance(l)
			for lexer_is_digit(lexer_peek(l)) { lexer_advance(l); digits += 1 }
		}
		lexer_ensure(l, digits > 0, "Expected decimal number")
		if lexer_peek(l) == 'e' || lexer_peek(l) == 'E' {
			lexer_advance(l)
			if lexer_peek(l) == '+' || lexer_peek(l) == '-' { lexer_advance(l) }
			lexer_ensure(l, lexer_is_digit(lexer_peek(l)), "Expected decimal exponent")
			for lexer_is_digit(lexer_peek(l)) { lexer_advance(l) }
		}
	case c == ';':
		t.kind = .Semicolon; lexer_advance(l)
	case c == '(':
		t.kind = .LParen; lexer_advance(l)
	case c == ')':
		t.kind = .RParen; lexer_advance(l)
	case: lexer_panic(l, "Unexpected LEF character")
	}
	t.text = l.src[l.start:l.idx]
	return t
}

lef_peek :: #force_inline proc(l: ^LefCursor) -> LefToken {
	if !l.has_token { l.token = lef_next_token(&l.lexer); l.has_token = true }
	return l.token
}

lef_expect :: #force_inline proc(l: ^LefCursor, kind: LefTokenKind, keyword := true) -> string {
	t := lef_peek(l)
	if t.kind != kind { lef_panic(l, fmt.tprintf("Expected %v, found %v", kind, t.kind)) }
	l.has_token = false
	text := string(t.text)
	if kind == .Quoted { return text[1:len(text) - 1] }
	if kind == .Ident && keyword {
		for &c in t.text { if c >= 'a' && c <= 'z' { c -= 32 } }
	}
	return text
}

lef_name :: #force_inline proc(l: ^LefCursor) -> string { return lef_expect(l, .Ident, keyword = false) }
lef_owned_name :: #force_inline proc(l: ^LefCursor) -> string { return strings.clone(lef_name(l), l.db_allocator) }

lef_layer_ref :: proc(l: ^LefCursor, db: ^LefDatabase, allow_unresolved := false) -> LefLayerIndex {
	name := lef_name(l)
	id, found := db.layer_ids[name]
	if !found && allow_unresolved {
		name = strings.clone(name, l.db_allocator)
		id = LefLayerIndex(len(db.layers))
		db.layer_ids[name] = id
		append(&db.layers, LefLayer{name = name})
	} else if !found || (!allow_unresolved && db.layers[id].layer_data == nil) {
		lef_panic(l, fmt.tprint("Undefined layer", name))
	}
	return id
}

lef_panic :: proc(l: ^LefCursor, err_msg: string) {
	panic(fmt.tprintf("%s at byte %d in '%s' on line %d", err_msg, l.token.start, l.lexer.filepath, l.token.line))
}

lef_ensure :: #force_inline proc(l: ^LefCursor, condition: bool, err_msg: string) {
	if !condition {
		lef_panic(l, err_msg)
	}
}

lef_handle_statement :: proc(l: ^LefCursor, lef_database: ^LefDatabase, allocator: mem.Allocator = context.temp_allocator) {
	ident := lef_expect(l, .Ident)
	switch ident {
	case "VERSION": lef_set_config_version(l, lef_database)
	case "BUSBITCHARS": lef_set_config_bus_bit_chars(l, lef_database)
	case "DIVIDERCHAR": lef_set_config_divider_char(l, lef_database)
	case "UNITS": lef_set_config_units(l, lef_database)
	case "MANUFACTURINGGRID": lef_set_config_manufacturing_grid(l, lef_database)
	case "USEMINSPACING": lef_set_config_use_min_spacing(l, lef_database)
	case "CLEARANCEMEASURE": lef_set_config_clearance_measure(l, lef_database)
	case "PROPERTYDEFINITIONS": lef_set_config_property_definitions(l, lef_database)
	case "FIXEDMASK":
		lef_database.fixed_mask = true; lef_consume_statement_end(l)
	case "NAMESCASESENSITIVE":
		lef_ensure(l, lef_expect(l, .Ident) == "ON", "Only case-sensitive LEF names supported")
		lef_consume_statement_end(l)
	case "NOWIREEXTENSIONATPIN":
		// Obsolete since 5.6; accepted by the reference reader.
		setting := lef_expect(l, .Ident)
		lef_ensure(l, setting == "ON" || setting == "OFF", "Expected ON or OFF")
		lef_consume_statement_end(l)
	case "LAYER": lef_create_layer(l, lef_database, allocator)
	case "MAXVIASTACK": // Parse int + check if lower/upper bound given else applies to all
	case "VIA": lef_create_via(l, lef_database)
	case "VIARULE": lef_create_viarule(l, lef_database)
	case "NONDEFAULTRULE": lef_read_ndr(l, lef_database, allocator)
	case "SPACING":
		for {
			keyword := lef_expect(l, .Ident)
			if keyword == "END" { break }
			lef_ensure(l, keyword == "SAMENET", "Expected SAMENET")
			r: LefSameNetSpacing
			for &layer in r.layers { layer = lef_layer_ref(l, lef_database) }
			r.spacing = lef_scan_distance(l, lef_database)
			if lef_peek(l).kind == .Ident { lef_ensure(l, lef_expect(l, .Ident) == "STACK", "Expected STACK"); r.stack = true }
			lef_consume_statement_end(l)
			append(&lef_database.same_net_spacing, r)
		}
		lef_ensure(l, lef_expect(l, .Ident) == "SPACING", "Expected END SPACING")
	case "SITE": lef_create_macro_placement_site(l, lef_database)
	case "MACRO": lef_create_macro(l, lef_database, allocator)
	case "BEGINEXT": // Parse from BEGINEXT to ENDEXT
	case "END": lef_ensure(l, lef_expect(l, .Ident) == "LIBRARY", "Expected END LIBRARY")
	case: lef_panic(l = l, err_msg = fmt.tprintf("Found unimplemented keyword %s", ident))
	}
}

/* Start set config functions */

lef_set_config_bus_bit_chars :: proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	delimiters := lef_expect(l, .Quoted)
	lef_ensure(l = l, condition = len(delimiters) == 2, err_msg = "Found more than 2 chars in bus bit chars")
	lef_database.bus_bit_chars[0] = delimiters[0]
	lef_database.bus_bit_chars[1] = delimiters[1]
	lef_consume_statement_end(l)
}

lef_set_config_divider_char :: proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	divider := lef_expect(l, .Quoted)
	lef_ensure(l = l, condition = len(divider) == 1, err_msg = "Divider should be a single char")
	lef_database.divider_char = divider[0]
	lef_consume_statement_end(l)
}

lef_set_config_version :: #force_inline proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	version := lef_expect(l, .Number)
	lef_ensure(l, len(version) >= 3 && version[1] == '.', "Expected major.minor version")
	for i in 2 ..< len(version) { lef_ensure(l, lexer_is_digit(version[i]), "Invalid minor version") }
	switch version[0] {
	case '5': lef_database.version = .LEF_57 if version == "5.7" else .LEF_58
	case '6': lef_database.version = .LEF_60 // TODO(rahul) : Handle minor versions
	case: lef_panic(l, "We don't handle the lef version used")
	}
	lef_consume_statement_end(l)
}

// TODO(rahul): this function is only stubbed for now, fix it for all cases
lef_set_config_property_definitions :: proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	set_prop_def_loop: for {
		prop_def: LefPropertyDefinitions = {}
		object_type := lef_expect(l, .Ident)
		if object_type == "END" {
			lef_ensure(l, lef_expect(l, .Ident) == "PROPERTYDEFINITIONS", "Expected END PROPERTYDEFINITIONS")
			break set_prop_def_loop
		}
		value, ok := reflect.enum_from_name(LefPropertyDefinitionObjectType, object_type)
		lef_ensure(l, ok, "Unknown property definition object type")
		prop_def.object_type = value
		prop_def.property_name = lef_owned_name(l)
		property_type := lef_expect(l, .Ident)
		switch property_type {
		case "INTEGER": prop_def.property_type = int{}
		case "REAL": prop_def.property_type = f64{}
		case "STRING": prop_def.property_type = string{}
		case: lef_panic(l, "Unknown property definition property type")
		}
		kind := lef_peek(l).kind
		if kind == .Ident || kind == .Quoted || kind == .Number { prop_def.value = strings.clone(lef_expect(l, kind), l.db_allocator) }
		lef_consume_statement_end(l)
		append(&lef_database.property_definitions, prop_def)
	}
}

lef_set_config_units :: proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	set_units_loop: for {
		unit_string := lef_expect(l, .Ident)
		if unit_string == "END" {
			lef_ensure(l, lef_expect(l, .Ident) == "UNITS", "Expected END UNITS")
			break set_units_loop
		}
		unit_kind, ok := reflect.enum_from_name(LefUnitType, unit_string)
		if !ok { lef_panic(l, fmt.tprint("Unkown unit type", unit_string)) }
		unit_name := lef_expect(l, .Ident)
		lef_ensure(l = l, condition = unit_name == LEF_EXPECTED_UNITS[unit_kind], err_msg = "Wrong unit for type")
		value := lef_scan_decimal_scaled_i64(l, 1)
		lef_ensure(l, value > 0, "Unit conversion factor must be positive")
		lef_database.units[unit_kind] = LefUnit(value)
		lef_consume_statement_end(l)
	}
}

lef_set_config_manufacturing_grid :: proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	dbu_per_micron := i64(lef_database.units[.DATABASE])
	lef_ensure(l, dbu_per_micron > 0, "DATABASE MICRONS must precede MANUFACTURINGGRID")
	lef_database.manufacturing_grid_value = LefDistance(lef_scan_decimal_scaled_i64(l, dbu_per_micron))
	lef_ensure(l, lef_database.manufacturing_grid_value > 0, "Manufacturing grid must be positive")
	lef_consume_statement_end(l)
}

lef_set_config_clearance_measure :: #force_inline proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	lef_database.clearance_measure = .MAXXY if lef_expect(l, .Ident) == "MAXXY" else .EUCLIDEAN
	lef_consume_statement_end(l)
}

lef_set_config_use_min_spacing :: proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	lef_ensure(l = l, condition = lef_expect(l, .Ident) == "OBS", err_msg = "No OBS keyword after USEMINSPACING")
	min_spacing_bool := lef_expect(l, .Ident)
	lef_ensure(l = l, condition = (min_spacing_bool == "ON" || min_spacing_bool == "OFF"), err_msg = "obs is something other than on/off")
	lef_database.use_min_spacing = (min_spacing_bool == "ON")
	lef_consume_statement_end(l)
}

/* End set config functions */

/* Begin LEF data structure creation */

// SITE siteName
// CLASS {PAD | CORE} ;
// [SYMMETRY {X | Y | R90} ... ;]
// [ROWPATTERN {previousSiteName siteOrient} ... ;]
// SIZE width BY height ;
// END siteName

// SITE Fsite
// CLASS CORE ;
// SIZE 4.0 BY 7.0 ; #4.0 um width, 7.0 um height
// END Fsite
// SITE Lsite
// CLASS CORE ;
// SIZE 6.0 BY 7.0 ; #6.0 um width, 7.0 um height
// END Lsite
// SITE mySite
// ROWPATTERN Fsite N Lsite N Lsite FS ; #Pattern of F + L + flipped L
// SIZE 16.0 BY 7.0 ; #Width = width(F + L + L)
// END mySite
lef_create_macro_placement_site :: proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	created_site := LefPlacementSite {
		site_name = LefPlacementSiteName(lef_owned_name(l)),
	}
	placement_loop: for {
		placement_keyword := lef_expect(l, .Ident)
		switch placement_keyword {
		case "CLASS":
			placement_class := lef_expect(l, .Ident)
			lef_ensure(l = l, condition = placement_class == "CORE" || placement_class == "PAD", err_msg = "Unexpected placement class")
			created_site.site_class = .CORE if placement_class == "CORE" else .PAD
		case "SIZE":
			dbu_per_micron := i64(lef_database.units[.DATABASE])
			lef_ensure(l, dbu_per_micron > 0, "DATABASE MICRONS must precede SITE SIZE")
			created_site.size.size_width_dbu = lef_scan_distance(l, lef_database)
			by_keyword := lef_expect(l, .Ident)
			lef_ensure(l = l, condition = by_keyword == "BY", err_msg = "No BY keyword between width/length")
			created_site.size.size_height_dbu = lef_scan_distance(l, lef_database)
		case "SYMMETRY": symmetry_loop: for {
					if lef_peek(l).kind == .Semicolon { break symmetry_loop }
					sym_type := lef_expect(l, .Ident)
					sym_type_enum, ok := reflect.enum_from_name(LefPlacementSiteSymmetry, sym_type)
					if !ok { lef_panic(l, fmt.tprint("Invalid symmetry type", sym_type)) }
					created_site.symmetry |= sym_type_enum
				}
		case "ROWPATTERN":
			for lef_peek(l).kind != .Semicolon {
				name := LefPlacementSiteName(lef_owned_name(l))
				text := lef_expect(l, .Ident)
				orient, ok := reflect.enum_from_name(LefPlacementSiteOrient, text)
				if !ok { lef_panic(l, fmt.tprint("Unknown site orient", text)) }
				append(&l.build.row_pattern, LefPlacementSiteRowPattern{name, orient})
			}
		case "END":
			lef_consume_section_end(l, string(created_site.site_name))
			break placement_loop
		case: lef_panic(l, fmt.tprint("Unhandled keyword", placement_keyword, "in create_macro_placement for site", created_site.site_name))
		}
		lef_consume_statement_end(l)
	}
	created_site.row_pattern = slice.clone(l.build.row_pattern[:], l.db_allocator) or_else panic("Cannot allocate LEF row pattern")
	clear(&l.build.row_pattern)
	for &site in lef_database.placement_sites {
		if site.unresolved && site.site_name == created_site.site_name { site = created_site; return }
	}
	append(&lef_database.placement_sites, created_site)
}

lef_create_macro :: proc(l: ^LefCursor, lef_database: ^LefDatabase, allocator: mem.Allocator) {
	/* Scan macro name and other things within MACRO section and create / append to dynamic macro array */
	macro := LefMacro {
		name       = lef_owned_name(l),
		class      = .CORE, // default class
		fixed_mask = false, // default
		site       = -1,
		properties = make([dynamic]LefProperty, 0, 0, allocator),
	}
	macro_loop: for {
		keyword := lef_expect(l, .Ident)
		switch keyword {
		case "CLASS":
			name: [dynamic; 64]byte
			class := lef_expect(l, .Ident)
			lef_ensure(l, append(&name, class) == len(class), "Unknown macro class")
			if lef_peek(l).kind != .Semicolon {
				subclass := lef_expect(l, .Ident)
				lef_ensure(l, append(&name, "_", subclass) == 1 + len(subclass), "Unknown macro class")
			}
			value, ok := reflect.enum_from_name(LefMacroClass, string(name[:]))
			if !ok { lef_panic(l, fmt.tprintf("Unknown macro class %s", string(name[:]))) }
			macro.class = value
		case "ORIGIN":
			// TODO(rahul): Fix this implementation, cz origin shifts macro so its not a distance
			macro.origin[0] = lef_scan_distance(l, lef_database)
			macro.origin[1] = lef_scan_distance(l, lef_database)
		case "FIXEDMASK": macro.fixed_mask = true
		case "SYMMETRY": symmetry_loop: for {
					if lef_peek(l).kind == .Semicolon { break symmetry_loop }
					sym_type := lef_expect(l, .Ident)
					sym_type_enum, ok := reflect.enum_from_name(LefPlacementSiteSymmetry, sym_type)
					if !ok { lef_panic(l, fmt.tprint("Invalid symmetry type", sym_type)) }
					macro.symmetry |= sym_type_enum
				}
		case "SITE":
			placement_site_name := LefPlacementSiteName(lef_name(l))
			macro.site = -1
			for site, i in lef_database.placement_sites { if placement_site_name == site.site_name { macro.site = i; break } }
			if macro.site < 0 {
				macro.site = len(lef_database.placement_sites)
				append(
					&lef_database.placement_sites,
					LefPlacementSite {
						site_name = LefPlacementSiteName(strings.clone(string(placement_site_name), l.db_allocator)),
						unresolved = true,
					},
				)
			}
		case "FOREIGN":
			macro.foreign_cell.name = lef_owned_name(l)
			if lef_peek(l).kind != .Semicolon {
				macro.foreign_cell.points[0] = lef_scan_distance(l, lef_database)
				macro.foreign_cell.points[1] = lef_scan_distance(l, lef_database)
			}
		case "SIZE":
			dbu_per_micron := i64(lef_database.units[.DATABASE])
			lef_ensure(l, dbu_per_micron > 0, "DATABASE MICRONS must precede SITE SIZE")
			macro.size.size_width_dbu = lef_scan_distance(l, lef_database)
			by_keyword := lef_expect(l, .Ident)
			lef_ensure(l = l, condition = by_keyword == "BY", err_msg = "No BY keyword between width/length")
			macro.size.size_height_dbu = lef_scan_distance(l, lef_database)
		case "PIN":
			lef_add_pin_to_macro(l, lef_database, &macro)
			continue macro_loop
		case "OBS":
			macro.obstruction = lef_read_geometries(l, lef_database)
			continue macro_loop
		case "PROPERTY": lef_read_properties(l, lef_database, .MACRO, &macro.properties)
		case "END": break macro_loop
		case: lef_panic(l, fmt.tprint("Unsupported MACRO statement", keyword))
		}
		lef_consume_statement_end(l)
	}
	lef_consume_section_end(l, macro.name)
	macro.pins = slice.clone(l.build.pins[:], allocator) or_else panic("Cannot allocate LEF pins")
	clear(&l.build.pins)
	append(&l.build.macros, macro)
}

lef_add_pin_to_macro :: proc(l: ^LefCursor, lef_database: ^LefDatabase, macro: ^LefMacro) {
	pin := LefMacroPin {
		name = lef_owned_name(l),
		ports = {first = len(l.build.ports)},
		antenna_areas = {first = len(l.build.pin_antenna_areas)},
	}
	model := LefAntennaModel.OXIDE1
	pin_loop: for {
		keyword := lef_expect(l, .Ident)
		switch keyword {
		case "DIRECTION":
			pin_direction_string := lef_expect(l, .Ident)
			pin_direction, ok := reflect.enum_from_name(LefMacroPinDirection, pin_direction_string)
			if !ok { lef_panic(l, fmt.tprint("Unknown pin direction", pin_direction_string)) }
			pin.direction = pin_direction
		case "SHAPE":
			shape, ok := reflect.enum_from_name(type_of(pin.shape), lef_expect(l, .Ident))
			lef_ensure(l, ok, "Expected ABUTMENT, RING or FEEDTHRU")
			pin.shape = shape
		case "NETEXPR": pin.net_expr = strings.clone(lef_expect(l, .Quoted), l.db_allocator)
		case "ANTENNAMODEL": model = lef_read_oxide(l)
		case "ANTENNAGATEAREA",
		     "ANTENNADIFFAREA",
		     "ANTENNAPARTIALCUTAREA",
		     "ANTENNAPARTIALMETALAREA",
		     "ANTENNAPARTIALMETALSIDEAREA",
		     "ANTENNAMAXAREACAR",
		     "ANTENNAMAXCUTCAR",
		     "ANTENNAMAXSIDEAREACAR":
			entry := LefPinAntennaArea {
				model = .All,
				layer = -1,
			}
			entry.kind, _ = reflect.enum_from_name(type_of(entry.kind), keyword)
			switch keyword {
			case "ANTENNAMAXAREACAR", "ANTENNAMAXCUTCAR", "ANTENNAMAXSIDEAREACAR":
				entry.model = model
				entry.ratio = lef_scan_layer_real(l)
				lef_ensure(l, lef_peek(l).kind == .Ident, "Antenna CAR requires LAYER")
			case "ANTENNAGATEAREA":
				entry.model = model; entry.area = lef_scan_area(l, lef_database)
			case: entry.area = lef_scan_area(l, lef_database)
			}
			if lef_peek(l).kind != .Semicolon {
				lef_ensure(l, lef_expect(l, .Ident) == "LAYER", "Expected LAYER")
				entry.layer = lef_layer_ref(l, lef_database)
			}
			append(&l.build.pin_antenna_areas, entry)
			pin.antenna_areas.count += 1
		case "USE":
			use_str := lef_expect(l, .Ident)
			use_enum, ok := reflect.enum_from_name(LefMacroPinUse, use_str)
			lef_ensure(l, ok, "Failed to convert use enum for pin usage")
			pin.use = use_enum
		case "PORT":
			port: LefPort
			port.shapes = lef_read_geometries(l, lef_database, &port.class)
			append(&l.build.ports, port)
			pin.ports.count += 1
			continue pin_loop
		case "END": break pin_loop
		case: lef_panic(l, fmt.tprintf("Unhandled keyword %s for pin %s for macro %s", keyword, pin.name, macro.name))
		}
		lef_consume_statement_end(l)
	}
	lef_consume_section_end(l, pin.name)
	append(&l.build.pins, pin)
}

// LEF 6.0, Layer Geometries: each LAYER applies to subsequent shapes in this PORT or OBS.
lef_read_geometries :: proc(l: ^LefCursor, db: ^LefDatabase, class: ^LefPortClass = nil) -> LefRange {
	first := len(l.build.shapes)
	layer := LefLayerIndex(-1)
	override := -1
	for {
		keyword := lef_expect(l, .Ident)
		switch keyword {
		case "CLASS":
			lef_ensure(l, class != nil && layer == -1, "Expected CLASS at start of PORT")
			value, ok := reflect.enum_from_name(LefPortClass, lef_expect(l, .Ident))
			lef_ensure(l, ok, "Expected NONE, CORE or BUMP")
			class^ = value
		case "LAYER":
			layer = lef_layer_ref(l, db, allow_unresolved = true)
			override = -1
			if lef_peek(l).kind != .Semicolon {
				lef_ensure(l, lef_expect(l, .Ident) == "SPACING", "Expected layer SPACING")
				override = len(l.build.geometry_spacing)
				append(&l.build.geometry_spacing, LefGeometrySpacing{{len(l.build.shapes), 0}, lef_scan_distance(l, db)})
			}
		case "RECT", "POLYGON":
			append(&l.build.shapes, lef_read_shape(l, db, layer, keyword))
			if override >= 0 { l.build.geometry_spacing[override].shapes.count += 1 }
		case "END": return {first, len(l.build.shapes) - first}
		case: lef_panic(l, fmt.tprint("Unsupported layer geometry", keyword))
		}
		lef_consume_statement_end(l)
	}
}

lef_read_shape :: proc(l: ^LefCursor, db: ^LefDatabase, layer: LefLayerIndex, keyword: string) -> LefShape {
	lef_ensure(l, layer >= 0, "Geometry must follow LAYER")
	if keyword == "RECT" {
		shape := LefShape {
			layer = layer,
			kind  = .Rect,
		}
		shape.rect.lo = {lef_scan_distance(l, db), lef_scan_distance(l, db)}
		shape.rect.hi = {lef_scan_distance(l, db), lef_scan_distance(l, db)}
		return shape // Caller consumes the required semicolon immediately after the two corners.
	}
	start := len(l.build.polygon_points)
	for lef_peek(l).kind != .Semicolon {
		x := lef_scan_distance(l, db)
		y := lef_scan_distance(l, db)
		append(&l.build.polygon_points, [2]LefDistance{x, y})
	}
	n := len(l.build.polygon_points) - start
	lef_ensure(l, n >= 3, "Polygon requires at least three points")
	return {layer = layer, kind = .Polygon, polygon = {start, n}}
}

lef_create_layer :: proc(l: ^LefCursor, lef_database: ^LefDatabase, lef_allocator: mem.Allocator) {
	new_layer: LefLayer
	new_layer.name = lef_owned_name(l)
	lef_ensure(l = l, condition = lef_expect(l, .Ident) == "TYPE", err_msg = "Layer type not defined right after LAYER keyword")
	layer_type := strings.clone(lef_expect(l, .Ident)) // Retain through a repeated TYPE in this layer.
	context.allocator = lef_allocator // all nested rule lists live with the database
	switch layer_type {
	case "CUT": new_layer.layer_data = LefCutLayer{}
	case "MASTERSLICE": new_layer.layer_data = LefMastersliceOverlapLayer {
				type = .MASTERSLICE,
			}
	case "OVERLAP": new_layer.layer_data = LefMastersliceOverlapLayer {
				type = .OVERLAP,
			}
	case "IMPLANT": new_layer.layer_data = LefImplantLayer{}
	case "ROUTING": new_layer.layer_data = LefRoutingLayer{}
	case: lef_panic(l, "Unknown layer type")
	}
	lef_consume_statement_end(l)

	// set defaults
	new_layer.manufacturing_grid = lef_database.manufacturing_grid_value // Set default val if manufacturing grid not present
	new_layer.mask = .SINGLE // not specified

	layer_loop: for {
		layer_property := lef_expect(l, .Ident)
		switch layer_property {
		case "END": break layer_loop
		case "TYPE": // ASAP7 restates M7's TYPE within the same layer.
				lef_ensure(l, lef_expect(l, .Ident) == layer_type, "Conflicting layer TYPE")
		case "MANUFACTURINGGRID": new_layer.manufacturing_grid = lef_scan_distance(l, lef_database) // override default
		case "PROPERTY": lef_read_properties(l, lef_database, .LAYER, &new_layer.properties)
		case "MASK":
			mask_num := lef_expect(l, .Number)
			lef_ensure(l, mask_num == "2" || mask_num == "3", "Invalid mask num in layer")
			new_layer.mask = .DOUBLE_MASK if mask_num == "2" else .TRIPLE_MASK
		case: // If not any of common types, has to be layer data (or invalid type)
				switch &layer in new_layer.layer_data {
				case LefCutLayer: switch layer_property {
						case: lef_panic(l, fmt.tprint("Unhandled layer property", layer_property, "for", layer_type))
						case "SPACING":
							spacing := lef_scan_distance(l, lef_database)
							if lef_peek(l).kind == .Semicolon { layer.min_spacing = spacing } else {
								lef_ensure(l, lef_expect(l, .Ident) == "ADJACENTCUTS", "Expected ADJACENTCUTS")
								cuts := lef_scan_decimal_scaled_i64(l, 1)
								lef_ensure(l, cuts >= 2 && cuts <= 4, "Invalid adjacent cut count")
								lef_ensure(l, lef_expect(l, .Ident) == "WITHIN", "Expected WITHIN")
								append(&layer.adjacent, {int(cuts), lef_scan_distance(l, lef_database), spacing})
							}
						case "ARRAYSPACING":
							lef_ensure(l, lef_expect(l, .Ident) == "CUTSPACING", "Expected CUTSPACING")
							spacing := lef_scan_distance(l, lef_database)
							for {
								lef_ensure(l, lef_expect(l, .Ident) == "ARRAYCUTS", "Expected ARRAYCUTS")
								cuts := lef_scan_decimal_scaled_i64(l, 1)
								lef_ensure(l, cuts > 0 && lef_expect(l, .Ident) == "SPACING", "Expected positive cut count and SPACING")
								append(&layer.array_spacing, {int(cuts), spacing, lef_scan_distance(l, lef_database)})
								if lef_peek(l).kind == .Semicolon { break }
							}
						case "WIDTH": layer.min_width = lef_scan_distance(l, lef_database)
						case "ENCLOSURE", "PREFERENCLOSURE":
							enclosure := LefCutEnclosure {
								preferred = layer_property == "PREFERENCLOSURE",
							}
							if lef_peek(l).kind == .Ident {switch lef_expect(l, .Ident) {
								case "ABOVE": enclosure.side = .ABOVE
								case "BELOW": enclosure.side = .BELOW
								case: lef_panic(l, "Expected ABOVE or BELOW after ENCLOSURE")
								}}
							for &distance in enclosure.overhang { distance = lef_scan_distance(l, lef_database) }
							if lef_peek(l).kind == .Ident {
								lef_ensure(l, lef_expect(l, .Ident) == "WIDTH", "Expected enclosure WIDTH")
								enclosure.min_width = lef_scan_distance(l, lef_database)
							}
							append(&layer.enclosures, enclosure)
						case "RESISTANCE": layer.resistance = lef_scan_resistance(l, lef_database)
						case "ANTENNAMODEL", "ANTENNADIFFAREARATIO", "ANTENNAAREARATIO", "ANTENNACUMAREARATIO", "ANTENNACUMDIFFAREARATIO":
							lef_scan_antenna_properties(l, &new_layer, layer_property)
						case "DCCURRENTDENSITY", "ACCURRENTDENSITY": lef_scan_layer_current_density(l, &new_layer, layer_property)
						}
				case LefImplantLayer: switch layer_property {
						case: lef_panic(l, fmt.tprint("Unhandled layer property", layer_property, "for", layer_type))
						}
				case LefRoutingLayer: switch layer_property {
						case "DIRECTION":
							direction := lef_expect(l, .Ident)
							value, ok := reflect.enum_from_name(LefRoutingLayerDirection, direction)
							lef_ensure(l, ok, "Invalid layer DIRECTION")
							layer.direction = value
						case "PITCH":
							layer.pitch[0] = lef_scan_distance(l, lef_database)
							// if only 1 pitch given then xy distance is same else different
							layer.pitch[1] = lef_scan_distance(l, lef_database) if lef_peek(l).kind != .Semicolon else layer.pitch[0]
						case "OFFSET":
							layer.offset[0] = lef_scan_distance(l, lef_database)
							layer.offset_count = 2 if lef_peek(l).kind == .Number else 1
							layer.offset[1] = lef_scan_distance(l, lef_database) if layer.offset_count == 2 else layer.offset[0]
						case "WIDTH": layer.width = lef_scan_distance(l, lef_database)
						case "MINWIDTH": layer.min_width = lef_scan_distance(l, lef_database)
						case "HEIGHT": layer.height = lef_scan_distance(l, lef_database)
						case "SPACING": append(&layer.spacing_rules, lef_scan_routing_spacing(l, lef_database))
						case "SPACINGTABLE": layer.spacing_table = lef_scan_layer_spacing_table(l, lef_database)
						case "AREA":
							layer.area_pm2 = lef_scan_decimal_scaled_i64(l, 1_000_000_000_000)
							lef_ensure(l, layer.area_pm2 >= 0, "Negative layer AREA")
						case "MINSIZE":
							lef_ensure(l, lef_peek(l).kind == .Number, "Expected MINSIZE pair")
							for lef_peek(l).kind != .Semicolon {
								min_width := lef_scan_distance(l, lef_database)
								min_length := lef_scan_distance(l, lef_database)
								append(&layer.min_size, [2]LefDistance{min_width, min_length})
							}
						case "MINENCLOSEDAREA": layer.min_enclosed_area = lef_scan_area(l, lef_database)
						case "MINIMUMCUT": append(&layer.minimum_cuts, lef_scan_layer_minimum_cut(l, lef_database))
						case "MAXWIDTH": layer.max_width = lef_scan_distance(l, lef_database)
						case "MINSTEP":
							layer.min_step = lef_scan_distance(l, lef_database)
							if lef_peek(l).kind == .Ident {
								lef_ensure(l, lef_expect(l, .Ident) == "STEP", "Expected STEP")
								layer.min_step_type = .STEP
							}
						case "MINIMUMDENSITY": layer.minimum_density = lef_scan_layer_real(l)
						case "MAXIMUMDENSITY": layer.maximum_density = lef_scan_layer_real(l)
						case "DENSITYCHECKSTEP": layer.density_check_step = lef_scan_distance(l, lef_database)
						case "DENSITYCHECKWINDOW": for &dim in layer.density_check_window { dim = lef_scan_distance(l, lef_database) }
						case "THICKNESS": layer.thickness = lef_scan_distance(l, lef_database)
						case "EDGECAPACITANCE": layer.edge_capacitance = lef_scan_capacitance_per_distance(l, lef_database)
						case "CAPACITANCE":
							lef_ensure(l, lef_expect(l, .Ident) == "CPERSQDIST", "Invalid keyword after capacitance")
							layer.capacitance = lef_scan_capacitance_per_area(l, lef_database)
						case "RESISTANCE":
							lef_ensure(l, lef_expect(l, .Ident) == "RPERSQ", "Invalid keyword after resistance")
							layer.resistance = lef_scan_resistance(l, lef_database)
						case "DCCURRENTDENSITY", "ACCURRENTDENSITY": lef_scan_layer_current_density(l, &new_layer, layer_property)
						case "ANTENNAMODEL",
							 "ANTENNADIFFSIDEAREARATIO",
							 "ANTENNADIFFAREARATIO",
							 "ANTENNAAREARATIO",
							 "ANTENNACUMAREARATIO",
							 "ANTENNACUMDIFFAREARATIO",
							 "ANTENNASIDEAREARATIO",
							 "ANTENNAGATEPLUSDIFF",
							 "ANTENNASIDEAREAFACTOR":
							lef_scan_antenna_properties(l, &new_layer, layer_property)
						case: lef_panic(l, fmt.tprint("Unhandled layer property", layer_property, "for", layer_type))
						}
				case LefMastersliceOverlapLayer: switch layer_property {
						case: lef_panic(l, fmt.tprint("Unhandled layer property", layer_property, "for", layer_type))
						}
				case: lef_panic(l, fmt.tprint("Unhandled layer type", layer_type))
				}
		}
		lef_consume_statement_end(l)
	}
	lef_ensure(l, lef_name(l) == new_layer.name, "Layer END name does not match")
	if r, ok := &new_layer.layer_data.(LefRoutingLayer); ok && r.min_width == 0 { r.min_width = r.width }
	if id, exists := lef_database.layer_ids[new_layer.name]; exists && lef_database.layers[id].layer_data == nil {
		lef_database.layers[id] = new_layer
	} else {
		lef_database.layer_ids[new_layer.name] = LefLayerIndex(len(lef_database.layers))
		append(&lef_database.layers, new_layer)
	}
}

lef_create_via :: proc(l: ^LefCursor, lef_database: ^LefDatabase) {
	via := LefVia {
		shapes = {first = len(l.build.via_shapes)},
	}
	via.name = lef_owned_name(l)
	via_property := lef_expect(l, .Ident)
	if via_property == "DEFAULT" {
		via.default = true
		via_property = lef_expect(l, .Ident)
	}
	layer := LefLayerIndex(-1)
	via_loop: for {
		via_switch: switch via_property {
		case "RESISTANCE": via.resistance = lef_scan_resistance(l, lef_database)
		case "LAYER": layer = lef_layer_ref(l, lef_database)
		case "RECT", "POLYGON":
			append(&l.build.via_shapes, lef_read_shape(l, lef_database, layer, via_property))
			via.shapes.count += 1
		case "LAYERS": lef_add_layers_to_via(l, lef_database, &via)
		case "END": break via_loop
		case: lef_panic(l, fmt.tprintf("Unknown via property %s for via %s", via_property, via.name))
		}
		lef_consume_statement_end(l)
		via_property = lef_expect(l, .Ident)
	}
	lef_consume_section_end(l, via.name)
	append(&lef_database.vias, via)
}

lef_add_layers_to_via :: proc(l: ^LefCursor, lef_database: ^LefDatabase, via: ^LefVia) {
	for i in 0 ..< 3 {
		via.layers[i] = lef_layer_ref(l, lef_database)
	}
}

// LEF 6.0, Via Rule Generate: two enclosure layers, then the cut rectangle and pitch.
lef_create_viarule :: proc(l: ^LefCursor, db: ^LefDatabase) {
	rule := LefViaRule {
		name     = lef_owned_name(l),
		generate = true,
	}
	lef_ensure(l, lef_expect(l, .Ident) == "GENERATE", "Expected VIARULE GENERATE")
	keyword := lef_expect(l, .Ident)
	if keyword == "DEFAULT" { rule.default = true; keyword = lef_expect(l, .Ident) }
	for i in 0 ..< 3 {
		lef_ensure(l, keyword == "LAYER", "Expected VIARULE layer")
		rule.layers[i] = lef_layer_ref(l, db)
		lef_consume_statement_end(l)
		keyword = lef_expect(l, .Ident)
		if i == 2 { break }
		lef_ensure(l, keyword == "ENCLOSURE", "Expected ENCLOSURE")
		for &d in rule.enclosures[i] { d = lef_scan_distance(l, db) }
		lef_consume_statement_end(l)
		keyword = lef_expect(l, .Ident)
		rule.width_pm[i] = {0, max(i64)}
		if keyword == "WIDTH" {
			rule.width_pm[i][0] = lef_scan_decimal_scaled_i64(l, LEF_PM_PER_MICRON)
			lef_ensure(l, lef_expect(l, .Ident) == "TO", "Expected WIDTH min TO max")
			rule.width_pm[i][1] = lef_scan_decimal_scaled_i64(l, LEF_PM_PER_MICRON)
			lef_ensure(l, rule.width_pm[i][1] >= rule.width_pm[i][0], "Reversed WIDTH range")
			lef_consume_statement_end(l)
			keyword = lef_expect(l, .Ident)
		}
	}
	lef_ensure(l, keyword == "RECT", "Expected VIARULE cut rectangle")
	for &d in rule.cut_rect { d = lef_scan_distance(l, db) }
	lef_consume_statement_end(l)
	lef_ensure(l, lef_expect(l, .Ident) == "SPACING", "Expected VIARULE SPACING")
	rule.spacing[0] = lef_scan_distance(l, db)
	lef_ensure(l, lef_expect(l, .Ident) == "BY", "Expected BY")
	rule.spacing[1] = lef_scan_distance(l, db)
	lef_consume_statement_end(l)
	keyword = lef_expect(l, .Ident)
	if keyword == "RESISTANCE" {
		rule.resistance = lef_scan_resistance(l, db)
		lef_consume_statement_end(l)
		keyword = lef_expect(l, .Ident)
	}
	lef_ensure(l, keyword == "END", "Expected END viaRuleName")
	lef_consume_section_end(l, rule.name)
	append(&db.via_rules, rule)
}

lef_read_ndr :: proc(l: ^LefCursor, db: ^LefDatabase, a: mem.Allocator) {
	context.allocator = a
	r := LefNonDefaultRule {
		name = lef_owned_name(l),
	}
	for {
		switch lef_expect(l, .Ident) {
		case "LAYER":
			id := lef_layer_ref(l, db)
			lef_ensure(l, lef_expect(l, .Ident) == "WIDTH", "Expected NDR layer WIDTH")
			append(&r.layers, {id, lef_scan_distance(l, db)})
			lef_consume_statement_end(l)
			lef_ensure(l, lef_expect(l, .Ident) == "END", "Expected END layerName")
			lef_consume_section_end(l, db.layers[id].name)
		case "USEVIARULE":
			append(&r.use_via_rules, lef_owned_name(l)); lef_consume_statement_end(l)
		case "END":
			lef_consume_section_end(l, r.name); append(&db.non_default_rules, r); return
		case: lef_panic(l, "Unsupported NONDEFAULTRULE clause")
		}
	}
}

/* End LEF data structure creation */

/* LEF helper procs */
lef_consume_statement_end :: #force_inline proc(l: ^LefCursor) {
	lef_expect(l, .Semicolon)
}

lef_consume_section_end :: #force_inline proc(l: ^LefCursor, statement: string) {
	lef_ensure(l, lef_name(l) == statement, "Incorrect name after END")
}

lef_read_properties :: proc(l: ^LefCursor, db: ^LefDatabase, owner: LefPropertyDefinitionObjectType, dest: ^[dynamic]LefProperty) {
	for {
		name := lef_name(l)
		index := -1
		for &def, i in db.property_definitions {
			if def.object_type == owner && def.property_name == name { index = i; break }
		}
		if index < 0 { lef_panic(l, fmt.tprint("Undefined property", name)) }
		p := LefProperty {
			definition = index,
		}
		switch _ in db.property_definitions[index].property_type {
		case int: p.value = int(lef_scan_decimal_scaled_i64(l, 1))
		case f64: p.value = lef_scan_layer_real(l)
		case string:
			kind := lef_peek(l).kind
			lef_ensure(l, kind == .Quoted || kind == .Ident, "Expected string property value")
			p.value = strings.clone(lef_expect(l, kind, keyword = false), l.db_allocator)
		}
		append(dest, p)
		if lef_peek(l).kind == .Semicolon { break }
	}
}

// The scanner validates the decimal spelling; convert its borrowed digits without a float round-trip.
lef_scan_decimal_scaled_i64 :: proc(l: ^LefCursor, scale: i64) -> i64 {
	s := lef_expect(l, .Number)
	negative := s[0] == '-'
	i := 1 if negative || s[0] == '+' else 0
	value: i128
	fraction_start := -1
	for ; i < len(s) && s[i] != 'e' && s[i] != 'E'; i += 1 {
		if s[i] == '.' { fraction_start = i + 1; continue }
		digit := i128(s[i] - '0')
		lef_ensure(l, value <= (max(i128) - digit) / 10, "Decimal mantissa too large")
		value = value * 10 + digit
	}
	if value == 0 { return 0 }
	fraction_digits := i - fraction_start if fraction_start >= 0 else 0
	exponent: i128
	if i < len(s) {
		i += 1
		exponent_negative := s[i] == '-'
		if exponent_negative || s[i] == '+' { i += 1 }
		for ; i < len(s); i += 1 {
			lef_ensure(l, exponent <= i128(max(int)), "Decimal exponent too large")
			exponent = exponent * 10 + i128(s[i] - '0')
		}
		if exponent_negative { exponent = -exponent }
	}
	lef_ensure(l, scale > 0 && value <= max(i128) / i128(scale), "Scaled decimal too large")
	result := value * i128(scale)
	power := exponent - i128(fraction_digits)
	for ; power < 0; power += 1 {
		lef_ensure(l, result % 10 == 0, "Decimal is not exactly representable at this scale")
		result /= 10
	}
	for ; power > 0; power -= 1 {
		lef_ensure(l, result <= i128(max(i64)), "Scaled decimal exceeds i64 range")
		result *= 10
	}
	if negative { result = -result }
	lef_ensure(l, i128(min(i64)) <= result && result <= i128(max(i64)), "Scaled decimal exceeds i64 range")
	return i64(result)
}

lef_dbu_per_micron :: #force_inline proc(l: ^LefCursor, db: ^LefDatabase) -> i64 {
	dbu := i64(db.units[.DATABASE])
	lef_ensure(l, dbu > 0, "DATABASE MICRONS must be known before parsing LEF distances")
	return dbu
}

lef_scan_distance :: #force_inline proc(l: ^LefCursor, db: ^LefDatabase) -> LefDistance {return LefDistance(
		lef_scan_decimal_scaled_i64(l, lef_dbu_per_micron(l, db)),
	)}

lef_scan_area :: #force_inline proc(l: ^LefCursor, db: ^LefDatabase) -> LefArea {
	dbu := lef_dbu_per_micron(l, db)
	area := lef_scan_decimal_scaled_i64(l, dbu * dbu)
	lef_ensure(l, area >= 0, "LEF area cannot be negative")
	return LefArea(area)
}

// TODO(rahul): Normalise scaling factor unit (can override capacitance)
lef_scan_capacitance_value :: #force_inline proc(l: ^LefCursor, db: ^LefDatabase) -> LefCapacitance {
	return LefCapacitance(lef_scan_decimal_scaled_i64(l, YOCTOFARADS_PER_PICOFARAD))
}

lef_scan_capacitance_per_distance :: #force_inline proc(l: ^LefCursor, db: ^LefDatabase) -> LefCapacitancePerDistance {
	return LefCapacitancePerDistance(lef_scan_decimal_scaled_i64(l, YOCTOFARADS_PER_PICOFARAD))
}

lef_scan_capacitance_per_area :: #force_inline proc(l: ^LefCursor, db: ^LefDatabase) -> LefCapacitancePerArea {
	return LefCapacitancePerArea(lef_scan_decimal_scaled_i64(l, YOCTOFARADS_PER_PICOFARAD))
}

// TODO(rahul): Normalise (same resistance scaling cant override)
lef_scan_resistance :: #force_inline proc(l: ^LefCursor, db: ^LefDatabase) -> LefResistance {
	LEF_RESISTANCE_DBU_PER_OHM: i64 : 10000 // Cannot be overriden
	return LefResistance(lef_scan_decimal_scaled_i64(l, LEF_RESISTANCE_DBU_PER_OHM))
}

lef_scan_layer_real :: proc(l: ^LefCursor) -> f64 {
	value, ok := strconv.parse_f64(lef_expect(l, .Number))
	lef_ensure(l, ok, "Invalid layer rule value")
	return value
}

lef_read_oxide :: proc(l: ^LefCursor) -> LefAntennaModel {
	model, ok := reflect.enum_from_name(LefAntennaModel, lef_expect(l, .Ident))
	lef_ensure(l, ok, "Invalid antenna model")
	return model
}

lef_scan_antenna_properties :: proc(l: ^LefCursor, layer: ^LefLayer, keyword: string) {
	if keyword == "ANTENNAMODEL" {
		layer.antenna_model = lef_read_oxide(l)
		return
	}
	rule := LefLayerAntennaRule {
		model = layer.antenna_model,
	}
	rule.kind, _ = reflect.enum_from_name(type_of(rule.kind), keyword)
	allow_pwl := keyword == "ANTENNADIFFAREARATIO" || keyword == "ANTENNADIFFSIDEAREARATIO" || keyword == "ANTENNACUMDIFFAREARATIO"
	if lef_peek(l).kind == .Number {
		rule.ratio = lef_scan_layer_real(l)
	} else {
		lef_ensure(l, allow_pwl, "Expected scalar antenna value")
		lef_ensure(l, lef_expect(l, .Ident) == "PWL", "Expected antenna ratio or PWL")
		points: [dynamic][2]f64
		lef_expect(l, .LParen)
		for lef_peek(l).kind == .LParen {
			lef_expect(l, .LParen)
			area := lef_scan_layer_real(l)
			ratio := lef_scan_layer_real(l)
			lef_expect(l, .RParen)
			lef_ensure(l, len(points) == 0 || area > points[len(points) - 1][0], "PWL diffusion areas must increase")
			append(&points, [2]f64{area, ratio})
		}
		lef_expect(l, .RParen)
		lef_ensure(l, len(points) >= 2, "PWL requires at least two points")
		rule.ratio = points
	}
	append(&layer.antenna_rules, rule)
}

lef_scan_layer_current_density :: proc(l: ^LefCursor, layer: ^LefLayer, keyword: string) {
	rule: LefCurrentDensityRule
	dc := keyword == "DCCURRENTDENSITY"
	switch lef_expect(l, .Ident) {
	case "AVERAGE": rule.kind = .DC_AVERAGE if dc else .AC_AVERAGE
	case "RMS": rule.kind = .AC_RMS
	case "PEAK": rule.kind = .AC_PEAK
	case: lef_panic(l, "Invalid current density type")
	}
	lef_ensure(l, !dc || rule.kind == .DC_AVERAGE, "DC current density requires AVERAGE")
	rule.value = lef_scan_layer_real(l)
	append(&layer.current_density, rule)
}

lef_scan_routing_spacing :: proc(l: ^LefCursor, db: ^LefDatabase) -> (rule: LefRoutingLayerSpacingRule) {
	rule.min_spacing = lef_scan_distance(l, db)
	if lef_peek(l).kind != .Ident { return }
	switch lef_expect(l, .Ident) {
	case "RANGE":
		rule.kind = .Range
		for &width in rule.width_range { width = lef_scan_distance(l, db) }
		lef_ensure(l, rule.width_range[0] <= rule.width_range[1], "Reversed spacing RANGE")
	case "SAMENET":
		rule.kind = .SameNet
		if lef_peek(l).kind == .Ident {
			lef_ensure(l, lef_expect(l, .Ident) == "PGONLY", "Expected PGONLY")
			rule.kind = .SameNetPGOnly
		}
	case: lef_panic(l, "Unknown SPACING qualifier")
	}
	return
}

lef_scan_layer_spacing_table :: proc(l: ^LefCursor, db: ^LefDatabase) -> (table: LefSpacingTable) {
	// Rule thresholds, unlike wire geometry, may lie between DBUs (e.g. ASAP7 M8).
	lef_ensure(l, lef_expect(l, .Ident) == "PARALLELRUNLENGTH", "Expected PARALLELRUNLENGTH")
	for lef_peek(l).kind == .Number {
		run := lef_scan_decimal_scaled_i64(l, LEF_PM_PER_MICRON)
		n := len(table.parallel_run_length_pm)
		lef_ensure(l, n == 0 || run > table.parallel_run_length_pm[n - 1], "Run lengths must increase")
		append(&table.parallel_run_length_pm, run)
	}
	lef_ensure(l, len(table.parallel_run_length_pm) > 0, "Missing parallel run lengths")
	for lef_peek(l).kind == .Ident {
		lef_ensure(l, lef_expect(l, .Ident) == "WIDTH", "Expected WIDTH row")
		width := lef_scan_decimal_scaled_i64(l, LEF_PM_PER_MICRON)
		n := len(table.rows)
		lef_ensure(l, n == 0 || width > table.rows[n - 1].width_pm, "WIDTH thresholds must increase")
		row := LefSpacingTableRow{width, make([]LefDistance, len(table.parallel_run_length_pm))}
		for &spacing in row.spacings { spacing = lef_scan_distance(l, db) }
		append(&table.rows, row)
	}
	lef_ensure(l, len(table.rows) > 0, "Expected at least one WIDTH row")
	return
}

lef_scan_layer_minimum_cut :: proc(l: ^LefCursor, db: ^LefDatabase) -> (rule: LefMinimumCutRule) {
	count, ok := strconv.parse_int(lef_expect(l, .Number))
	lef_ensure(l, ok && count > 0, "Invalid MINIMUMCUT count")
	rule.count = count
	lef_ensure(l, lef_expect(l, .Ident) == "WIDTH", "Expected MINIMUMCUT WIDTH")
	rule.width = lef_scan_distance(l, db)
	if lef_peek(l).kind != .Ident { return }
	qualifier := lef_expect(l, .Ident)
	if qualifier == "WITHIN" {
		rule.within = lef_scan_distance(l, db)
		if lef_peek(l).kind != .Ident { return }
		qualifier = lef_expect(l, .Ident)
	}
	switch qualifier {
	case "FROMABOVE": rule.side = .FROMABOVE
	case "FROMBELOW": rule.side = .FROMBELOW
	case: lef_panic(l, "Invalid MINIMUMCUT qualifier")
	}
	return
}

// lef_scan_time
// lef_scan_capacitance
// lef_scan_resistance
// lef_scan_power
// lef_scan_current
// lef_scan_voltage
// lef_scan_distance
// lef_scan_frequency

/* End LEF helper procs*/
