package build

import "modus:contract/blake3"
import info "modus:contract/boot_info"
import debug_object "modus:contract/debug_object"
import module "modus:contract/module"
import "modus:contract/system_description"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "modustool:foundation"

// Real Modus module compilation with Formula (`formula translate` +
// `formula:module_image` + `modus:contract/module_file_writer`), producing
// validated `.module` binaries from real `src/modules/` packages with zero
// Odin, LLVM, NASM, or `ld.lld` invocations on the Formula path.

// Flags for `modustool build --formula-modules` and
// `modustool build --formula-modules=<comma-list>`.
BUILD_FORMULA_MODULES_FLAG :: "--formula-modules"
BUILD_FORMULA_MODULES_PREFIX :: "--formula-modules="

// Working folder under `build/formula/` for generated Formula module build
// programs and their compiled `.module` outputs.
FORMULA_MODULES_FOLDER :: FORMULA_BUILD_FOLDER + "/modules"

// Curated real `src/modules/` modules verified to translate, compile, pass
// `module.validate`, and execute cleanly through Formula (including pure
// freestanding modules, multi-return error records, text slices, function
// pointer rebases, writable private data, and Modus inter-module import slots).
FORMULA_VERIFIED_MODULES :: [?]string {
	"math",
	"calendar",
	"calendar_fixed",
	"calendar_changed",
	"ghostty_vt",
	"test_callee",
	"test_caller",
	"lonely",
}

// Subset of `FORMULA_VERIFIED_MODULES` that ship inside the main boot image.
FORMULA_BOOT_IMAGE_VERIFIED_MODULES :: [?]string {
	"math",
	"calendar",
	"calendar_fixed",
	"calendar_changed",
	"ghostty_vt",
	"lonely",
}

// Module names selected for Formula compilation during `modustool build`.
// Empty in default builds so the Odin/LLVM path stays unchanged unless opted in.
build_formula_modules: []string

// One imported procedure binding resolved against an imported Modus module.
Formula_Import_Binding :: struct {
	symbol:       string,
	import_index: u32, // 1-based index into `desc.imports`.
	export_index: u32, // 1-based export index in that imported module.
}

// Result of compiling one real Modus module with Formula.
Formula_Module_Result :: struct {
	name:           string,
	module_bytes:   []u8,
	procedures:     []Debug_Procedure,
	compile_time:   time.Duration,
	odin_bytes:     int, // > 0 when an Odin-built `.module` existed for comparison.
	odin_time:      time.Duration, // > 0 when measured alongside Formula.
}

// formula_verified_module_names returns a temporary slice of the curated
// verified real Modus module names.
formula_verified_module_names :: proc(allocator := context.temp_allocator) -> []string {
	verified := FORMULA_VERIFIED_MODULES
	result := make([]string, len(verified), allocator)
	for name, index in verified {
		result[index] = name
	}
	return result
}

// formula_modules_selection_parse parses `--formula-modules` (curated verified
// set) or `--formula-modules=<a,b,...>`. Refuses empty lists, empty items,
// whitespace, and duplicate names.
formula_modules_selection_parse :: proc(argument: string, allocator := context.temp_allocator) -> (modules: []string, problem: string) {
	if argument == BUILD_FORMULA_MODULES_FLAG {
		return formula_verified_module_names(allocator), ""
	}
	if !strings.has_prefix(argument, BUILD_FORMULA_MODULES_PREFIX) {
		return nil, fmt.tprintf("build: `%s` is not a valid `%s` option", argument, BUILD_FORMULA_MODULES_FLAG)
	}
	raw := argument[len(BUILD_FORMULA_MODULES_PREFIX):]
	if raw == "" {
		return nil, "build: `--formula-modules=` requires at least one module name"
	}
	parts := strings.split(raw, ",", context.temp_allocator)
	selected := make([dynamic]string, 0, len(parts), allocator)
	for part in parts {
		if part == "" {
			return nil, fmt.tprintf("build: `%s` contains an empty module name", argument)
		}
		if strings.trim_space(part) != part {
			return nil, fmt.tprintf("build: `%s` contains whitespace around module name `%s`", argument, part)
		}
		if slice.contains(selected[:], part) {
			return nil, fmt.tprintf("build: `%s` lists module `%s` two times", argument, part)
		}
		append(&selected, strings.clone(part, allocator))
	}
	return selected[:], ""
}

// formula_module_selected reports whether `name` is configured to build with
// Formula in the current `modustool build`.
formula_module_selected :: proc(name: string) -> bool {
	return slice.contains(build_formula_modules, name)
}

// formula_module_eligibility_problem checks whether one module description can
// be compiled through the Formula freestanding module pipeline.
formula_module_eligibility_problem :: proc(desc: foundation.Module_Description) -> string {
	if desc.target != .Freestanding {
		return fmt.tprintf("module `%s` uses target %v; Formula module builds support Freestanding modules only", desc.name, desc.target)
	}
	if desc.form == .Kernel {
		return fmt.tprintf("module `%s` is a kernel module; Formula module builds do not compile kernel modules yet", desc.name)
	}
	if desc.form == .Library {
		return fmt.tprintf("module `%s` is a Library module; Formula emits read-only context relocations that library modules forbid", desc.name)
	}
	if desc.outside_source.folder != "" {
		return fmt.tprintf("module `%s` compiles C outside source `%s`; Formula module builds cover Odin modules only", desc.name, desc.outside_source.work)
	}
	if !strings.has_prefix(desc.source, "src/") {
		return fmt.tprintf("module `%s` source `%s` is not under `src/`", desc.name, desc.source)
	}
	if asm_files, ok := foundation.files_with_suffix(desc.source, ".asm"); ok && len(asm_files) > 0 {
		return fmt.tprintf("module `%s` links custom assembly files; Formula module builds do not assemble `.asm` files yet", desc.name)
	}
	return ""
}

