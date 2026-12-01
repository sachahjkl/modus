// Compile the recipes of the C packages of lexpkgs (Lua 5.4.7, zstd 1.5.7,
// SQLite 3.54.1) with chibicc itself (stage 1 self-hosted or stage 0) and
// the x86-64 assembler of modus in place of the clang of the host
// (src/md/features/bootstrap.md; src/md/features/c_compiler.md).
package build

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "internal:assemble/assembler"
import "modus:contract/blake3"
import module "modus:contract/module"
import writer "modus:contract/module_file_writer"

// Computed: virtual reservation for one chibicc compilation of a large unit
// such as sqlite3.c (9 MiB amalgamation). Linux commits pages on first write.
C_WORLD_CHIBICC_ARENA_BYTES :: 1 << 30

// Assembly support unit providing setjmp, longjmp, and sqrtsd for C programs
// compiled by chibicc (which lacks GCC inline assembly constraints).
C_WORLD_THIN_LIBC_CHIBICC_ASM :: C_WORLD_PROGRAMS_DIR + "/thin_libc/modus_thin_libc_chibicc.s"

// Report produced when compiling an upstream C library with chibicc.
C_World_Chibicc_Build_Report :: struct {
	program:         C_World_Program,
	unit_count:      int,
	assembly_bytes:  int,
	module_size:     int,
	module_hash:     blake3.Hash,
	failing_unit:    string,
	diagnostic:      string,
}

// Headers supplied directly by chibicc's built-in `include/` table so its
// compiler-specific `va_list`, `offsetof`, and float macros remain active.
@(private = "file")
c_world_is_chibicc_builtin_header :: proc(basename: string) -> bool {
	switch basename {
	case "float.h", "stdalign.h", "stdarg.h", "stdatomic.h", "stdbool.h", "stddef.h", "stdnoreturn.h":
		return true
	}
	return false
}

// Recursively collect all `.h` files under current_dir and register them under
// logical_prefix/<relpath> in the header table.
@(private = "file")
c_world_collect_headers_recursive :: proc(
	current_dir: string,
	rel_dir: string,
	logical_prefixes: []string,
	skip_chibicc_builtins: bool,
	headers: ^[dynamic]C_Readable_File,
	seen: ^map[string]bool,
	allocator := context.temp_allocator,
) -> bool {
	entries, err := os.read_all_directory_by_path(current_dir, allocator)
	if err != nil {
		return false
	}
	slice.sort_by(entries, proc(a, b: os.File_Info) -> bool {
		return a.name < b.name
	})
	for entry in entries {
		rel := rel_dir == "" ? entry.name : strings.concatenate({rel_dir, "/", entry.name}, allocator)
		if entry.type == .Directory {
			c_world_collect_headers_recursive(entry.fullpath, rel, logical_prefixes, skip_chibicc_builtins, headers, seen, allocator) or_return
			continue
		}
		if !strings.has_suffix(entry.name, ".h") {
			continue
		}
		if skip_chibicc_builtins && c_world_is_chibicc_builtin_header(entry.name) {
			continue
		}
		bytes, read_err := os.read_entire_file(entry.fullpath, allocator)
		if read_err != nil {
			return false
		}
		for prefix in logical_prefixes {
			logical := prefix == "" ? rel : strings.concatenate({prefix, "/", rel}, allocator)
			if seen[logical] {
				continue
			}
			seen[logical] = true
			append(headers, C_Readable_File{
				name  = strings.clone_to_cstring(logical, allocator),
				bytes = raw_data(bytes),
				size  = u64(len(bytes)),
			})
		}
	}
	return true
}

// Format a recipe `define:` value (`NAME` or `NAME=VALUE`) into a C `#define` line.
@(private = "file")
c_world_format_define_line :: proc(b: ^strings.Builder, define_value: string) {
	eq := strings.index_byte(define_value, '=')
	if eq < 0 {
		fmt.sbprintf(b, "#define %s 1\n", define_value)
	} else {
		fmt.sbprintf(b, "#define %s %s\n", define_value[:eq], define_value[eq + 1:])
	}
}