// formula_modules_validate verifies every requested module name exists in the
// module table and satisfies Formula module eligibility rules.
formula_modules_validate :: proc(names: []string) -> string {
	descriptions := foundation.module_descriptions()
	for name in names {
		found := false
		for desc in descriptions {
			if desc.name != name {
				continue
			}
			found = true
			if problem := formula_module_eligibility_problem(desc); problem != "" {
				return problem
			}
			break
		}
		if !found {
			return fmt.tprintf("unknown module `%s` in `%s`", name, BUILD_FORMULA_MODULES_FLAG)
		}
	}
	return ""
}

// formula_module_translated_source maps a Modus module source folder
// (`src/modules/...`) to its path inside `FORMULA_MODUS_TREE_FOLDER`.
formula_module_translated_source :: proc(desc: foundation.Module_Description) -> (rel_path: string, ok: bool) {
	if !strings.has_prefix(desc.source, "src/") {
		return "", false
	}
	return strings.trim_prefix(desc.source, "src/"), true
}

// formula_module_folder returns the per-module Formula build directory under
// `build/formula/modules/<name>`.
formula_module_folder :: proc(name: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({FORMULA_MODULES_FOLDER, "/", name}, allocator)
}

// formula_module_build_file returns the generated Formula build program path
// for `name`. Placed inside `FORMULA_MODUS_TREE_FOLDER` so `workspace_compile`
// receives a clean subpath (`modules/...`) with no `..` traversal.
formula_module_build_file :: proc(name: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({FORMULA_MODUS_TREE_FOLDER, "/modus_module_", name, "_build.fm"}, allocator)
}

// formula_module_output_file returns the compiled `.module` output path inside
// `build/formula/modules/<name>/`.
formula_module_output_file :: proc(name: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({FORMULA_MODULES_FOLDER, "/", name, "/", name, ".module"}, allocator)
}

// formula_module_procs_file returns the procedure table output written by
// Formula for generating a matching Modus `.debug` object.
formula_module_procs_file :: proc(name: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({FORMULA_MODULES_FOLDER, "/", name, "/", name, ".procs.txt"}, allocator)
}

// formula_module_compile_command gives the exact Formula compiler command that
// compiles the translated real Modus module `name` into `<name>.module` using
// `formula:module_image` and `modus:contract/module_file_writer`.
formula_module_compile_command :: proc(toolchain: Formula_Toolchain, name: string, release := true) -> []string {
	command := make([dynamic]string, context.temp_allocator)
	append(&command, toolchain.compiler_path)
	if release {
		append(&command, "--release")
	}
	if toolchain.library_folder != "" {
		append(&command, "--collection", foundation.join("formula=", toolchain.library_folder))
	}
	append(&command,
		"--collection", foundation.join("modus=", FORMULA_MODUS_TREE_FOLDER, "/library/modus"),
		"--collection", foundation.join("driver=", FORMULA_MODUS_TREE_FOLDER, "/library/driver"),
		"--collection", foundation.join("internal=", FORMULA_MODUS_TREE_FOLDER, "/library/internal"),
		"--collection", foundation.join("lex=", FORMULA_MODUS_TREE_FOLDER, "/library/lex"),
		"--collection", foundation.join("modulus=", FORMULA_MODUS_TREE_FOLDER, "/modulus"),
		"--define", "TARGET_OS=Freestanding",
		"--out", formula_module_folder(name),
		"build", formula_module_build_file(name),
	)
	return command[:]
}

// formula_string_literal_write writes a Formula double-quoted string literal
// with deterministic byte-accurate escapes.
@(private = "file")
formula_string_literal_write :: proc(b: ^strings.Builder, text: string) {
	strings.write_byte(b, '"')
	for i in 0 ..< len(text) {
		ch := text[i]
		switch ch {
		case '\\':
			strings.write_string(b, `\\`)
		case '"':
			strings.write_string(b, `\"`)
		case '\n':
			strings.write_string(b, `\n`)
		case '\r':
			strings.write_string(b, `\r`)
		case '\t':
			strings.write_string(b, `\t`)
		case:
			if ch >= 0x20 && ch <= 0x7E {
				strings.write_byte(b, ch)
			} else {
				fmt.sbprintf(b, `\x%02x`, ch)
			}
		}
	}
	strings.write_byte(b, '"')
}

// formula_import_bindings_collect gathers all export names of `imports` that
// the module can bind as `foreign _` procedures. At compile time inside Formula,
// only symbols present in `compiler.procedure_place(w, symbol)` get import slots.
formula_import_bindings_collect :: proc(imports: []Import_File, allocator := context.temp_allocator) -> []Formula_Import_Binding {
	bindings := make([dynamic]Formula_Import_Binding, allocator)
	for item, index in imports {
		for export_index in 1 ..< module.count(item.file, .Exports) {
			export_name := module_export_name(item.file, export_index)
			if export_name == "" || export_name == ENTRY_NAME {
				continue
			}
			append(&bindings, Formula_Import_Binding{
				symbol       = strings.clone(export_name, allocator),
				import_index = u32(index + 1),
				export_index = export_index,
			})
		}
	}
	return bindings[:]
}

// formula_module_build_source generates the deterministic Formula `#run` build
// program that compiles `desc` from the translated tree and emits `<name>.module`
// through `formula:module_image` and `modus:contract/module_file_writer`.
formula_module_build_source :: proc(
	desc: foundation.Module_Description,
	source_desc: Source_Description,
	imports: []Import_File,
	bindings: []Formula_Import_Binding,
	has_floor: bool,
	base_floor: module.Floor,
	allocator := context.temp_allocator,
) -> (source: string, ok: bool) {
	rel_source := formula_module_translated_source(desc) or_return
	target_path := rel_source

	b := strings.builder_make(allocator)
	strings.write_string(&b, "module build\n\n")
	strings.write_string(&b, "import \"base:compiler\"\n")
	strings.write_string(&b, "import \"formula:module_image\"\n")
	strings.write_string(&b, "import module \"modus:contract/module\"\n")
	strings.write_string(&b, "import writer \"modus:contract/module_file_writer\"\n")
	if has_floor {
		strings.write_string(&b, "import op \"modus:contract/operation\"\n")
	}
	if len(source_desc.records) > 0 {
		strings.write_string(&b, "import \"modus:contract/value_kinds\"\n")
	}
	strings.write_string(&b, "\n#run build()\n\n")

	// Small helpers for writing `<name>.procs.txt` without host libc.
	strings.write_string(&b,
`buf_put :: proc(buf: []u8, pos: ^int, text: string) {
	for i in 0 ..< len(text) {
		if pos^ < len(buf) {
			buf[pos^] = text[i]
			pos^ += 1
		}
	}
}

buf_put_int :: proc(buf: []u8, pos: ^int, value: int) {
	if value == 0 {
		buf_put(buf, pos, "0")
		return
	}
	n := value
	if n < 0 {
		buf_put(buf, pos, "-")
		n = -n
	}
	digits: [32]u8
	count := 0
	for n > 0 {
		digits[count] = u8(48 + (n % 10))
		count += 1
		n /= 10
	}
	for i := count - 1; i >= 0; i -= 1 {
		if pos^ < len(buf) {
			buf[pos^] = digits[i]
			pos^ += 1
		}
	}
}

sort_u64 :: proc(values: []u64) {
	for i := 1; i < len(values); i += 1 {
		key := values[i]
		j := i - 1
		for j >= 0 && values[j] > key {
			values[j + 1] = values[j]
			j -= 1
		}
		values[j + 1] = key
	}
}

build :: proc() {
	w := compiler.workspace_create()
	assert(compiler.workspace_compile(w, `)
	formula_string_literal_write(&b, target_path)
	strings.write_string(&b, `))
	raw_image := compiler.output_image(w)
	rodata := compiler.output_rodata_start(w)
	data := compiler.output_data_start(w)
	places := compiler.output_rebases(w)

	image_bytes := compiler.bytes_new(len(raw_image))
	copy(image_bytes, raw_image)

	rebases_bytes := compiler.bytes_new(8 * len(places))
	rebases := ([^]u64)(raw_data(rebases_bytes))[:len(places)]
	for place, index in places do rebases[index] = u64(place)
	sort_u64(rebases)

`)

	// Optional inter-module import slots and code-stub patching (`jmp qword ptr [rip + disp32]`).
	if len(imports) > 0 {
		fmt.sbprintf(&b, "\timport_hashes := [%d][module.HASH_SIZE]u8{{\n", len(imports))
		for item in imports {
			hash := blake3.hash(item.file)
			strings.write_string(&b, "\t\t{")
			for byte_val, idx in hash {
				if idx > 0 {
					strings.write_string(&b, ", ")
				}
				fmt.sbprintf(&b, "0x%02x", byte_val)
			}
			strings.write_string(&b, "},\n")
		}
		strings.write_string(&b, "\t}\n")
		if len(bindings) > 0 {
			fmt.sbprintf(&b, "\tslots_buffer: [%d]module.Import_Slot\n", len(bindings))
			strings.write_string(&b, "\tslots_count := 0\n")
			strings.write_string(&b, "\tslots_base := module_image.pages_round(u64(len(image_bytes)))\n")
			for bind in bindings {
				strings.write_string(&b, "\t{\n")
				strings.write_string(&b, "\t\tstub := compiler.procedure_place(w, ")
				formula_string_literal_write(&b, bind.symbol)
				strings.write_string(&b, ")\n")
				strings.write_string(&b, "\t\tif stub >= 0 {\n")
				strings.write_string(&b, "\t\t\tassert(stub + 6 <= rodata)\n")
				strings.write_string(&b, "\t\t\tslot_offset := slots_base + u64(slots_count) * 8\n")
				strings.write_string(&b, "\t\t\tdisp := i64(slot_offset) - i64(stub + 6)\n")
				strings.write_string(&b, "\t\t\tassert(disp >= -2147483648 && disp <= 2147483647)\n")
				strings.write_string(&b, "\t\t\trel := u32(i32(disp))\n")
				strings.write_string(&b, "\t\t\timage_bytes[stub + 0] = 0xFF\n")
				strings.write_string(&b, "\t\t\timage_bytes[stub + 1] = 0x25\n")
				strings.write_string(&b, "\t\t\timage_bytes[stub + 2] = u8(rel)\n")
				strings.write_string(&b, "\t\t\timage_bytes[stub + 3] = u8(rel >> 8)\n")
				strings.write_string(&b, "\t\t\timage_bytes[stub + 4] = u8(rel >> 16)\n")
				strings.write_string(&b, "\t\t\timage_bytes[stub + 5] = u8(rel >> 24)\n")
				fmt.sbprintf(&b, "\t\t\tslots_buffer[slots_count] = module.Import_Slot{{memory_offset = slot_offset, import_index = %d, export_index = %d}}\n", bind.import_index, bind.export_index)
				strings.write_string(&b, "\t\t\tslots_count += 1\n")
				strings.write_string(&b, "\t\t}\n")
				strings.write_string(&b, "\t}\n")
			}
			strings.write_string(&b, "\timport_slots := slots_buffer[:slots_count]\n")
		} else {
			strings.write_string(&b, "\tslots_count := 0\n")
			strings.write_string(&b, "\tslots_base := module_image.pages_round(u64(len(image_bytes)))\n")
			strings.write_string(&b, "\timport_slots: []module.Import_Slot\n")
		}
		strings.write_string(&b,
`	segments: [4]writer.Segment_Part
	seg_count := 0
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, 0, rodata, {.Read, .Execute})
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, rodata, data, {.Read, .Write, .Read_Only_After_Load})
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, data, len(image_bytes), {.Read, .Write})
	if slots_count > 0 {
		segments[seg_count] = writer.Segment_Part{
			memory_offset = slots_base,
			memory_size = module_image.pages_round(u64(slots_count) * 8),
			flags = {.Read, .Write, .Read_Only_After_Load},
		}
		seg_count += 1
	}

`)
	} else {
		strings.write_string(&b,
`	segments: [3]writer.Segment_Part
	seg_count := 0
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, 0, rodata, {.Read, .Execute})
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, rodata, data, {.Read, .Write, .Read_Only_After_Load})
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, data, len(image_bytes), {.Read, .Write})

`)
	}

	// Records.
	if len(source_desc.records) > 0 {
		for rec, rec_idx in source_desc.records {
			if len(rec.fields) > 0 {
				fmt.sbprintf(&b, "\trec_%d_fields := [%d]writer.Field_Description{{\n", rec_idx, len(rec.fields))
				for field in rec.fields {
					strings.write_string(&b, "\t\t{name = ")
					formula_string_literal_write(&b, field.name)
					fmt.sbprintf(
						&b,
						", offset = %d, type = module.Type(%d), detail = %d, unsigned = %v, integer_unit = {{kind = value_kinds.Value_Kind(%d), unit = %d}}, kind = value_kinds.Field_Kind(%d), contract_enum = value_kinds.Contract_Enum(%d)},\n",
						field.offset,
						u8(field.type),
						field.detail,
						field.unsigned,
						u8(field.integer_unit.kind),
						field.integer_unit.unit,
						u8(field.kind),
						u8(field.contract_enum),
					)
				}
				strings.write_string(&b, "\t}\n")
			}
		}
		fmt.sbprintf(&b, "\trecords := [%d]writer.Record_Description{{\n", len(source_desc.records))
		for rec, rec_idx in source_desc.records {
			strings.write_string(&b, "\t\t{name = ")
			formula_string_literal_write(&b, rec.name)
			fmt.sbprintf(&b, ", size = %d", rec.size)
			if len(rec.fields) > 0 {
				fmt.sbprintf(&b, ", fields = rec_%d_fields[:]", rec_idx)
			}
			strings.write_string(&b, "},\n")
		}
		strings.write_string(&b, "\t}\n\n")
	}

	// Enums.
	if len(source_desc.enums) > 0 {
		for en, en_idx in source_desc.enums {
			if len(en.members) > 0 {
				fmt.sbprintf(&b, "\tenum_%d_members := [%d]writer.Member_Description{{\n", en_idx, len(en.members))
				for member in en.members {
					strings.write_string(&b, "\t\t{name = ")
					formula_string_literal_write(&b, member.name)
					fmt.sbprintf(&b, ", value = %d},\n", member.value)
				}
				strings.write_string(&b, "\t}\n")
			}
		}
		fmt.sbprintf(&b, "\tenums := [%d]writer.Enum_Description{{\n", len(source_desc.enums))
		for en, en_idx in source_desc.enums {
			strings.write_string(&b, "\t\t{name = ")
			formula_string_literal_write(&b, en.name)
			fmt.sbprintf(&b, ", size = %d, unsigned = %v", en.size, en.unsigned)
			if len(en.members) > 0 {
				fmt.sbprintf(&b, ", members = enum_%d_members[:]", en_idx)
			}
			strings.write_string(&b, "},\n")
		}
		strings.write_string(&b, "\t}\n\n")
	}

	// Member texts.
	if len(source_desc.member_texts) > 0 {
		fmt.sbprintf(&b, "\tmember_texts := [%d]writer.Member_Text_Description{{\n", len(source_desc.member_texts))
		for mt in source_desc.member_texts {
			fmt.sbprintf(&b, "\t\t{{enum_number = %d, member_number = %d, tag = ", mt.enum_number, mt.member_number)
			formula_string_literal_write(&b, mt.tag)
			strings.write_string(&b, ", text = ")
			formula_string_literal_write(&b, mt.text)
			strings.write_string(&b, "},\n")
		}
		strings.write_string(&b, "\t}\n\n")
	}

	// Parameter settings.
	setting_rows := make([dynamic]module.Parameter_Setting, context.temp_allocator)
	for item in source_desc.exports {
		append(&setting_rows, ..item.setting_rows)
	}
	if len(setting_rows) > 0 {
		fmt.sbprintf(&b, "\tparameter_settings := [%d]module.Parameter_Setting{{\n", len(setting_rows))
		for row in setting_rows {
			fmt.sbprintf(
				&b,
				"\t\t{{export_index = %d, parameter = %d, has_range = %d, reserved = %d, least = %d, most = %d, choices_export = %d, instances_export = %d}},\n",
				row.export_index,
				row.parameter,
				row.has_range,
				row.reserved,
				row.least,
				row.most,
				row.choices_export,
				row.instances_export,
			)
		}
		strings.write_string(&b, "\t}\n\n")
	}

	// Exports (resolving every code_offset directly from Formula's compiled workspace).
	for exp, exp_idx in source_desc.exports {
		fmt.sbprintf(&b, "\texp_%d_place := compiler.procedure_place(w, ", exp_idx)
		formula_string_literal_write(&b, exp.name)
		strings.write_string(&b, ")\n")
		fmt.sbprintf(&b, "\tassert(exp_%d_place >= 0)\n", exp_idx)
		if len(exp.parameters) > 0 {
			fmt.sbprintf(&b, "\texp_%d_params := [%d]module.Type{{", exp_idx, len(exp.parameters))
			for p, p_idx in exp.parameters {
				if p_idx > 0 {
					strings.write_string(&b, ", ")
				}
				fmt.sbprintf(&b, "module.Type(%d)", u8(p))
			}
			strings.write_string(&b, "}\n")

			fmt.sbprintf(&b, "\texp_%d_pnames := [%d]string{{", exp_idx, len(exp.names))
			for pname, p_idx in exp.names {
				if p_idx > 0 {
					strings.write_string(&b, ", ")
				}
				formula_string_literal_write(&b, pname)
			}
			strings.write_string(&b, "}\n")
		}
		if len(exp.details) > 0 {
			fmt.sbprintf(&b, "\texp_%d_details := [%d]u32{{", exp_idx, len(exp.details))
			for d, d_idx in exp.details {
				if d_idx > 0 {
					strings.write_string(&b, ", ")
				}
				fmt.sbprintf(&b, "%d", d)
			}
			strings.write_string(&b, "}\n")
		}
		if len(exp.directions) > 0 {
			fmt.sbprintf(&b, "\texp_%d_dirs := [%d]module.Direction{{", exp_idx, len(exp.directions))
			for d, d_idx in exp.directions {
				if d_idx > 0 {
					strings.write_string(&b, ", ")
				}
				fmt.sbprintf(&b, "module.Direction(%d)", u8(d))
			}
			strings.write_string(&b, "}\n")
		}
		if len(exp.needs) > 0 {
			fmt.sbprintf(&b, "\texp_%d_needs := [%d]module.Parameter_Need{{", exp_idx, len(exp.needs))
			for nd, nd_idx in exp.needs {
				if nd_idx > 0 {
					strings.write_string(&b, ", ")
				}
				fmt.sbprintf(&b, "module.Parameter_Need(%d)", u8(nd))
			}
			strings.write_string(&b, "}\n")
		}
	}
	if len(source_desc.exports) > 0 {
		fmt.sbprintf(&b, "\texports := [%d]writer.Export_Part{{\n", len(source_desc.exports))
		for exp, exp_idx in source_desc.exports {
			strings.write_string(&b, "\t\t{\n\t\t\tname = ")
			formula_string_literal_write(&b, exp.name)
			fmt.sbprintf(&b, ",\n\t\t\tcode_offset = u64(exp_%d_place),\n\t\t\tabout = ", exp_idx)
			formula_string_literal_write(&b, exp.about)
			strings.write_string(&b, ",\n\t\t\ttext = ")
			formula_string_literal_write(&b, exp.text)
			strings.write_string(&b, ",\n")
			if len(exp.parameters) > 0 {
				fmt.sbprintf(&b, "\t\t\tparameters = exp_%d_params[:],\n\t\t\tparameter_names = exp_%d_pnames[:],\n", exp_idx, exp_idx)
			}
			if len(exp.details) > 0 {
				fmt.sbprintf(&b, "\t\t\tparameter_details = exp_%d_details[:],\n", exp_idx)
			}
			if len(exp.directions) > 0 {
				fmt.sbprintf(&b, "\t\t\tparameter_directions = exp_%d_dirs[:],\n", exp_idx)
			}
			if len(exp.needs) > 0 {
				fmt.sbprintf(&b, "\t\t\tparameter_needs = exp_%d_needs[:],\n", exp_idx)
			}
			fmt.sbprintf(&b, "\t\t\tresult = module.Type(%d),\n\t\t\tresult_detail = %d,\n\t\t\terror_record = %d,\n\t\t},\n", u8(exp.result), exp.result_detail, exp.error_record)
		}
		strings.write_string(&b, "\t}\n\n")
	}

	// Floor calculation (matches `floor_count` down to the exact page).
	if has_floor {
		fmt.sbprintf(&b,
`	total_mem_end := segments[seg_count - 1].memory_offset + segments[seg_count - 1].memory_size
	own_pages := total_mem_end / module.PAGE_SIZE
	seg_lists: u64 = 0
	for s_idx in 0 ..< seg_count {{
		seg_lists += op.memory_list_pages(segments[s_idx].memory_size / module.PAGE_SIZE)
	}}
	whole_list := op.memory_list_pages(own_pages)
	own_load := (whole_list > seg_lists ? whole_list : seg_lists) + op.mapping_table_pages_most(own_pages)
	computed_floor := module.Floor{{
		pages = %d + own_pages + own_load,
		processes = %d,
		threads = %d,
	}}

`,
			base_floor.pages,
			base_floor.processes,
			base_floor.threads,
		)
	}

	// Assemble `writer.Module_Parts`, write, and validate with `module.validate`.
	strings.write_string(&b, "\tparts := writer.Module_Parts{\n")
	strings.write_string(&b, "\t\tsegments = segments[:seg_count],\n")
	if len(source_desc.exports) > 0 {
		strings.write_string(&b, "\t\texports = exports[:],\n")
	}
	if len(imports) > 0 {
		strings.write_string(&b, "\t\timports = import_hashes[:],\n")
		strings.write_string(&b, "\t\timport_slots = import_slots,\n")
	}
	strings.write_string(&b, "\t\trebases = rebases,\n")
	if len(source_desc.records) > 0 {
		strings.write_string(&b, "\t\trecords = records[:],\n")
	}
	if len(source_desc.enums) > 0 {
		strings.write_string(&b, "\t\tenums = enums[:],\n")
	}
	if len(source_desc.member_texts) > 0 {
		strings.write_string(&b, "\t\tmember_texts = member_texts[:],\n")
	}
	if len(setting_rows) > 0 {
		strings.write_string(&b, "\t\tparameter_settings = parameter_settings[:],\n")
	}
	strings.write_string(&b, "\t\tabout = ")
	formula_string_literal_write(&b, source_desc.about)
	strings.write_string(&b, ",\n\t\ttext = ")
	formula_string_literal_write(&b, source_desc.text)
	fmt.sbprintf(
		&b,
		",\n\t\tcategory = module.Module_Category(%d),\n\t\tsubjects = transmute(module.Subjects)u16(%d),\n\t\tprocesses = module.Module_Processes(%d),\n",
		u8(source_desc.category),
		transmute(u16)source_desc.subjects,
		u8(source_desc.processes),
	)
	if has_floor {
		strings.write_string(&b, "\t\thas_floor = true,\n\t\tfloor = computed_floor,\n")
	}
	strings.write_string(&b, "\t}\n")
	strings.write_string(&b,
`	size, refusal := writer.file_size_needed(parts)
	assert(refusal.refusal == .None)
	file := compiler.bytes_new(int(size))
	_, refusal = writer.write(parts, file)
	assert(refusal.refusal == .None)
	assert(module.validate(file) == .None)
	assert(compiler.output_write(`)
	formula_string_literal_write(&b, strings.concatenate({desc.name, ".module"}, context.temp_allocator))
	strings.write_string(&b, `, file, false))

	// Emit compiled procedure ranges so modustool builds a matching .debug object.
	proc_count := compiler.procedure_count(w)
	procs_buf := compiler.bytes_new(max(4096, proc_count * 128))
	procs_pos := 0
	for p_idx in 0 ..< proc_count {
		p_start := compiler.procedure_start(w, p_idx)
		p_size := compiler.procedure_size(w, p_idx)
		p_name := compiler.procedure_name(w, p_idx)
		if p_size > 0 && len(p_name) > 0 {
			buf_put_int(procs_buf, &procs_pos, p_start)
			buf_put(procs_buf, &procs_pos, " ")
			buf_put_int(procs_buf, &procs_pos, p_size)
			buf_put(procs_buf, &procs_pos, " ")
			buf_put(procs_buf, &procs_pos, p_name)
			buf_put(procs_buf, &procs_pos, "\n")
		}
	}
	assert(compiler.output_write(`)
	formula_string_literal_write(&b, strings.concatenate({desc.name, ".procs.txt"}, context.temp_allocator))
	strings.write_string(&b, `, procs_buf[:procs_pos], false))
}
`)

	return strings.to_string(b), true
}