// Run one chibicc stage module on a single C unit with a large on-demand arena
// and non-NULL empty export list so all non-static functions emit `global`
// labels and manifest binding can attach full typed metadata.
@(private = "file")
c_world_chibicc_compile_unit :: proc(
	stage_compiler: []u8,
	headers: []C_Readable_File,
	source: C_Program_File,
	allocator := context.allocator,
) -> (text: []u8, diagnostic: string, ok: bool) {
	when ODIN_ARCH != .amd64 {
		return nil, "chibicc compilation runs on x86-64 hosts only", false
	} else {
		if problem := module.validate(stage_compiler); problem != .None {
			return nil, fmt.tprintf("compiler stage module is invalid: %v", problem), false
		}
		head, _ := module.header(stage_compiler)
		memory, mem_err := virtual.reserve_and_commit(uint(head.memory_size))
		if mem_err != nil {
			return nil, "cannot allocate memory for chibicc stage", false
		}
		defer virtual.release(raw_data(memory), uint(head.memory_size))
		module.copy_segments(stage_compiler, memory)
		if module.rebase(stage_compiler, memory, uintptr(raw_data(memory))) != .None {
			return nil, "cannot rebase chibicc stage", false
		}
		for index in 1 ..< module.count(stage_compiler, .Segments) {
			segment, _ := module.record(stage_compiler, .Segments, index, module.Segment)
			if .Execute in segment.flags && !virtual.protect(&memory[segment.memory_offset], uint(segment.memory_size), {.Read, .Execute}) {
				return nil, "cannot mark chibicc stage code executable", false
			}
		}
		export_index := module.export_find(stage_compiler, C_SELF_HOST_EXPORT)
		address, found := module.export_address(stage_compiler, uintptr(raw_data(memory)), export_index)
		if !found {
			return nil, "compiler stage module lacks " + C_SELF_HOST_EXPORT, false
		}

		arena_memory, arena_err := virtual.reserve_and_commit(C_WORLD_CHIBICC_ARENA_BYTES)
		if arena_err != nil {
			return nil, "cannot reserve arena for chibicc unit", false
		}
		defer virtual.release(raw_data(arena_memory), C_WORLD_CHIBICC_ARENA_BYTES)

		arena := C_Arena{memory = arena_memory}
		diagnostic_bytes: [C_SELF_HOST_DIAGNOSTIC_BYTES]u8
		// Non-NULL export_names with count 0 tells compile.c to emit `global`
		// labels for all external functions without enforcing integer-only
		// inline `export` directives; manifest binding defines the exports.
		empty_export_sentinel: [1]cstring = {""}
		call := C_Compile_Call{
			source                  = raw_data(source.bytes),
			source_size             = u64(len(source.bytes)),
			memory_provider         = c_arena_provide,
			memory_provider_context = &arena,
			diagnostic              = &diagnostic_bytes[0],
			diagnostic_capacity     = C_SELF_HOST_DIAGNOSTIC_BYTES,
			source_name             = strings.clone_to_cstring(source.name, context.temp_allocator),
			program_files           = raw_data(headers),
			program_file_count      = u64(len(headers)),
			export_names            = &empty_export_sentinel[0],
			export_name_count       = 0,
			error_offset            = -1,
		}
		entry := (proc "c" (record_address: i64) -> i64)(rawptr(address))
		word := entry(i64(uintptr(&call)))
		switch word {
		case i64(C_Compile_Result.Done):
			text = make([]u8, int(call.text_size), allocator)
			copy(text, call.text[:call.text_size])
			return text, "", true
		case i64(C_Compile_Result.Refused):
			return nil, strings.clone(string(diagnostic_bytes[:min(call.diagnostic_size, C_SELF_HOST_DIAGNOSTIC_BYTES)]), context.temp_allocator), false
		}
		return nil, fmt.tprintf("chibicc returned unknown status word %d", word), false
	}
}