// formula_module_procs_parse reads `<name>.procs.txt` emitted by Formula into
// `Debug_Procedure` entries for `debug_object_encode`.
formula_module_procs_parse :: proc(text: string, code_end: u64, allocator := context.temp_allocator) -> []Debug_Procedure {
	procedures := make([dynamic]Debug_Procedure, allocator)
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		if line == "" {
			continue
		}
		sp1 := strings.index_byte(line, ' ')
		if sp1 <= 0 || sp1 + 1 >= len(line) {
			continue
		}
		tail := line[sp1 + 1:]
		sp2 := strings.index_byte(tail, ' ')
		if sp2 <= 0 || sp2 + 1 >= len(tail) {
			continue
		}
		start, start_ok := strconv.parse_u64(line[:sp1])
		size, size_ok := strconv.parse_u64(tail[:sp2])
		name := tail[sp2 + 1:]
		if !start_ok || !size_ok || size == 0 || name == "" || start >= code_end || size > code_end - start {
			continue
		}
		append(&procedures, Debug_Procedure{
			start = start,
			size  = size,
			name  = strings.clone(name, allocator),
		})
	}
	return procedures[:]
}

// formula_module_code_end finds the end offset of the executable segment in a
// validated `.module` file.
@(private = "file")
formula_module_code_end :: proc(module_file: []u8) -> u64 {
	code_end: u64 = 0
	for index in 1 ..< module.count(module_file, .Segments) {
		segment, ok := module.record(module_file, .Segments, index, module.Segment)
		if ok && .Execute in segment.flags {
			code_end = max(code_end, segment.memory_offset + segment.memory_size)
		}
	}
	return code_end
}

// formula_module_build_to_bytes compiles one real Modus module from `src/modules/`
// with Formula (`formula --release`, `formula:module_image`, and Modus's own
// translated `modus:contract/module_file_writer`), returning caller-owned
// validated `.module` bytes and compile metrics. Zero Odin/LLVM invocations run
// on the Formula path.
formula_module_build_to_bytes :: proc(
	toolchain: Formula_Toolchain,
	desc: foundation.Module_Description,
	import_overrides: map[string][]u8 = nil,
	release := true,
	allocator := context.allocator,
) -> (result: Formula_Module_Result, ok: bool) {
	if problem := formula_module_eligibility_problem(desc); problem != "" {
		fmt.eprintfln("modustool: Formula module %s: %s", desc.name, problem)
		return {}, false
	}
	if !os.is_dir(FORMULA_MODUS_TREE_FOLDER + "/modules") {
		formula_boot_prepare(toolchain) or_return
	}

	source_desc := describe_package_for_target(desc.source, desc.target, desc.form == .Library) or_return
	source_desc.about = desc.about
	category_problem: string
	source_desc.category, category_problem = foundation.module_category_of_row(desc)
	if category_problem != "" {
		fmt.eprintfln("modustool: Formula module %s: %s", desc.name, category_problem)
		return {}, false
	}
	source_desc.subjects = desc.subjects
	source_desc.processes = desc.processes

	// Resolve imported module files (preferring in-memory Formula overrides when
	// compiling a chain like `test_callee` -> `test_caller` outside `build/modules`).
	imports := make([dynamic]Import_File, context.temp_allocator)
	for import_name in desc.imports {
		if import_overrides != nil {
			if override_bytes, exists := import_overrides[import_name]; exists {
				append(&imports, Import_File{name = import_name, file = override_bytes})
				continue
			}
		}
		import_bytes := foundation.read_file(foundation.module_import_path(import_name)) or_return
		append(&imports, Import_File{name = import_name, file = import_bytes})
	}
	bindings := formula_import_bindings_collect(imports[:])

	has_floor := desc.form == .Process || description_has_entry(source_desc) || source_desc.budget.stated
	base_floor: module.Floor
	if has_floor {
		import_costs := make([dynamic]Module_Cost, context.temp_allocator)
		for item in imports {
			cost, cost_ok := module_cost_of_file(item.file)
			if !cost_ok {
				fmt.eprintfln("modustool: Formula module %s: cannot read floor cost of import %s", desc.name, item.name)
				return {}, false
			}
			append(&import_costs, cost)
		}
		counted, counted_ok := floor_count({
			stated  = source_desc.budget.parts,
			modules = import_costs[:],
		})
		if !counted_ok {
			fmt.eprintfln("modustool: Formula module %s: base floor calculation overflowed", desc.name)
			return {}, false
		}
		base_floor = counted.floor
	}

	out_folder := formula_module_folder(desc.name)
	foundation.reset_folder(out_folder) or_return

	build_source := formula_module_build_source(desc, source_desc, imports[:], bindings, has_floor, base_floor) or_return
	build_file := formula_module_build_file(desc.name)
	if err := os.write_entire_file(build_file, build_source); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", build_file, err)
		return {}, false
	}

	started := time.tick_now()
	foundation.run(formula_module_compile_command(toolchain, desc.name, release)) or_return
	elapsed := time.tick_since(started)

	output_path := formula_module_output_file(desc.name)
	built := foundation.read_file(output_path) or_return
	if validation_error := module.validate(built); validation_error != .None {
		fmt.eprintfln("modustool: Formula module %s failed module.validate: %v", output_path, validation_error)
		return {}, false
	}
	if int(module.count(built, .Exports)) != len(source_desc.exports) + 1 {
		fmt.eprintfln("modustool: Formula module %s has %d exports, expected %d", desc.name, int(module.count(built, .Exports)) - 1, len(source_desc.exports))
		return {}, false
	}
	if desc.form == .Library {
		module_is_a_library_check(desc.name, built) or_return
	}

	procs: []Debug_Procedure
	if procs_bytes, read_ok := foundation.read_file(formula_module_procs_file(desc.name)); read_ok {
		procs = formula_module_procs_parse(string(procs_bytes), formula_module_code_end(built), allocator)
	}

	return Formula_Module_Result{
		name         = strings.clone(desc.name, allocator),
		module_bytes = slice.clone(built, allocator),
		procedures   = procs,
		compile_time = elapsed,
	}, true
}