// Assemble a multi-unit AT&T assembly program with dynamic workspace scaling
// and bind its global code symbols to a parsed Module_Manifest via
// module_parts_finalize.
c_world_assemble_with_manifest :: proc(
	name: string,
	assembly_text: string,
	manifest: Module_Manifest,
	allocator := context.allocator,
) -> (file: []u8, diagnostic: string, ok: bool) {
	if len(assembly_text) == 0 {
		return nil, "assembly text is empty", false
	}
	scale := assembler.workspace_scale_of_text(u64(len(assembly_text)))
	for {
		bounds := assembler.workspace_bounds_of_scale(scale)
		ws_bytes := assembler.workspace_bytes(bounds)
		ws_mem, mem_err := virtual.reserve_and_commit(uint(ws_bytes))
		if mem_err != nil {
			return nil, fmt.tprintf("cannot allocate assembler workspace (scale %d, %d bytes)", scale, ws_bytes), false
		}
		workspace, carved := assembler.workspace_carve(ws_mem, bounds)
		if !carved {
			virtual.release(raw_data(ws_mem), uint(ws_bytes))
			return nil, "cannot carve assembler workspace", false
		}
		parts, refusal := assembler.assemble(assembly_text, &workspace)
		next_scale, grow := assembler.workspace_scale_after(refusal, scale)
		if grow {
			virtual.release(raw_data(ws_mem), uint(ws_bytes))
			scale = next_scale
			continue
		}
		defer virtual.release(raw_data(ws_mem), uint(ws_bytes))
		if refusal.refusal != .None {
			line_start := int(refusal.place.offset) - int(refusal.place.column) + 1
			if line_start < 0 {
				line_start = 0
			}
			line_end := line_start
			for line_end < len(assembly_text) && assembly_text[line_end] != '\n' {
				line_end += 1
			}
			return nil, fmt.tprintf(
				"assembler refused line %d, col %d (%v, %s, val %d): %s",
				refusal.place.line,
				refusal.place.column,
				refusal.refusal,
				assembler.refusal_sentence(refusal.refusal),
				refusal.value,
				assembly_text[line_start:line_end],
			), false
		}

		// Build a map of defined global labels from the assembled workspace.
		global_code := make(map[string]u64, 256, context.temp_allocator)
		global_data := make(map[string]u64, 64, context.temp_allocator)
		data_base := len(parts.segments) > 1 ? parts.segments[1].memory_offset : u64(0)
		for i in 0 ..< workspace.label_count {
			lbl := workspace.labels[i]
			if !lbl.global || !lbl.defined {
				continue
			}
			switch lbl.section {
			case .Code:
				global_code[lbl.name] = lbl.offset
			case .Data:
				global_data[lbl.name] = data_base + lbl.offset
			}
		}

		export_parts := make([]writer.Export_Part, len(manifest.description.exports), context.temp_allocator)
		for exp, idx in manifest.description.exports {
			code_offset, found := global_code[exp.name]
			if !found {
				return nil, fmt.tprintf("manifest export %q was not defined as a global code symbol", exp.name), false
			}
			export_parts[idx] = export_part_from_description(exp, code_offset)
		}

		images := make([]Segment_Image, len(parts.segments), context.temp_allocator)
		memory_size := u64(0)
		for seg, idx in parts.segments {
			images[idx] = Segment_Image{
				record = module.Segment{
					memory_offset = seg.memory_offset,
					memory_size   = seg.memory_size,
					flags         = seg.flags,
				},
				data = seg.data,
			}
			end := seg.memory_offset + seg.memory_size
			if end > memory_size {
				memory_size = end
			}
		}

		rebases := make([]u64, len(parts.rebases), context.temp_allocator)
		copy(rebases, parts.rebases)

		own_hash_place, has_own_hash := global_data[module.OWN_HASH_PLACE_SYMBOL]
		built, finalized := module_parts_finalize(
			name,
			images,
			memory_size,
			manifest.description,
			export_parts,
			nil,
			nil,
			rebases,
			own_hash_place,
			has_own_hash,
			nil,
			nil,
		)
		if !finalized {
			return nil, fmt.tprintf("module_parts_finalize refused assembled %s", name), false
		}
		defer delete(built)
		if val_err := module.validate(built); val_err != .None {
			return nil, fmt.tprintf("assembled %s failed module.validate: %v", name, val_err), false
		}
		return slice.clone(built, allocator), "", true
	}
}