// formula_module_debug_object_write encodes a valid Modus `.debug` object for a
// Formula-compiled module so `debug_image_write` and fault stack traces work
// without an ELF/DWARF link step.
formula_module_debug_object_write :: proc(name: string, module_bytes: []u8, procedures: []Debug_Procedure) -> bool {
	code_end := formula_module_code_end(module_bytes)
	if code_end == 0 {
		fmt.eprintfln("modustool: Formula module %s has no executable segment for debug object", name)
		return false
	}
	object, encode_error := debug_object_encode(procedures, nil, code_end, blake3.hash(module_bytes), nil, {})
	if encode_error != "" {
		fmt.eprintfln("modustool: Formula debug object of %s: %s", name, encode_error)
		return false
	}
	if fault := debug_object.check(object); fault != .None {
		fmt.eprintfln("modustool: Formula debug object of %s refused: %s", name, debug_object.fault_sentences[fault])
		return false
	}
	if err := os.write_entire_file(debug_object_path(name), object); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", debug_object_path(name), err)
		return false
	}
	return true
}

// formula_module_install compiles `desc` with Formula, writes `<name>.module`
// and `<name>.debug` into `foundation.module_build_folder`, clears any stale
// Odin incremental build records (so a later default build rebuilds with Odin),
// and logs compile time and binary size comparison.
formula_module_install :: proc(toolchain: Formula_Toolchain, desc: foundation.Module_Description, release := true) -> (result: Formula_Module_Result, ok: bool) {
	// Capture any existing Odin-built `.module` size before overwriting when a
	// valid Odin build record is present beside it.
	odin_size := 0
	if os.is_file(module_convert_record_path(desc.name)) {
		if existing, err := os.read_entire_file(foundation.module_path(desc.name), context.temp_allocator); err == nil {
			odin_size = len(existing)
		}
	}

	built := formula_module_build_to_bytes(toolchain, desc, nil, release, context.temp_allocator) or_return
	built.odin_bytes = odin_size

	module_folder := foundation.join(foundation.module_build_folder, "/", desc.name)
	foundation.make_folder(module_folder) or_return
	if err := os.write_entire_file(foundation.module_path(desc.name), built.module_bytes); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", foundation.module_path(desc.name), err)
		return {}, false
	}
	if debug_information {
		formula_module_debug_object_write(desc.name, built.module_bytes, built.procedures) or_return
	}
	// Clear Odin build records so a subsequent default build (without
	// `--formula-modules`) rebuilds the module with Odin instead of keeping
	// Formula bytes under an old Odin record.
	_ = os.remove(module_compile_record_path(desc.name))
	_ = os.remove(module_convert_record_path(desc.name))
	// Write empty reached-fact list so downstream readers see consistent state.
	_ = module_reached_facts_write(desc.name, nil)

	if odin_size > 0 {
		delta := len(built.module_bytes) - odin_size
		sign := delta >= 0 ? "+" : ""
		fmt.printfln(
			"modustool: formula module %s: %d bytes (Odin/LLVM: %d bytes, %s%d bytes) in %.1f ms (%d exports, %d rebases)",
			desc.name,
			len(built.module_bytes),
			odin_size,
			sign,
			delta,
			time.duration_milliseconds(built.compile_time),
			int(module.count(built.module_bytes, .Exports)) - 1,
			module.count(built.module_bytes, .Rebases),
		)
	} else {
		fmt.printfln(
			"modustool: formula module %s: %d bytes in %.1f ms (%d exports, %d rebases)",
			desc.name,
			len(built.module_bytes),
			time.duration_milliseconds(built.compile_time),
			int(module.count(built.module_bytes, .Exports)) - 1,
			module.count(built.module_bytes, .Rebases),
		)
	}
	return built, true
}

// formula_module_description_find locates one module description by name.
formula_module_description_find :: proc(name: string) -> (desc: foundation.Module_Description, found: bool) {
	for item in foundation.module_descriptions() {
		if item.name == name {
			return item, true
		}
	}
	return {}, false
}

// boot_image_replace_modules reads an existing encoded boot image, substitutes
// every module named in `overrides` with its replacement `.module` bytes,
// re-encodes the image, and verifies its `image_tree` manifest.
boot_image_replace_modules :: proc(source_image_path, target_image_path: string, overrides: map[string][]u8) -> (replaced: int, ok: bool) {
	source_bytes := foundation.read_file(source_image_path) or_return
	module_entries, resource_entries, valid := info.image_tables(source_bytes)
	if !valid {
		fmt.eprintfln("modustool: %s is not a valid boot image", source_image_path)
		return 0, false
	}
	files := make([dynamic]Image_File, 0, len(module_entries) + len(resource_entries), context.temp_allocator)
	for &entry in module_entries {
		name := system_description.name_of(&entry.name)
		if replacement, has_override := overrides[name]; has_override {
			append(&files, Image_File{name = name, file = replacement})
			replaced += 1
		} else {
			bytes, inside := info.image_entry_bytes(source_bytes, &entry)
			if !inside {
				fmt.eprintfln("modustool: %s: module entry %s is out of bounds", source_image_path, name)
				return 0, false
			}
			append(&files, Image_File{name = name, file = bytes})
		}
	}
	module_count := len(files)
	for &entry in resource_entries {
		name := system_description.name_of(&entry.name)
		bytes, inside := info.image_entry_bytes(source_bytes, &entry)
		if !inside {
			fmt.eprintfln("modustool: %s: resource entry %s is out of bounds", source_image_path, name)
			return 0, false
		}
		append(&files, Image_File{name = name, file = bytes})
	}
	encoded := boot_image_encode(files[:], module_count)
	if verify_problem := boot_image_verify_image_tree(encoded); verify_problem != "" {
		fmt.eprintfln("modustool: %s: %s", target_image_path, verify_problem)
		return 0, false
	}
	if err := os.write_entire_file(target_image_path, encoded); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", target_image_path, err)
		return 0, false
	}
	return replaced, true
}