// c_world_build_recipe_with_chibicc compiles the recipe of a C package of
// lexpkgs (Lua 5.4.7, zstd 1.5.7 or SQLite 3.54.1) with the given chibicc
// stage module (for example the self-hosted stage 1) and the x86-64
// assembler of modus, and gives a checked module with the description of its
// manifest. It reads the recipe through the one reader (c_recipe_read) and
// runs no clang and no ld.lld. work_dir holds the contract headers.
c_world_build_recipe_with_chibicc :: proc(
	stage_compiler: []u8,
	program: C_World_Program,
	work_dir: string,
	allocator := context.allocator,
) -> (mod_bytes: []u8, report: C_World_Chibicc_Build_Report, ok: bool) {
	report.program = program
	spec := C_WORLD_PROGRAM_SPECS[program]
	if module.validate(stage_compiler) != .None {
		report.diagnostic = "the compiler stage module is refused by its check"
		return nil, report, false
	}
	source_root := os.get_env(spec.env_var, context.temp_allocator)
	if source_root == "" {
		report.diagnostic = fmt.tprintf("%s is not set in the environment", spec.env_var)
		return nil, report, false
	}
	recipe_path := c_world_recipe_path(program)
	if recipe_path == "" {
		report.diagnostic = fmt.tprintf("%s is not set in the environment", LEXPKGS_SOURCE_VARIABLE)
		return nil, report, false
	}
	_, folders, folders_problem := c_package_folders(recipe_path, source_root, work_dir)
	if folders_problem != "" {
		report.diagnostic = folders_problem
		return nil, report, false
	}
	recipe, recipe_problem := c_recipe_read(spec.name, recipe_path)
	if recipe_problem != "" {
		report.diagnostic = recipe_problem
		return nil, report, false
	}
	plan, plan_problem := c_recipe_module_plan(recipe, folders)
	if plan_problem != "" {
		report.diagnostic = plan_problem
		return nil, report, false
	}
	manifest, man_problem := manifest_parse(plan.manifest_text)
	if man_problem != "" {
		report.diagnostic = fmt.tprintf("manifest refused: %s", man_problem)
		return nil, report, false
	}

	// The header table of chibicc. Each folder of the plan registers its
	// headers under "libc/include", the folder that chibicc searches; the
	// package and the source also register them under the name of the
	// package, the folder of their C files, for a quoted include.
	headers := make([dynamic]C_Readable_File, context.temp_allocator)
	seen := make(map[string]bool, 256, context.temp_allocator)
	Header_Folder :: struct {
		folder:            string,
		prefixes:          []string,
		skip_chibicc_own:  bool,
	}
	thin_libc_include := strings.concatenate({folders.thin_libc, "/include"}, context.temp_allocator)
	header_folders := [?]Header_Folder {
		{folders.package_folder, {"libc/include", spec.name}, false},
		{folders.glue, {"libc/include"}, false},
		{folders.contract_headers, {"libc/include"}, false},
		{thin_libc_include, {"libc/include"}, true},
		// Under "libc" too, for "../modus_thin_libc.h" from libc/include/*.h.
		{folders.thin_libc, {"libc", "libc/include", "thin_libc"}, false},
		{folders.source_root, {spec.name, "libc/include"}, false},
	}
	for item in header_folders {
		if !c_world_collect_headers_recursive(item.folder, "", item.prefixes, item.skip_chibicc_own, &headers, &seen) {
			report.diagnostic = fmt.tprintf("cannot collect headers from %s", item.folder)
			return nil, report, false
		}
	}

	// The definitions of the recipe, then its forced headers, as a prologue of
	// each file of the source; the adapters get the definitions only.
	define_builder := strings.builder_make(context.temp_allocator)
	for def in recipe.defines {
		c_world_format_define_line(&define_builder, def)
	}
	define_prologue := strings.to_string(define_builder)
	source_prologue_builder := strings.builder_make(context.temp_allocator)
	strings.write_string(&source_prologue_builder, define_prologue)
	for header in recipe.force_includes {
		fmt.sbprintf(&source_prologue_builder, "#include %q\n", header)
	}
	source_prologue := strings.to_string(source_prologue_builder)

	Chibicc_Unit :: struct {
		path:     string,
		logical:  string,
		prologue: string,
	}
	units := make([dynamic]Chibicc_Unit, context.temp_allocator)
	for path in recipe.compiles {
		append(&units, Chibicc_Unit{strings.concatenate({folders.source_root, "/", path}, context.temp_allocator), strings.concatenate({spec.name, "/", path}, context.temp_allocator), source_prologue})
	}
	for path in recipe.adapters {
		append(&units, Chibicc_Unit{c_package_path(folders, path), strings.concatenate({spec.name, "/", path}, context.temp_allocator), define_prologue})
	}
	switch recipe.runtime {
	case .Thin_Libc:
		for file in C_THIN_LIBC_FILES {
			append(&units, Chibicc_Unit{strings.concatenate({folders.thin_libc, "/", file}, context.temp_allocator), strings.concatenate({"thin_libc/", file}, context.temp_allocator), ""})
		}
	}

	joined := strings.builder_make(context.allocator)
	defer strings.builder_destroy(&joined)
	for unit in units {
		raw_bytes, read_err := os.read_entire_file(unit.path, context.temp_allocator)
		if read_err != nil {
			report.failing_unit = unit.logical
			report.diagnostic = fmt.tprintf("cannot read %s: %v", unit.path, read_err)
			return nil, report, false
		}
		unit_bytes := raw_bytes
		if len(unit.prologue) > 0 {
			combined := make([]u8, len(unit.prologue) + len(raw_bytes), context.temp_allocator)
			copy(combined, unit.prologue)
			copy(combined[len(unit.prologue):], raw_bytes)
			unit_bytes = combined
		}
		asm_text, diag, compiled_ok := c_world_chibicc_compile_unit(stage_compiler, headers[:], {name = unit.logical, bytes = unit_bytes}, context.temp_allocator)
		if !compiled_ok {
			report.failing_unit = unit.logical
			report.diagnostic = diag
			return nil, report, false
		}
		strings.write_bytes(&joined, asm_text)
		report.unit_count += 1
	}

	// Append the thin_libc assembly unit (setjmp, longjmp, sqrt).
	asm_support, asm_read_err := os.read_entire_file(C_WORLD_THIN_LIBC_CHIBICC_ASM, context.temp_allocator)
	if asm_read_err != nil {
		report.failing_unit = C_WORLD_THIN_LIBC_CHIBICC_ASM
		report.diagnostic = fmt.tprintf("cannot read %s: %v", C_WORLD_THIN_LIBC_CHIBICC_ASM, asm_read_err)
		return nil, report, false
	}
	strings.write_bytes(&joined, asm_support)

	full_asm := strings.to_string(joined)
	report.assembly_bytes = len(full_asm)

	assembled, asm_diag, asm_ok := c_world_assemble_with_manifest(spec.name, full_asm, manifest, allocator)
	if !asm_ok {
		report.failing_unit = "assemble"
		report.diagnostic = asm_diag
		return nil, report, false
	}
	report.module_size = len(assembled)
	report.module_hash = blake3.hash(assembled)
	return assembled, report, true
}