// load_module_bytes_on_host loads an in-memory `.module` file (such as a
// Formula-compiled module not installed in `build/modules/`) into the host
// process address space using Modus's own `modus:contract/module` loader.
load_module_bytes_on_host :: proc(name: string, file: []u8, imports: []Host_Module) -> (loaded: Host_Module, ok: bool) {
	fail :: proc(name: string, format: string, args: ..any) -> (Host_Module, bool) {
		fmt.eprintf("modustool: load %s: ", name)
		fmt.eprintfln(format, ..args)
		return {}, false
	}
	if error := module.validate(file); error != .None {
		return fail(name, "%v", error)
	}
	head, _ := module.header(file)
	if int(module.count(file, .Imports)) != len(imports) + 1 {
		return fail(name, "the module has %d imports; %d were given", module.count(file, .Imports) - 1, len(imports))
	}
	bound := make([dynamic]module.Bound_Import, context.temp_allocator)
	for item, index in imports {
		record, _ := module.record(file, .Imports, u32(index + 1), module.Import)
		if record.hash != blake3.hash(item.file) {
			return fail(name, "import %d does not have the hash that the module names", index + 1)
		}
		append(&bound, module.Bound_Import{file = item.file, base = uintptr(raw_data(item.memory))})
	}
	return host_module_map_and_bind(name, file, head, bound[:])
}
