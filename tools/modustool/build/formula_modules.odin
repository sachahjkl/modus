package build

import "modus:contract/blake3"
import info "modus:contract/boot_info"
import debug_object "modus:contract/debug_object"
import module "modus:contract/module"
import "modus:contract/system_description"
import "core:fmt"
import "core:mem"
import "core:odin/ast"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import "modustool:foundation"

// Real Modus module compilation with Formula (`formula translate` +
// `formula:module_image` + `modus:contract/module_file_writer` for pure Odin
// modules, and `formula:elf` `ET_REL` `.o` + `module_objects_link` + `convert`
// for modules linking C outside sources or custom `.asm` files), producing
// validated `.module` binaries across every `src/modules/` package.

// Flags for `modustool build --formula-modules` and
// `modustool build --formula-modules=<comma-list>`.
BUILD_FORMULA_MODULES_FLAG :: "--formula-modules"
BUILD_FORMULA_MODULES_PREFIX :: "--formula-modules="

// Working folder under `build/formula/` for generated Formula module build
// programs and their compiled `.module` outputs.
FORMULA_MODULES_FOLDER :: FORMULA_BUILD_FOLDER + "/modules"

// Module names selected for Formula compilation during `modustool build`.
// Empty in default builds so the Odin/LLVM path stays unchanged unless opted in.
build_formula_modules: []string

// One imported procedure binding resolved against an imported Modus module.
Formula_Import_Binding :: struct {
	symbol:       string, // Export name in the imported module (and default Formula lookup name).
	lookup_names: []string, // Formula procedure identifier(s) to probe via `compiler.procedure_place`.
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

// formula_verified_module_names returns all eligible freestanding Modus module
// names under `src/modules/` (every system service, library, application,
// demonstration, and test module).
formula_verified_module_names :: proc(allocator := context.temp_allocator) -> []string {
	descriptions := foundation.module_descriptions()
	result := make([dynamic]string, 0, len(descriptions), allocator)
	for desc in descriptions {
		if !strings.has_prefix(desc.source, "src/modules/") {
			continue
		}
		if formula_module_eligibility_problem(desc) != "" {
			continue
		}
		append(&result, desc.name)
	}
	return result[:]
}

// formula_boot_image_module_names returns all eligible freestanding Modus
// module names under `src/modules/` that belong in the main boot image.
formula_boot_image_module_names :: proc(allocator := context.temp_allocator) -> []string {
	descriptions := foundation.module_descriptions()
	result := make([dynamic]string, 0, len(descriptions), allocator)
	for desc in descriptions {
		if !strings.has_prefix(desc.source, "src/modules/") || !foundation.module_in_boot_image(desc) {
			continue
		}
		if formula_module_eligibility_problem(desc) != "" {
			continue
		}
		append(&result, desc.name)
	}
	return result[:]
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

// formula_module_needs_object_link reports whether `desc` links C outside
// source or custom `.asm` files alongside its Formula-compiled Odin code via
// `formula:elf` (`ET_REL` `.o`) and `module_objects_link`.
formula_module_needs_object_link :: proc(desc: foundation.Module_Description) -> bool {
	if desc.outside_source.folder != "" {
		return true
	}
	if asm_files, ok := foundation.files_with_suffix(desc.source, ".asm"); ok && len(asm_files) > 0 {
		return true
	}
	return false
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
	if !strings.has_prefix(desc.source, "src/") {
		return fmt.tprintf("module `%s` source `%s` is not under `src/`", desc.name, desc.source)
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
formula_module_compile_command :: proc(toolchain: Formula_Toolchain, name: string, release := true, defines: []string = nil) -> []string {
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
	)
	for define in defines {
		append(&command, "--define", define)
	}
	append(&command,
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

// Runtime and system x86-64 machine-code routines bound directly by Formula
// module builds when referenced (`enter.asm` and `memory.asm`), removing any
// need for NASM or `ld.lld` on the Formula module path.
@(private = "file")
FORMULA_RUNTIME_BINDINGS_FM :: `
Runtime_Binding :: struct {
	name: string,
	code: []u8,
}

// enter.asm: system_enter(wait: u64) -> u64
RT_SYSTEM_ENTER :: [?]u8{0x0F, 0x05, 0xC3}
// enter.asm: thread_record() -> ^op.Thread_Record
RT_THREAD_RECORD :: [?]u8{0x65, 0x48, 0x8B, 0x04, 0x25, 0x00, 0x00, 0x00, 0x00, 0xC3}
// enter.asm: port_write_8(port: u16, value: u8)
RT_PORT_WRITE_8 :: [?]u8{0x89, 0xFA, 0x89, 0xF0, 0xEE, 0xC3}
// enter.asm: port_read_8(port: u16) -> u8
RT_PORT_READ_8 :: [?]u8{0x89, 0xFA, 0x31, 0xC0, 0xEC, 0xC3}
// enter.asm: port_write_32(port: u16, value: u32)
RT_PORT_WRITE_32 :: [?]u8{0x89, 0xFA, 0x89, 0xF0, 0xEF, 0xC3}
// enter.asm: port_read_32(port: u16) -> u32
RT_PORT_READ_32 :: [?]u8{0x89, 0xFA, 0xED, 0xC3}
// enter.asm: export_call(address, integers, floats, results)
RT_EXPORT_CALL :: [?]u8{
	0x55, 0x48, 0x89, 0xE5, 0x53, 0x41, 0x54, 0x48, 0x83, 0xEC, 0x50,
	0x49, 0x89, 0xFB, 0x49, 0x89, 0xF2, 0x48, 0x89, 0xCB,
	0x49, 0x8B, 0x42, 0x30, 0x48, 0x89, 0x04, 0x24,
	0x49, 0x8B, 0x42, 0x38, 0x48, 0x89, 0x44, 0x24, 0x08,
	0x49, 0x8B, 0x42, 0x40, 0x48, 0x89, 0x44, 0x24, 0x10,
	0x49, 0x8B, 0x42, 0x48, 0x48, 0x89, 0x44, 0x24, 0x18,
	0x49, 0x8B, 0x42, 0x50, 0x48, 0x89, 0x44, 0x24, 0x20,
	0x49, 0x8B, 0x42, 0x58, 0x48, 0x89, 0x44, 0x24, 0x28,
	0x49, 0x8B, 0x42, 0x60, 0x48, 0x89, 0x44, 0x24, 0x30,
	0x49, 0x8B, 0x42, 0x68, 0x48, 0x89, 0x44, 0x24, 0x38,
	0x49, 0x8B, 0x42, 0x70, 0x48, 0x89, 0x44, 0x24, 0x40,
	0x49, 0x8B, 0x42, 0x78, 0x48, 0x89, 0x44, 0x24, 0x48,
	0xF3, 0x0F, 0x7E, 0x02, 0xF3, 0x0F, 0x7E, 0x4A, 0x08,
	0xF3, 0x0F, 0x7E, 0x52, 0x10, 0xF3, 0x0F, 0x7E, 0x5A, 0x18,
	0xF3, 0x0F, 0x7E, 0x62, 0x20, 0xF3, 0x0F, 0x7E, 0x6A, 0x28,
	0xF3, 0x0F, 0x7E, 0x72, 0x30, 0xF3, 0x0F, 0x7E, 0x7A, 0x38,
	0x49, 0x8B, 0x3A, 0x49, 0x8B, 0x72, 0x08, 0x49, 0x8B, 0x52, 0x10,
	0x49, 0x8B, 0x4A, 0x18, 0x4D, 0x8B, 0x42, 0x20, 0x4D, 0x8B, 0x4A, 0x28,
	0x41, 0xFF, 0xD3,
	0x48, 0x89, 0x03, 0x48, 0x89, 0x53, 0x08,
	0x66, 0x0F, 0xD6, 0x43, 0x10, 0x66, 0x0F, 0xD6, 0x4B, 0x18,
	0x48, 0x83, 0xC4, 0x50, 0x41, 0x5C, 0x5B, 0x5D, 0xC3,
}
// memory.asm: erase_secret_bytes(destination, count) -> destination
RT_ERASE_SECRET_BYTES :: [?]u8{
	0x48, 0x89, 0xF8, 0x48, 0x85, 0xF6, 0x74, 0x0B,
	0xC6, 0x07, 0x00, 0x48, 0xFF, 0xC7, 0x48, 0xFF, 0xCE, 0x75, 0xF5, 0xC3,
}
// memory.asm: erase_stack_below_the_caller()
RT_ERASE_STACK :: [?]u8{
	0x48, 0x8D, 0x7C, 0x24, 0xF8,
	0x48, 0x8D, 0x8C, 0x24, 0x00, 0xC0, 0xFF, 0xFF,
	0x31, 0xC0, 0x48, 0x89, 0x07, 0x48, 0x83, 0xEF, 0x08,
	0x48, 0x39, 0xCF, 0x73, 0xF4, 0xC3,
}
// memory.asm: copy_bytes_without_overlap(dst, src, count) -> dst
RT_COPY_NO_OVERLAP :: [?]u8{0x48, 0x89, 0xF8, 0x48, 0x89, 0xD1, 0xF3, 0xA4, 0xC3}
// memory.asm: copy_bytes_with_overlap(dst, src, count) -> dst
RT_COPY_OVERLAP :: [?]u8{
	0x48, 0x89, 0xF8, 0x48, 0x89, 0xD1, 0x48, 0x39, 0xF7, 0x76, 0x18,
	0x4C, 0x8D, 0x04, 0x16, 0x4C, 0x39, 0xC7, 0x73, 0x0F, 0xFD,
	0x48, 0x8D, 0x74, 0x16, 0xFF, 0x48, 0x8D, 0x7C, 0x17, 0xFF,
	0xF3, 0xA4, 0xFC, 0xC3, 0xF3, 0xA4, 0xC3,
}
// memory.asm: fill_bytes_with_value(dst, value, count) -> dst
RT_FILL_BYTES :: [?]u8{0x49, 0x89, 0xF8, 0x89, 0xF0, 0x48, 0x89, 0xD1, 0xF3, 0xAA, 0x4C, 0x89, 0xC0, 0xC3}

align_up_16 :: proc(value: int) -> int {
	return (value + 15) & ~int(15)
}

read_u64_le :: proc(buf: []u8, offset: int) -> u64 {
	return u64(buf[offset + 0]) |
		(u64(buf[offset + 1]) << 8) |
		(u64(buf[offset + 2]) << 16) |
		(u64(buf[offset + 3]) << 24) |
		(u64(buf[offset + 4]) << 32) |
		(u64(buf[offset + 5]) << 40) |
		(u64(buf[offset + 6]) << 48) |
		(u64(buf[offset + 7]) << 56)
}

formula_fact_key_mix :: proc(raw: u64) -> u64 {
	k := raw
	k = (k ~ (k >> 30)) * 0xbf58476d1ce4e5b9
	k = (k ~ (k >> 27)) * 0x94d049bb133111eb
	return k ~ (k >> 31)
}

sort_facts :: proc(values: []writer.Fact_Part) {
	for i := 1; i < len(values); i += 1 {
		key := values[i]
		j := i - 1
		for j >= 0 && values[j].key > key.key {
			values[j + 1] = values[j]
			j -= 1
		}
		values[j + 1] = key
	}
}
`

// formula_source_is_freestanding reports whether an Odin source file's `#+build`
// lines allow compiling for Freestanding amd64.
@(private = "file")
formula_source_is_freestanding :: proc(source: string) -> bool {
	tag_matches_freestanding :: proc(tag: string) -> bool {
		switch tag {
		case "freestanding", "amd64", "!linux", "!windows", "!darwin", "!unix", "!freebsd", "!openbsd", "!netbsd", "!wasi", "!js", "!orca", "!modus":
			return true
		case "!freestanding", "!amd64", "linux", "windows", "darwin", "unix", "freebsd", "openbsd", "netbsd", "wasi", "js", "orca", "modus", "arm64", "arm32", "i386", "wasm32", "wasm64p32":
			return false
		case:
			return true
		}
	}
	rest := source
	for line in strings.split_lines_iterator(&rest) {
		trimmed := strings.trim_space(line)
		if trimmed == "" || strings.has_prefix(trimmed, "//") {
			continue
		}
		if strings.has_prefix(trimmed, "#+build") {
			body := strings.trim_space(trimmed[len("#+build"):])
			if comment := strings.index(body, "//"); comment >= 0 {
				body = strings.trim_space(body[:comment])
			}
			clause_ok := false
			for clause in strings.split(body, ",", context.temp_allocator) {
				all_match := true
				for token in strings.fields(clause, context.temp_allocator) {
					if !tag_matches_freestanding(token) {
						all_match = false
						break
					}
				}
				if all_match {
					clause_ok = true
					break
				}
			}
			if !clause_ok {
				return false
			}
			continue
		}
		if strings.has_prefix(trimmed, "#+") {
			continue
		}
		break
	}
	return true
}

// formula_import_folder_resolve maps an Odin import path from `file_path` to a
// repository source folder under `src/`, skipping compiler libraries (`base:`,
// `core:`, `vendor:`).
@(private = "file")
formula_import_folder_resolve :: proc(file_path, import_path: string) -> (folder: string, ok: bool) {
	if strings.has_prefix(import_path, "base:") || strings.has_prefix(import_path, "core:") || strings.has_prefix(import_path, "vendor:") {
		return "", false
	}
	switch {
	case strings.has_prefix(import_path, foundation.SOURCE_LIBRARY_IMPORT_START):
		return foundation.join(foundation.SOURCE_FOLDER_PUBLIC, "/", strings.trim_prefix(import_path, foundation.SOURCE_LIBRARY_IMPORT_START)), true
	case strings.has_prefix(import_path, foundation.DRIVER_IMPORT_START):
		return foundation.join(foundation.SOURCE_FOLDER_DRIVER, "/", strings.trim_prefix(import_path, foundation.DRIVER_IMPORT_START)), true
	case strings.has_prefix(import_path, foundation.INTERNAL_IMPORT_START):
		return foundation.join(foundation.SOURCE_FOLDER_INTERNAL, "/", strings.trim_prefix(import_path, foundation.INTERNAL_IMPORT_START)), true
	case strings.has_prefix(import_path, foundation.LEX_IMPORT_START):
		return foundation.join(foundation.SOURCE_FOLDER_LEX, "/", strings.trim_prefix(import_path, foundation.LEX_IMPORT_START)), true
	case strings.has_prefix(import_path, foundation.KERNEL_IMPORT_START):
		return foundation.join(foundation.SOURCE_FOLDER_KERNEL, "/", strings.trim_prefix(import_path, foundation.KERNEL_IMPORT_START)), true
	}
	if landing, relative := library_relative_import_landing(file_path, import_path); relative {
		return landing, true
	}
	return "", false
}

// formula_folder_to_import_path maps a repository folder under `src/library/`
// or `src/modulus/` to its Formula collection import path.
@(private = "file")
formula_folder_to_import_path :: proc(folder: string) -> (import_path: string, ok: bool) {
	clean := strings.trim_right(folder, "/")
	switch {
	case strings.has_prefix(clean, foundation.SOURCE_FOLDER_PUBLIC + "/"):
		return foundation.join(foundation.SOURCE_LIBRARY_IMPORT_START, strings.trim_prefix(clean, foundation.SOURCE_FOLDER_PUBLIC + "/")), true
	case strings.has_prefix(clean, foundation.SOURCE_FOLDER_DRIVER + "/"):
		return foundation.join(foundation.DRIVER_IMPORT_START, strings.trim_prefix(clean, foundation.SOURCE_FOLDER_DRIVER + "/")), true
	case strings.has_prefix(clean, foundation.SOURCE_FOLDER_INTERNAL + "/"):
		return foundation.join(foundation.INTERNAL_IMPORT_START, strings.trim_prefix(clean, foundation.SOURCE_FOLDER_INTERNAL + "/")), true
	case strings.has_prefix(clean, foundation.SOURCE_FOLDER_LEX + "/"):
		return foundation.join(foundation.LEX_IMPORT_START, strings.trim_prefix(clean, foundation.SOURCE_FOLDER_LEX + "/")), true
	case strings.has_prefix(clean, foundation.SOURCE_FOLDER_KERNEL + "/"):
		return foundation.join(foundation.KERNEL_IMPORT_START, strings.trim_prefix(clean, foundation.SOURCE_FOLDER_KERNEL + "/")), true
	}
	return "", false
}

// formula_module_sources_collect walks `root_folder` and all transitively
// imported freestanding Modus packages in pure Odin (zero Odin compiler
// invocation), returning `Fact_Source` entries for fact, record-stream, and
// floor analysis.
formula_module_sources_collect :: proc(root_folder: string) -> (sources: []Fact_Source, ok: bool) {
	visited := make(map[string]bool, context.temp_allocator)
	queue := make([dynamic]string, context.temp_allocator)
	result := make([dynamic]Fact_Source, context.temp_allocator)
	state: Describe_State

	start := strings.trim_right(root_folder, "/")
	visited[start] = true
	append(&queue, start)

	for cursor := 0; cursor < len(queue); cursor += 1 {
		folder := queue[cursor]
		if !os.is_dir(folder) {
			continue
		}
		use_native_fm := formula_folder_has_native_sources(folder)
		files, files_ok := foundation.files_with_suffix(folder, use_native_fm ? ".fm" : ".odin")
		if !files_ok {
			return nil, false
		}
		for path in files {
			if strings.has_suffix(path, "_test.odin") ||
				strings.has_suffix(path, "_test.fm") ||
				strings.has_suffix(path, "_linux.odin") ||
				strings.has_suffix(path, "_linux.fm") ||
				strings.has_suffix(path, "_windows.odin") ||
				strings.has_suffix(path, "_windows.fm") ||
				strings.has_suffix(path, "_darwin.odin") ||
				strings.has_suffix(path, "_darwin.fm") ||
				strings.has_suffix(path, "_unix.odin") ||
				strings.has_suffix(path, "_unix.fm") ||
				strings.has_suffix(path, "_wasm64p32.odin") ||
				strings.has_suffix(path, "_wasm64p32.fm") {
				continue
			}
			bytes := foundation.read_file(path) or_return
			text := string(bytes)
			if !formula_source_is_freestanding(text) {
				continue
			}
			append(&result, Fact_Source{path = path, source = text})
			parsed := parse_source(path, text, &state) or_return
			for imp in parsed.imports {
				raw := strings.trim(imp.fullpath, "\"")
				next_folder, resolved := formula_import_folder_resolve(path, raw)
				if !resolved || next_folder == "" {
					continue
				}
				next_folder = strings.trim_right(next_folder, "/")
				if next_folder not_in visited && os.is_dir(next_folder) {
					visited[next_folder] = true
					append(&queue, next_folder)
				}
			}
		}
	}
	return result[:], true
}

// formula_floor_import_costs computes transitive import `Module_Cost` entries,
// preferring `import_overrides` when available so in-memory Formula builds
// price against the Formula-built dependency bytes.
@(private = "file")
formula_floor_import_costs :: proc(desc: foundation.Module_Description, import_overrides: map[string][]u8) -> (costs: []Module_Cost, ok: bool) {
	names := make([dynamic]string, context.temp_allocator)
	append(&names, ..desc.imports)
	for walked := 0; walked < len(names); walked += 1 {
		for item in foundation.module_descriptions() {
			if item.name != names[walked] {
				continue
			}
			for inner in item.imports {
				if inner != desc.name && !slice.contains(names[:], inner) {
					append(&names, inner)
				}
			}
		}
	}
	list := make([]Module_Cost, len(names), context.temp_allocator)
	for name, index in names {
		file: []u8
		if import_overrides != nil {
			if override_bytes, exists := import_overrides[name]; exists {
				file = override_bytes
			}
		}
		if len(file) == 0 {
			file = foundation.read_file(foundation.module_import_path(name)) or_return
		}
		cost, cost_ok := module_cost_of_file(file)
		if !cost_ok {
			fmt.eprintfln("modustool: Formula module %s: cannot read floor cost of import %s", desc.name, name)
			return nil, false
		}
		list[index] = cost
	}
	return list, true
}

// formula_floor_children_of reads each declared child module's Floor table,
// preferring `import_overrides` when present.
@(private = "file")
formula_floor_children_of :: proc(desc: foundation.Module_Description, import_overrides: map[string][]u8) -> (floors: []module.Floor, ok: bool) {
	list := make([]module.Floor, len(desc.children), context.temp_allocator)
	for name, index in desc.children {
		file: []u8
		if import_overrides != nil {
			if override_bytes, exists := import_overrides[name]; exists {
				file = override_bytes
			}
		}
		if len(file) == 0 {
			file = foundation.read_file(foundation.module_import_path(name)) or_return
		}
		floor, found := module.floor_read(file)
		if module.validate(file) != .None || !found {
			fmt.eprintfln("modustool: Formula module %s: child %s has no valid Floor table", desc.name, name)
			return nil, false
		}
		list[index] = floor
	}
	return list, true
}

// formula_attr_link_name reads a string literal from `@(link_name = "...")` on
// a declaration's attribute list, returning "" when absent.
@(private = "file")
formula_attr_link_name :: proc(attrs: []^ast.Attribute) -> string {
	for attr in attrs {
		for elem in attr.elems {
			fv, is_fv := elem.derived.(^ast.Field_Value)
			if !is_fv {
				continue
			}
			field, is_ident := fv.field.derived.(^ast.Ident)
			if !is_ident || field.name != "link_name" {
				continue
			}
			lit, is_lit := fv.value.derived.(^ast.Basic_Lit)
			if !is_lit || len(lit.tok.text) < 2 {
				continue
			}
			return strings.trim(lit.tok.text, "\"")
		}
	}
	return ""
}

// formula_symbol_maps_collect maps:
//   - `export_symbols[link_name] = source_ident` for exported procedures in `root_folder`, and
//   - `foreign_symbols[link_name] = [source_idents...]` for `foreign _` declarations across `sources`
// because Formula's `compiler.procedure_place` looks up source procedure identifiers
// rather than `@(link_name = ...)` aliases.
@(private = "file")
formula_symbol_maps_collect :: proc(
	root_folder: string,
	sources: []Fact_Source,
	allocator := context.temp_allocator,
) -> (
	export_symbols: map[string]string,
	foreign_symbols: map[string][dynamic]string,
	ok: bool,
) {
	export_symbols = make(map[string]string, allocator)
	foreign_symbols = make(map[string][dynamic]string, allocator)
	root_clean := strings.trim_right(root_folder, "/")
	state: Describe_State

	collect_foreign_block :: proc(stmt: ^ast.Stmt, foreign_symbols: ^map[string][dynamic]string, allocator: mem.Allocator) {
		if stmt == nil {
			return
		}
		#partial switch s in stmt.derived {
		case ^ast.Block_Stmt:
			for inner in s.stmts {
				collect_foreign_block(inner, foreign_symbols, allocator)
			}
		case ^ast.When_Stmt:
			collect_foreign_block(s.body, foreign_symbols, allocator)
			collect_foreign_block(s.else_stmt, foreign_symbols, allocator)
		case ^ast.Foreign_Block_Decl:
			collect_foreign_block(s.body, foreign_symbols, allocator)
		case ^ast.Value_Decl:
			link := formula_attr_link_name(s.attributes[:])
			if link == "" {
				return
			}
			for name_expr in s.names {
				ident, is_ident := name_expr.derived.(^ast.Ident)
				if !is_ident || ident.name == "" || ident.name == link {
					continue
				}
				if link not_in foreign_symbols {
					foreign_symbols[strings.clone(link, allocator)] = make([dynamic]string, allocator)
				}
				list := &foreign_symbols[link]
				if !slice.contains(list[:], ident.name) {
					append(list, strings.clone(ident.name, allocator))
				}
			}
		}
	}

	for src in sources {
		file := parse_source(src.path, src.source, &state) or_return
		in_root := strings.trim_right(filepath.dir(src.path), "/") == root_clean
		for decl in file.decls {
			collect_foreign_block(decl, &foreign_symbols, allocator)
			if !in_root {
				continue
			}
			vd, is_vd := decl.derived.(^ast.Value_Decl)
			if !is_vd || vd.is_mutable || len(vd.names) != 1 || len(vd.values) != 1 {
				continue
			}
			if _, is_proc := vd.values[0].derived.(^ast.Proc_Lit); !is_proc {
				continue
			}
			ident, is_ident := vd.names[0].derived.(^ast.Ident)
			if !is_ident {
				continue
			}
			if link := formula_attr_link_name(vd.attributes[:]); link != "" && link != ident.name {
				export_symbols[strings.clone(link, allocator)] = strings.clone(ident.name, allocator)
			}
		}
	}
	return export_symbols, foreign_symbols, true
}

// formula_import_bindings_collect gathers all export names of `imports` that
// the module can bind as `foreign _` procedures. At compile time inside Formula,
// only symbols present in `compiler.procedure_place(w, symbol)` get import slots.
formula_import_bindings_collect :: proc(
	imports: []Import_File,
	foreign_symbols: map[string][dynamic]string = nil,
	allocator := context.temp_allocator,
) -> []Formula_Import_Binding {
	bindings := make([dynamic]Formula_Import_Binding, allocator)
	for item, index in imports {
		for export_index in 1 ..< module.count(item.file, .Exports) {
			export_name := module_export_name(item.file, export_index)
			if export_name == "" || export_name == ENTRY_NAME {
				continue
			}
			lookups := make([dynamic]string, allocator)
			append(&lookups, strings.clone(export_name, allocator))
			if foreign_symbols != nil {
				if aliases, has_aliases := foreign_symbols[export_name]; has_aliases {
					for alias in aliases {
						if !slice.contains(lookups[:], alias) {
							append(&lookups, strings.clone(alias, allocator))
						}
					}
				}
			}
			append(&bindings, Formula_Import_Binding{
				symbol       = strings.clone(export_name, allocator),
				lookup_names = lookups[:],
				import_index = u32(index + 1),
				export_index = export_index,
			})
		}
	}
	return bindings[:]
}

// formula_fact_code_add_source builds the optional `compiler.code_add` snippet
// that extracts exact Formula `typeid_of(T)` keys for every fact type used by
// this module.
@(private = "file")
formula_fact_code_add_source :: proc(desc: foundation.Module_Description, source_desc: Source_Description) -> string {
	if len(source_desc.facts) == 0 {
		return ""
	}
	root_dir := strings.trim_right(desc.source, "/")
	cb := strings.builder_make(context.temp_allocator)
	ext_pkgs := make([dynamic]string, context.temp_allocator)
	ext_aliases := make(map[string]string, context.temp_allocator)
	fact_exprs := make([dynamic]string, 0, len(source_desc.facts), context.temp_allocator)
	for fact in source_desc.facts {
		fact_dir := strings.trim_right(filepath.dir(fact.file), "/")
		if fact_dir == root_dir || fact_dir == "" {
			append(&fact_exprs, fmt.tprintf("typeid_of(%s)", fact.type_name))
		} else if imp_path, imp_ok := formula_folder_to_import_path(fact_dir); imp_ok {
			alias, exists := ext_aliases[imp_path]
			if !exists {
				alias = fmt.tprintf("__fm_fact_pkg_%d", len(ext_pkgs))
				ext_aliases[imp_path] = alias
				append(&ext_pkgs, imp_path)
			}
			append(&fact_exprs, fmt.tprintf("typeid_of(%s.%s)", alias, fact.type_name))
		} else {
			append(&fact_exprs, fmt.tprintf("typeid_of(%s)", fact.type_name))
		}
	}
	for imp_path in ext_pkgs {
		fmt.sbprintf(&cb, "import %s \"%s\"\n", ext_aliases[imp_path], imp_path)
	}
	fmt.sbprintf(&cb, "__fm_fact_keys: [%d]typeid = {{", len(fact_exprs))
	for expr, idx in fact_exprs {
		if idx > 0 {
			strings.write_string(&cb, ", ")
		}
		strings.write_string(&cb, expr)
	}
	strings.write_string(&cb, "}\n")
	return strings.to_string(cb)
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
	wiring_derived := false,
	export_symbols: map[string]string = nil,
	allocator := context.temp_allocator,
) -> (source: string, ok: bool) {
	rel_source := formula_module_translated_source(desc) or_return
	target_path := rel_source
	fact_code_add := formula_fact_code_add_source(desc, source_desc)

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
	strings.write_string(&b, FORMULA_RUNTIME_BINDINGS_FM)
	strings.write_string(&b, "\n")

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
`)
	if fact_code_add != "" {
		strings.write_string(&b, "\tassert(compiler.code_add(w, ")
		formula_string_literal_write(&b, fact_code_add)
		strings.write_string(&b, "))\n")
	}
	strings.write_string(&b, "\tassert(compiler.workspace_compile(w, ")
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

	cursor := module_image.pages_round(u64(len(image_bytes)))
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
			max_slots := 0
			for bind in bindings {
				max_slots += max(len(bind.lookup_names), 1)
			}
			fmt.sbprintf(&b, "\tslots_buffer: [%d]module.Import_Slot\n", max_slots)
			strings.write_string(&b, "\tslots_count := 0\n")
			strings.write_string(&b, "\tslots_base := cursor\n")
			for bind in bindings {
				names := bind.lookup_names
				fallback := [1]string{bind.symbol}
				if len(names) == 0 {
					names = fallback[:]
				}
				for lookup_name in names {
					strings.write_string(&b, "\t{\n")
					strings.write_string(&b, "\t\tstub := compiler.procedure_place(w, ")
					formula_string_literal_write(&b, lookup_name)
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
			}
			strings.write_string(&b, "\timport_slots := slots_buffer[:slots_count]\n")
			strings.write_string(&b, "\tif slots_count > 0 { cursor += module_image.pages_round(u64(slots_count) * 8) }\n")
		} else {
			strings.write_string(&b, "\tslots_count := 0\n")
			strings.write_string(&b, "\tslots_base := cursor\n")
			strings.write_string(&b, "\timport_slots: []module.Import_Slot\n")
		}
	}

	// Bind referenced runtime/system assembly procedures (`enter.asm`, `memory.asm`)
	// into an optional `.bound` executable segment using 5-byte `jmp rel32`.
	strings.write_string(&b, `
	rt_sys_enter := RT_SYSTEM_ENTER
	rt_thread_rec := RT_THREAD_RECORD
	rt_pw8 := RT_PORT_WRITE_8
	rt_pr8 := RT_PORT_READ_8
	rt_pw32 := RT_PORT_WRITE_32
	rt_pr32 := RT_PORT_READ_32
	rt_exp_call := RT_EXPORT_CALL
	rt_erase_sec := RT_ERASE_SECRET_BYTES
	rt_erase_stk := RT_ERASE_STACK
	rt_copy_no := RT_COPY_NO_OVERLAP
	rt_copy_ov := RT_COPY_OVERLAP
	rt_fill := RT_FILL_BYTES
	rt_bindings := [12]Runtime_Binding{
		{name = "system_enter", code = rt_sys_enter[:]},
		{name = "thread_record", code = rt_thread_rec[:]},
		{name = "port_write_8", code = rt_pw8[:]},
		{name = "port_read_8", code = rt_pr8[:]},
		{name = "port_write_32", code = rt_pw32[:]},
		{name = "port_read_32", code = rt_pr32[:]},
		{name = "export_call", code = rt_exp_call[:]},
		{name = "erase_secret_bytes", code = rt_erase_sec[:]},
		{name = "erase_stack_below_the_caller", code = rt_erase_stk[:]},
		{name = "copy_bytes_without_overlap", code = rt_copy_no[:]},
		{name = "copy_bytes_with_overlap", code = rt_copy_ov[:]},
		{name = "fill_bytes_with_value", code = rt_fill[:]},
	}
	bound_base := cursor
	bound_size := 0
	for rb in rt_bindings {
		if compiler.procedure_place(w, rb.name) >= 0 {
			bound_size = align_up_16(bound_size) + len(rb.code)
		}
	}
	bound_bytes: []u8
	if bound_size > 0 {
		bound_bytes = compiler.bytes_new(bound_size)
		bound_at := 0
		for rb in rt_bindings {
			place := compiler.procedure_place(w, rb.name)
			if place >= 0 {
				assert(place + 5 <= rodata)
				bound_at = align_up_16(bound_at)
				copy(bound_bytes[bound_at:bound_at + len(rb.code)], rb.code)
				disp := i64(bound_base + u64(bound_at)) - i64(place + 5)
				assert(disp >= -2147483648 && disp <= 2147483647)
				rel := u32(i32(disp))
				image_bytes[place + 0] = 0xE9
				image_bytes[place + 1] = u8(rel)
				image_bytes[place + 2] = u8(rel >> 8)
				image_bytes[place + 3] = u8(rel >> 16)
				image_bytes[place + 4] = u8(rel >> 24)
				bound_at += len(rb.code)
			}
		}
		cursor += module_image.pages_round(u64(bound_size))
	}

	segments: [5]writer.Segment_Part
	seg_count := 0
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, 0, rodata, {.Read, .Execute})
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, rodata, data, {.Read, .Write, .Read_Only_After_Load})
	seg_count = module_image.segment_add(segments[:], seg_count, image_bytes, data, len(image_bytes), {.Read, .Write})
`)
	if len(imports) > 0 {
		strings.write_string(&b, `	if slots_count > 0 {
		segments[seg_count] = writer.Segment_Part{
			memory_offset = slots_base,
			memory_size = module_image.pages_round(u64(slots_count) * 8),
			flags = {.Read, .Write, .Read_Only_After_Load},
		}
		seg_count += 1
	}
`)
	}
	strings.write_string(&b, `	if bound_size > 0 {
		segments[seg_count] = writer.Segment_Part{
			memory_offset = bound_base,
			memory_size = module_image.pages_round(u64(bound_size)),
			flags = {.Read, .Execute},
			data = bound_bytes,
		}
		seg_count += 1
	}

`)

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

	// Own-hash place and log facts (using exact Formula `typeid_of` keys extracted via `code_add`).
	strings.write_string(&b, "\town_hash_pos := compiler.global_place(w, \"own_hash\")\n")
	if len(source_desc.facts) > 0 {
		fmt.sbprintf(&b, "\tfacts_buf := [%d]writer.Fact_Part{{\n", len(source_desc.facts))
		for fact in source_desc.facts {
			fmt.sbprintf(&b, "\t\t{{record_index = %d, template = ", fact.record_index)
			formula_string_literal_write(&b, fact.template)
			strings.write_string(&b, ", package_name = ")
			formula_string_literal_write(&b, fact.package_name)
			strings.write_string(&b, "},\n")
		}
		strings.write_string(&b, "\t}\n")
		strings.write_string(&b, "\tfacts_slice: []writer.Fact_Part\n")
		strings.write_string(&b, "\tkeys_pos := compiler.global_place(w, \"__fm_fact_keys\")\n")
		strings.write_string(&b, "\tif own_hash_pos >= 0 {\n")
		strings.write_string(&b, "\t\tassert(keys_pos >= 0)\n")
		fmt.sbprintf(&b, "\t\tfor f_idx in 0 ..< %d {{\n", len(source_desc.facts))
		strings.write_string(&b, "\t\t\tfacts_buf[f_idx].key = formula_fact_key_mix(read_u64_le(raw_image, keys_pos + f_idx * 8))\n")
		strings.write_string(&b, "\t\t\tassert(facts_buf[f_idx].key != 0)\n")
		strings.write_string(&b, "\t\t}\n")
		strings.write_string(&b, "\t\tsort_facts(facts_buf[:])\n")
		strings.write_string(&b, "\t\tfacts_slice = facts_buf[:]\n")
		strings.write_string(&b, "\t}\n")
		// Zero out the compile-time-only key table in `image_bytes` so
		// `module_file_writer` strips trailing BSS zeros behind it.
		strings.write_string(&b, "\tif keys_pos >= 0 {\n")
		fmt.sbprintf(&b, "\t\tfor k_byte in 0 ..< %d {{ image_bytes[keys_pos + k_byte] = 0 }}\n", len(source_desc.facts) * 8)
		strings.write_string(&b, "\t}\n\n")
	}

	// Record outputs and record inputs (resolving variable offsets via `compiler.global_place`).
	if len(source_desc.record_outputs) > 0 {
		for item, idx in source_desc.record_outputs {
			fmt.sbprintf(&b, "\trec_out_%d_pos := compiler.global_place(w, ", idx)
			formula_string_literal_write(&b, item.name)
			strings.write_string(&b, ")\n")
		}
		fmt.sbprintf(&b, "\trecord_outputs := [%d]writer.Record_Output_Part{{\n", len(source_desc.record_outputs))
		for item, idx in source_desc.record_outputs {
			strings.write_string(&b, "\t\t{name = ")
			formula_string_literal_write(&b, item.name)
			strings.write_string(&b, ", about = ")
			formula_string_literal_write(&b, item.about)
			strings.write_string(&b, ", text = ")
			formula_string_literal_write(&b, item.text)
			fmt.sbprintf(
				&b,
				", record_index = %d, pairing = module.Record_Output_Pairing(%d), place = rec_out_%d_pos >= 0 ? u64(rec_out_%d_pos) : 0},\n",
				item.record_index,
				u8(item.pairing),
				idx,
				idx,
			)
		}
		strings.write_string(&b, "\t}\n\n")
	}
	if len(source_desc.record_inputs) > 0 {
		for item, idx in source_desc.record_inputs {
			fmt.sbprintf(&b, "\trec_in_%d_pos := compiler.global_place(w, ", idx)
			formula_string_literal_write(&b, item.name)
			strings.write_string(&b, ")\n")
		}
		fmt.sbprintf(&b, "\trecord_inputs := [%d]writer.Record_Input_Part{{\n", len(source_desc.record_inputs))
		for item, idx in source_desc.record_inputs {
			strings.write_string(&b, "\t\t{name = ")
			formula_string_literal_write(&b, item.name)
			strings.write_string(&b, ", about = ")
			formula_string_literal_write(&b, item.about)
			strings.write_string(&b, ", text = ")
			formula_string_literal_write(&b, item.text)
			fmt.sbprintf(
				&b,
				", record_index = %d, terms_index = %d, wirings = module.Wiring_Count(%d), place = rec_in_%d_pos >= 0 ? u64(rec_in_%d_pos) : 0},\n",
				item.record_index,
				item.terms_index,
				u8(item.wirings),
				idx,
				idx,
			)
		}
		strings.write_string(&b, "\t}\n\n")
	}

	// Exports (resolving every code_offset directly from Formula's compiled workspace).
	for exp, exp_idx in source_desc.exports {
		lookup_name := exp.name
		if export_symbols != nil {
			if mapped, has_mapped := export_symbols[exp.name]; has_mapped {
				lookup_name = mapped
			}
		}
		fmt.sbprintf(&b, "\texp_%d_place := compiler.procedure_place(w, ", exp_idx)
		formula_string_literal_write(&b, lookup_name)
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

	// Floor calculation (matches `floor_count` down to the exact page, including
	// screen_pictures and derived wiring pages).
	if has_floor {
		base_without_wiring := base_floor.pages - base_floor.wiring_pages
		fmt.sbprintf(&b,
`	total_mem_end := segments[seg_count - 1].memory_offset + segments[seg_count - 1].memory_size
	own_pages := total_mem_end / module.PAGE_SIZE
	seg_lists: u64 = 0
	for s_idx in 0 ..< seg_count {{
		seg_lists += op.memory_list_pages(segments[s_idx].memory_size / module.PAGE_SIZE)
	}}
	whole_list := op.memory_list_pages(own_pages)
	own_load := (whole_list > seg_lists ? whole_list : seg_lists) + op.mapping_table_pages_most(own_pages)
	pages_without_wiring := u64(%d) + own_pages + own_load
	wiring_pages := u64(%d)
	if wiring_pages == 0 && %v {{
		wiring_pages = pages_without_wiring
	}}
	computed_floor := module.Floor{{
		pages = pages_without_wiring + wiring_pages,
		processes = %d,
		threads = %d,
		screen_pictures = %d,
		wiring_pages = wiring_pages,
	}}

`,
			base_without_wiring,
			base_floor.wiring_pages,
			wiring_derived,
			base_floor.processes,
			base_floor.threads,
			base_floor.screen_pictures,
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
	if len(source_desc.facts) > 0 {
		strings.write_string(&b, "\t\tfacts = facts_slice,\n")
	}
	strings.write_string(&b, "\t\thas_own_hash_place = own_hash_pos >= 0,\n")
	strings.write_string(&b, "\t\town_hash_place = own_hash_pos >= 0 ? u64(own_hash_pos) : 0,\n")
	if len(source_desc.record_outputs) > 0 {
		strings.write_string(&b, "\t\trecord_outputs = record_outputs[:],\n")
	}
	if len(source_desc.record_inputs) > 0 {
		strings.write_string(&b, "\t\trecord_inputs = record_inputs[:],\n")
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

// formula_facts_filter_shadowed keeps every fact declared in `root_folder` and
// drops support-package facts whose record name collides with an own-module
// fact having a different layout (for example `compositor` declares its own
// `Surface_Not_Mapped` and never calls client-side `display.Surface_Not_Mapped`).
@(private)
formula_facts_filter_shadowed :: proc(root_folder: string, facts: []Fact_Description, allocator := context.temp_allocator) -> []Fact_Description {
	root_clean := strings.trim_right(root_folder, "/")
	own_records := make(map[string]Record_Description, context.temp_allocator)
	for fact in facts {
		if strings.trim_right(filepath.dir(fact.file), "/") == root_clean {
			own_records[fact.record.name] = fact.record
		}
	}
	if len(own_records) == 0 {
		return facts
	}
	kept := make([dynamic]Fact_Description, 0, len(facts), allocator)
	for fact in facts {
		if strings.trim_right(filepath.dir(fact.file), "/") == root_clean {
			append(&kept, fact)
			continue
		}
		if own, shadowed := own_records[fact.record.name]; shadowed && !record_descriptions_equal(own, fact.record) {
			continue
		}
		append(&kept, fact)
	}
	return kept[:]
}

// One global data symbol to append to an ELF64 `ET_REL` object emitted by
// `formula:elf` so `convert` locates `modus_own_hash` and record stream places.
@(private = "file")
Formula_Elf_Data_Symbol :: struct {
	name:   string,
	offset: u64,
	size:   u64,
}

// formula_elf_object_prepare_for_shared_link adapts an `ET_REL` ELF64 object
// emitted by `formula:elf` for `ld.lld -shared -z relro`:
//   1. When `.rela.rodata` is present, renames `.rodata` to `.data.rel.ro` with
//      `SHF_WRITE` so `ld.lld -shared -z relro` emits `R_X86_64_RELATIVE`
//      rebases inside `PT_GNU_RELRO` instead of rejecting `R_X86_64_64` in a
//      read-only section.
//   2. Renames `SHN_UNDEF` foreign symbols whose Odin source identifier differs
//      from their `@(link_name = "...")` alias (e.g. `module_process_fonts_open`
//      -> `process_fonts_open`) so `ld.lld` and `convert` bind Modus import slots.
//   3. Appends `STB_GLOBAL STT_OBJECT` data symbols (`modus_own_hash`, record
//      stream globals) to `.symtab` / `.strtab` without shifting any existing
//      section or symbol index.
@(private = "file")
formula_elf_object_prepare_for_shared_link :: proc(
	object_bytes: []u8,
	extras: []Formula_Elf_Data_Symbol,
	undef_renames: map[string]string = nil,
	allocator := context.temp_allocator,
) -> (patched: []u8, ok: bool) {
	if len(object_bytes) < size_of(Elf_Header) {
		return nil, false
	}
	header: Elf_Header
	mem.copy(&header, raw_data(object_bytes), size_of(header))
	if header.magic != ELF_MAGIC || header.type != ELF_TYPE_RELOCATABLE || header.section_header_size != size_of(Elf_Section_Header) {
		return nil, false
	}
	sh_count := int(header.section_header_count)
	sh_off := int(header.section_header_offset)
	if sh_count == 0 || sh_off + sh_count * size_of(Elf_Section_Header) > len(object_bytes) {
		return nil, false
	}
	sections := make([]Elf_Section_Header, sh_count, context.temp_allocator)
	mem.copy(raw_data(sections), raw_data(object_bytes[sh_off:]), sh_count * size_of(Elf_Section_Header))

	if int(header.section_name_section_index) >= sh_count {
		return nil, false
	}
	shstr_shndx := int(header.section_name_section_index)
	shstr_sec := sections[shstr_shndx]
	if int(shstr_sec.offset + shstr_sec.size) > len(object_bytes) {
		return nil, false
	}
	shstrtab := object_bytes[shstr_sec.offset:shstr_sec.offset + shstr_sec.size]

	rodata_shndx := -1
	has_rela_rodata := false
	data_shndx := -1
	symtab_shndx := -1
	strtab_shndx := -1
	for sec, idx in sections {
		name := text_until_zero(shstrtab, u64(sec.name))
		switch name {
		case ".rodata":
			rodata_shndx = idx
		case ".rela.rodata":
			has_rela_rodata = sec.size > 0
		case ".data":
			data_shndx = idx
		case ".symtab":
			symtab_shndx = idx
		case ".strtab":
			strtab_shndx = idx
		}
	}
	if len(extras) > 0 && (data_shndx < 0 || symtab_shndx < 0 || strtab_shndx < 0) {
		return nil, false
	}
	needs_sym_patch := len(extras) > 0 || (len(undef_renames) > 0 && symtab_shndx >= 0 && strtab_shndx >= 0)
	if !needs_sym_patch && !(rodata_shndx >= 0 && has_rela_rodata) {
		return slice.clone(object_bytes, allocator), true
	}

	out := make([dynamic]u8, 0, len(object_bytes) + 4096 + len(extras) * 64 + sh_count * size_of(Elf_Section_Header), allocator)
	append(&out, ..object_bytes)

	// Rename relocated `.rodata` to `.data.rel.ro` with `SHF_WRITE` for `-shared -z relro`.
	if rodata_shndx >= 0 && has_rela_rodata {
		new_shstr_off := len(out)
		append(&out, ..shstrtab)
		relro_name_off := u32(len(out) - new_shstr_off)
		relro_name := ".data.rel.ro"
		append(&out, ..transmute([]u8)relro_name)
		append(&out, 0)
		sections[shstr_shndx].offset = u64(new_shstr_off)
		sections[shstr_shndx].size = u64(len(out) - new_shstr_off)
		sections[rodata_shndx].name = relro_name_off
		sections[rodata_shndx].flags |= ELF_SECTION_FLAG_WRITE
	}

	if needs_sym_patch {
		sym_sec := sections[symtab_shndx]
		str_sec := sections[strtab_shndx]
		if int(sym_sec.offset + sym_sec.size) > len(object_bytes) || int(str_sec.offset + str_sec.size) > len(object_bytes) {
			return nil, false
		}
		old_strtab := object_bytes[str_sec.offset:str_sec.offset + str_sec.size]
		old_symtab := object_bytes[sym_sec.offset:sym_sec.offset + sym_sec.size]

		// Append extended `.strtab`.
		new_strtab_off := len(out)
		append(&out, ..old_strtab)
		extra_name_offsets := make([]u32, len(extras), context.temp_allocator)
		for extra, i in extras {
			extra_name_offsets[i] = u32(len(out) - new_strtab_off)
			append(&out, ..transmute([]u8)extra.name)
			append(&out, 0)
		}

		// Copy existing `.symtab`, rewriting any `SHN_UNDEF` symbol whose Odin
		// source name has a `@(link_name)` alias in `undef_renames`.
		existing_sym_count := len(old_symtab) / size_of(Elf_Symbol)
		rewritten_syms := make([]Elf_Symbol, existing_sym_count, context.temp_allocator)
		if existing_sym_count > 0 {
			mem.copy(raw_data(rewritten_syms), raw_data(old_symtab), existing_sym_count * size_of(Elf_Symbol))
		}
		if len(undef_renames) > 0 {
			for &sym in rewritten_syms {
				if sym.section_index != ELF_SECTION_INDEX_UNDEFINED || u64(sym.name) >= u64(len(old_strtab)) {
					continue
				}
				orig_name := text_until_zero(old_strtab, u64(sym.name))
				if target_name, renamed := undef_renames[orig_name]; renamed {
					sym.name = u32(len(out) - new_strtab_off)
					append(&out, ..transmute([]u8)target_name)
					append(&out, 0)
				}
			}
		}
		new_strtab_size := len(out) - new_strtab_off

		// Align to 8 bytes and append extended `.symtab`.
		for len(out) % 8 != 0 {
			append(&out, 0)
		}
		new_symtab_off := len(out)
		if existing_sym_count > 0 {
			symtab_bytes := ([^]u8)(raw_data(rewritten_syms))[:existing_sym_count * size_of(Elf_Symbol)]
			append(&out, ..symtab_bytes)
		}
		for extra, i in extras {
			sym := Elf_Symbol{
				name          = extra_name_offsets[i],
				info          = u8((ELF_SYMBOL_BINDING_GLOBAL << 4) | ELF_SYMBOL_OBJECT),
				other         = 0,
				section_index = u16(data_shndx),
				value         = extra.offset,
				size          = extra.size,
			}
			sym_bytes := transmute([size_of(Elf_Symbol)]u8)sym
			append(&out, ..sym_bytes[:])
		}
		new_symtab_size := len(out) - new_symtab_off

		sections[symtab_shndx].offset = u64(new_symtab_off)
		sections[symtab_shndx].size = u64(new_symtab_size)
		sections[strtab_shndx].offset = u64(new_strtab_off)
		sections[strtab_shndx].size = u64(new_strtab_size)
	}

	for len(out) % 8 != 0 {
		append(&out, 0)
	}
	new_sh_off := len(out)
	sh_bytes := ([^]u8)(raw_data(sections))[:sh_count * size_of(Elf_Section_Header)]
	append(&out, ..sh_bytes)

	header.section_header_offset = u64(new_sh_off)
	mem.copy(raw_data(out[:]), &header, size_of(header))
	return out[:], true
}

// formula_module_object_build_source generates a Formula `#run` program that
// compiles `desc` to an `ET_REL` ELF64 object via `formula:elf` (`write_object`)
// and writes `<name>.meta.txt` and `<name>.procs.txt` so `module_objects_link`
// and `convert` can link Formula code with C outside sources or `.asm` files.
@(private)
formula_module_object_build_source :: proc(
	desc: foundation.Module_Description,
	source_desc: Source_Description,
	allocator := context.temp_allocator,
) -> (source: string, ok: bool) {
	rel_source := formula_module_translated_source(desc) or_return
	fact_code_add := formula_fact_code_add_source(desc, source_desc)

	b := strings.builder_make(allocator)
	strings.write_string(&b, "module build\n\n")
	strings.write_string(&b, "import \"base:compiler\"\n")
	strings.write_string(&b, "import \"formula:elf\"\n\n")
	strings.write_string(&b, "#run build()\n\n")
	strings.write_string(&b, `read_u64_le :: proc(buf: []u8, offset: int) -> u64 {
	return u64(buf[offset + 0]) |
		(u64(buf[offset + 1]) << 8) |
		(u64(buf[offset + 2]) << 16) |
		(u64(buf[offset + 3]) << 24) |
		(u64(buf[offset + 4]) << 32) |
		(u64(buf[offset + 5]) << 40) |
		(u64(buf[offset + 6]) << 48) |
		(u64(buf[offset + 7]) << 56)
}

formula_fact_key_mix :: proc(raw: u64) -> u64 {
	k := raw
	k = (k ~ (k >> 30)) * 0xbf58476d1ce4e5b9
	k = (k ~ (k >> 27)) * 0x94d049bb133111eb
	return k ~ (k >> 31)
}

buf_put :: proc(buf: []u8, pos: ^int, text: string) {
	for i in 0 ..< len(text) {
		if pos^ < len(buf) {
			buf[pos^] = text[i]
			pos^ += 1
		}
	}
}

buf_put_u64 :: proc(buf: []u8, pos: ^int, value: u64) {
	if value == 0 {
		buf_put(buf, pos, "0")
		return
	}
	n := value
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

build :: proc() {
	w := compiler.workspace_create()
`)
	if fact_code_add != "" {
		strings.write_string(&b, "\tassert(compiler.code_add(w, ")
		formula_string_literal_write(&b, fact_code_add)
		strings.write_string(&b, "))\n")
	}
	strings.write_string(&b, "\tassert(compiler.workspace_compile(w, ")
	formula_string_literal_write(&b, rel_source)
	strings.write_string(&b, "))\n\tassert(elf.write_object(w, ")
	formula_string_literal_write(&b, strings.concatenate({desc.name, ".o"}, context.temp_allocator))
	strings.write_string(&b, `))
	raw_image := compiler.output_image(w)
	data_start := compiler.output_data_start(w)

	meta_buf := compiler.bytes_new(max(4096, 65536))
	meta_pos := 0
	own_hash_pos := compiler.global_place(w, "own_hash")
	if own_hash_pos >= data_start {
		buf_put(meta_buf, &meta_pos, "own_hash ")
		buf_put_u64(meta_buf, &meta_pos, u64(own_hash_pos - data_start))
		buf_put(meta_buf, &meta_pos, "\n")
	}
`)
	if len(source_desc.facts) > 0 {
		strings.write_string(&b, "\tkeys_pos := compiler.global_place(w, \"__fm_fact_keys\")\n")
		strings.write_string(&b, "\tif own_hash_pos >= 0 && keys_pos >= 0 {\n")
		fmt.sbprintf(&b, "\t\tfor f_idx in 0 ..< %d {{\n", len(source_desc.facts))
		strings.write_string(&b, "\t\t\tkey := formula_fact_key_mix(read_u64_le(raw_image, keys_pos + f_idx * 8))\n")
		strings.write_string(&b, "\t\t\tassert(key != 0)\n")
		strings.write_string(&b, "\t\t\tbuf_put(meta_buf, &meta_pos, \"fact \")\n")
		strings.write_string(&b, "\t\t\tbuf_put_u64(meta_buf, &meta_pos, u64(f_idx))\n")
		strings.write_string(&b, "\t\t\tbuf_put(meta_buf, &meta_pos, \" \")\n")
		strings.write_string(&b, "\t\t\tbuf_put_u64(meta_buf, &meta_pos, key)\n")
		strings.write_string(&b, "\t\t\tbuf_put(meta_buf, &meta_pos, \"\\n\")\n")
		strings.write_string(&b, "\t\t}\n")
		strings.write_string(&b, "\t}\n")
	}
	for item, idx in source_desc.record_outputs {
		fmt.sbprintf(&b, "\trec_out_%d := compiler.global_place(w, ", idx)
		formula_string_literal_write(&b, item.name)
		strings.write_string(&b, ")\n")
		fmt.sbprintf(&b, "\tif rec_out_%d >= data_start {{\n", idx)
		strings.write_string(&b, "\t\tbuf_put(meta_buf, &meta_pos, \"rec_out ")
		strings.write_string(&b, item.package_name)
		strings.write_string(&b, ".")
		strings.write_string(&b, item.name)
		strings.write_string(&b, " \")\n")
		fmt.sbprintf(&b, "\t\tbuf_put_u64(meta_buf, &meta_pos, u64(rec_out_%d - data_start))\n", idx)
		strings.write_string(&b, "\t\tbuf_put(meta_buf, &meta_pos, \"\\n\")\n\t}\n")
	}
	for item, idx in source_desc.record_inputs {
		fmt.sbprintf(&b, "\trec_in_%d := compiler.global_place(w, ", idx)
		formula_string_literal_write(&b, item.name)
		strings.write_string(&b, ")\n")
		fmt.sbprintf(&b, "\tif rec_in_%d >= data_start {{\n", idx)
		strings.write_string(&b, "\t\tbuf_put(meta_buf, &meta_pos, \"rec_in ")
		strings.write_string(&b, item.package_name)
		strings.write_string(&b, ".")
		strings.write_string(&b, item.name)
		strings.write_string(&b, " \")\n")
		fmt.sbprintf(&b, "\t\tbuf_put_u64(meta_buf, &meta_pos, u64(rec_in_%d - data_start))\n", idx)
		strings.write_string(&b, "\t\tbuf_put(meta_buf, &meta_pos, \"\\n\")\n\t}\n")
	}
	strings.write_string(&b, "\tassert(compiler.output_write(")
	formula_string_literal_write(&b, strings.concatenate({desc.name, ".meta.txt"}, context.temp_allocator))
	strings.write_string(&b, `, meta_buf[:meta_pos], false))

	proc_count := compiler.procedure_count(w)
	procs_buf := compiler.bytes_new(max(4096, proc_count * 128))
	procs_pos := 0
	for p_idx in 0 ..< proc_count {
		p_start := compiler.procedure_start(w, p_idx)
		p_size := compiler.procedure_size(w, p_idx)
		p_name := compiler.procedure_name(w, p_idx)
		if p_size > 0 && len(p_name) > 0 {
			buf_put_u64(procs_buf, &procs_pos, u64(p_start))
			buf_put(procs_buf, &procs_pos, " ")
			buf_put_u64(procs_buf, &procs_pos, u64(p_size))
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

// formula_module_build_object_linked compiles a Modus module that combines
// Formula-compiled Odin code (`formula:elf` `ET_REL` `.o`) with C outside
// sources (`chibicc`, `doomgeneric`) or custom `.asm` files via `nasm`,
// `clang`, `module_objects_link`, and `convert`.
@(private = "file")
formula_module_build_object_linked :: proc(
	toolchain: Formula_Toolchain,
	desc: foundation.Module_Description,
	source_desc: ^Source_Description,
	sources: []Fact_Source,
	imports: []Import_File,
	import_overrides: map[string][]u8,
	foreign_symbols: map[string][dynamic]string,
	release: bool,
	allocator: mem.Allocator,
) -> (result: Formula_Module_Result, ok: bool) {
	out_folder := formula_module_folder(desc.name)
	objects_folder := foundation.join(out_folder, "/objects")
	foundation.reset_folder(out_folder) or_return
	foundation.reset_folder(objects_folder) or_return

	build_source := formula_module_object_build_source(desc, source_desc^) or_return
	build_file := formula_module_build_file(desc.name)
	if err := os.write_entire_file(build_file, build_source); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", build_file, err)
		return {}, false
	}

	started := time.tick_now()
	foundation.run(formula_module_compile_command(toolchain, desc.name, release, desc.defines)) or_return

	// Parse metadata emitted by Formula (`own_hash`, Formula fact keys, record streams).
	meta_path := foundation.join(out_folder, "/", desc.name, ".meta.txt")
	meta_bytes := foundation.read_file(meta_path) or_return
	extra_syms := make([dynamic]Formula_Elf_Data_Symbol, context.temp_allocator)
	has_own_hash := false
	rest := string(meta_bytes)
	for line in strings.split_lines_iterator(&rest) {
		if line == "" {
			continue
		}
		parts := strings.fields(line, context.temp_allocator)
		if len(parts) < 2 {
			continue
		}
		switch parts[0] {
		case "own_hash":
			if off, parsed := strconv.parse_u64(parts[1]); parsed {
				append(&extra_syms, Formula_Elf_Data_Symbol{
					name   = module.OWN_HASH_PLACE_SYMBOL,
					offset = off,
					size   = module.HASH_SIZE,
				})
				has_own_hash = true
			}
		case "fact":
			if len(parts) == 3 {
				f_idx, i_ok := strconv.parse_int(parts[1])
				f_key, k_ok := strconv.parse_u64(parts[2])
				if i_ok && k_ok && f_idx >= 0 && f_idx < len(source_desc.facts) {
					source_desc.facts[f_idx].key = f_key
				}
			}
		case "rec_out", "rec_in":
			if len(parts) == 3 {
				if off, parsed := strconv.parse_u64(parts[2]); parsed {
					append(&extra_syms, Formula_Elf_Data_Symbol{
						name   = strings.clone(parts[1], context.temp_allocator),
						offset = off,
						size   = module.RECORD_STREAM_PLACE_SIZE,
					})
				}
			}
		}
	}
	if !has_own_hash {
		source_desc.facts = nil
	} else if len(source_desc.facts) > 1 {
		slice.sort_by(source_desc.facts, proc(a, b: Fact_Description) -> bool {
			return a.key < b.key
		})
	}

	undef_renames := make(map[string]string, context.temp_allocator)
	for link_name, aliases in foreign_symbols {
		for alias in aliases {
			undef_renames[alias] = link_name
		}
	}
	raw_obj_path := foundation.join(out_folder, "/", desc.name, ".o")
	raw_obj := foundation.read_file(raw_obj_path) or_return
	patched_obj, patch_ok := formula_elf_object_prepare_for_shared_link(raw_obj, extra_syms[:], undef_renames)
	if !patch_ok {
		fmt.eprintfln("modustool: Formula module %s: cannot patch data symbols into %s", desc.name, raw_obj_path)
		return {}, false
	}
	obj_in_objects := foundation.join(objects_folder, "/", desc.name, ".o")
	if err := os.write_entire_file(obj_in_objects, patched_obj); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", obj_in_objects, err)
		return {}, false
	}

	// Assemble runtime, system library, and module `.asm` files.
	assembly := module_assembly_files(desc) or_return
	for asm_src in assembly {
		asm_name := asm_src[strings.last_index(asm_src, "/") + 1:]
		foundation.run({"nasm", "-f", "elf64", "-o", foundation.join(objects_folder, "/", asm_name, ".o"), asm_src}) or_return
	}

	// Compile C outside-source files when present (`chibicc`, `doomgeneric`).
	if desc.outside_source.folder != "" {
		c_commands := outside_source_c_commands(desc.outside_source, foundation.join("the module ", desc.name), objects_folder) or_return
		for command in c_commands {
			foundation.run(command) or_return
		}
	}

	export_names := make([dynamic]string, 0, len(source_desc.exports), context.temp_allocator)
	for exp in source_desc.exports {
		append(&export_names, exp.name)
	}
	linked_path := foundation.join(out_folder, "/linked.elf")
	module_objects_link(out_folder, objects_folder, export_names[:], linked_path) or_return

	source_desc.budget.has_entry = desc.form == .Process || description_has_entry(source_desc^)
	if source_desc.budget.has_entry || source_desc.budget.stated {
		source_desc.budget.import_costs = formula_floor_import_costs(desc, import_overrides) or_return
		source_desc.budget.start_objects = start_objects_of_sources(desc.source, sources) or_return
		source_desc.budget.children = formula_floor_children_of(desc, import_overrides) or_return
		source_desc.budget.start_budgets = start_budgets_of_sources(desc.source, sources) or_return
		source_desc.budget.wiring_derived = floor_wiring_derived(desc.name, desc.source, sources) or_return
	}

	linked_elf := foundation.read_file(linked_path) or_return
	built := convert(desc.name, linked_elf, source_desc^, imports) or_return
	defer delete(built)
	elapsed := time.tick_since(started)

	if validation_error := module.validate(built); validation_error != .None {
		fmt.eprintfln("modustool: Formula object-linked module %s failed module.validate: %v", desc.name, validation_error)
		return {}, false
	}
	if int(module.count(built, .Exports)) != len(source_desc.exports) + 1 {
		fmt.eprintfln("modustool: Formula object-linked module %s has %d exports, expected %d", desc.name, int(module.count(built, .Exports)) - 1, len(source_desc.exports))
		return {}, false
	}
	output_path := formula_module_output_file(desc.name)
	_ = os.write_entire_file(output_path, built)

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

	// Discover reachable freestanding sources without invoking Odin, then extract
	// log facts, record streams, start objects, start budgets, and wiring flags.
	sources := formula_module_sources_collect(desc.source) or_return
	export_symbols, foreign_symbols := formula_symbol_maps_collect(desc.source, sources) or_return
	facts := formula_facts_filter_shadowed(desc.source, facts_of_sources(sources) or_return)
	facts_merge(&source_desc, facts) or_return
	outputs, inputs := record_streams_of_sources(desc.source, sources) or_return
	record_streams_merge(&source_desc, outputs, inputs) or_return

	// Resolve imported module files (preferring in-memory Formula overrides when
	// compiling a chain like `test_callee` -> `test_caller` or `calendar` -> `agenda`).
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
	if formula_module_needs_object_link(desc) {
		return formula_module_build_object_linked(toolchain, desc, &source_desc, sources, imports[:], import_overrides, foreign_symbols, release, allocator)
	}

	bindings := formula_import_bindings_collect(imports[:], foreign_symbols)

	has_floor := desc.form == .Process || description_has_entry(source_desc) || source_desc.budget.stated
	base_floor: module.Floor
	wiring_derived := false
	if has_floor {
		import_costs := formula_floor_import_costs(desc, import_overrides) or_return
		start_objects := start_objects_of_sources(desc.source, sources) or_return
		children := formula_floor_children_of(desc, import_overrides) or_return
		start_budgets := start_budgets_of_sources(desc.source, sources) or_return
		wiring_derived = floor_wiring_derived(desc.name, desc.source, sources) or_return
		counted, counted_ok := floor_count({
			stated         = source_desc.budget.parts,
			modules        = import_costs,
			start_objects  = start_objects,
			children       = children,
			start_budgets  = start_budgets,
			wiring_derived = false,
		})
		if !counted_ok {
			fmt.eprintfln("modustool: Formula module %s: base floor calculation overflowed", desc.name)
			return {}, false
		}
		base_floor = counted.floor
	}

	out_folder := formula_module_folder(desc.name)
	foundation.reset_folder(out_folder) or_return

	build_source := formula_module_build_source(desc, source_desc, imports[:], bindings, has_floor, base_floor, wiring_derived, export_symbols) or_return
	build_file := formula_module_build_file(desc.name)
	if err := os.write_entire_file(build_file, build_source); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", build_file, err)
		return {}, false
	}

	started := time.tick_now()
	foundation.run(formula_module_compile_command(toolchain, desc.name, release, desc.defines)) or_return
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

// formula_modules_build_parallel compiles `names` in topological dependency
// waves (respecting both `imports` and `children` edges within `names`) across
// up to `workers` OS threads. Each wave reads only the immutable results of
// earlier waves, avoiding shared map mutation while ensuring every importer
// binds the Formula-compiled dependency hashes and child floors.
formula_modules_build_parallel :: proc(
	toolchain: Formula_Toolchain,
	names: []string,
	workers := 0,
	release := true,
	allocator := context.allocator,
) -> (results: []Formula_Module_Result, ok: bool) {
	if len(names) == 0 {
		return nil, true
	}
	if !os.is_dir(FORMULA_MODUS_TREE_FOLDER + "/modules") {
		formula_boot_prepare(toolchain) or_return
	}

	descs := make([]foundation.Module_Description, len(names), context.temp_allocator)
	index_of := make(map[string]int, len(names), context.temp_allocator)
	for name, i in names {
		desc, found := formula_module_description_find(name)
		if !found {
			fmt.eprintfln("modustool: Formula parallel build: unknown module %s", name)
			return nil, false
		}
		descs[i] = desc
		index_of[name] = i
	}

	out := make([]Formula_Module_Result, len(names), allocator)
	done := make([]bool, len(names), context.temp_allocator)
	built_map := make(map[string][]u8, len(names), context.temp_allocator)
	remaining := len(names)

	Wave_Context :: struct {
		toolchain:        Formula_Toolchain,
		descs:            []foundation.Module_Description,
		wave_indices:     []int,
		import_overrides: map[string][]u8,
		release:          bool,
		allocator:        mem.Allocator,
		out:              []Formula_Module_Result,
		succeeded:        []bool,
		cursor:           int,
	}

	wave_worker :: proc(t: ^thread.Thread) {
		ctx := (^Wave_Context)(t.data)
		for {
			slot := sync.atomic_add(&ctx.cursor, 1)
			if slot >= len(ctx.wave_indices) {
				break
			}
			free_all(context.temp_allocator)
			mod_idx := ctx.wave_indices[slot]
			res, built_ok := formula_module_build_to_bytes(
				ctx.toolchain,
				ctx.descs[mod_idx],
				ctx.import_overrides,
				release = ctx.release,
				allocator = ctx.allocator,
			)
			ctx.out[mod_idx] = res
			ctx.succeeded[slot] = built_ok
		}
	}

	effective_workers := workers
	if effective_workers <= 0 {
		effective_workers = foundation.test_processors_of(os.get_processor_core_count(), os.get_env("NIX_BUILD_CORES", context.temp_allocator))
	}
	effective_workers = max(effective_workers, 1)
	for remaining > 0 {
		wave := make([dynamic]int, 0, remaining, context.temp_allocator)
		for i in 0 ..< len(names) {
			if done[i] {
				continue
			}
			ready := true
			for imp in descs[i].imports {
				if dep_idx, in_set := index_of[imp]; in_set && !done[dep_idx] {
					ready = false
					break
				}
			}
			if ready {
				for child in descs[i].children {
					if dep_idx, in_set := index_of[child]; in_set && !done[dep_idx] {
						ready = false
						break
					}
				}
			}
			if ready {
				append(&wave, i)
			}
		}
		if len(wave) == 0 {
			fmt.eprintln("modustool: Formula parallel build: cyclic module dependency in selection")
			return nil, false
		}

		succeeded := make([]bool, len(wave), context.temp_allocator)
		ctx := Wave_Context{
			toolchain        = toolchain,
			descs            = descs,
			wave_indices     = wave[:],
			import_overrides = built_map,
			release          = release,
			allocator        = allocator,
			out              = out,
			succeeded        = succeeded,
			cursor           = 0,
		}

		worker_count := min(effective_workers, len(wave))
		if worker_count <= 1 {
			for mod_idx, slot in wave {
				res, built_ok := formula_module_build_to_bytes(toolchain, descs[mod_idx], built_map, release = release, allocator = allocator)
				out[mod_idx] = res
				succeeded[slot] = built_ok
			}
		} else {
			threads := make([]^thread.Thread, worker_count, context.temp_allocator)
			for w_idx in 0 ..< worker_count {
				threads[w_idx] = thread.create(wave_worker)
				threads[w_idx].data = &ctx
				thread.start(threads[w_idx])
			}
			for w_idx in 0 ..< worker_count {
				thread.join(threads[w_idx])
				thread.destroy(threads[w_idx])
			}
		}

		wave_ok := true
		for mod_idx, slot in wave {
			if !succeeded[slot] {
				fmt.eprintfln("modustool: Formula parallel build: failed to compile %s", names[mod_idx])
				wave_ok = false
			} else {
				done[mod_idx] = true
				built_map[names[mod_idx]] = out[mod_idx].module_bytes
				remaining -= 1
			}
		}
		if !wave_ok {
			for i in 0 ..< len(out) {
				if len(out[i].module_bytes) > 0 {
					delete(out[i].module_bytes, allocator)
				}
				if out[i].name != "" {
					delete(out[i].name, allocator)
				}
				for p in out[i].procedures {
					delete(p.name, allocator)
				}
				delete(out[i].procedures, allocator)
			}
			delete(out, allocator)
			return nil, false
		}
	}

	return out, true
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

// Scalar summary returned by one parallel Formula module install so worker
// threads never pass temporary-allocated byte slices across threads.
Formula_Install_Summary :: struct {
	module_bytes: int,
	odin_bytes:   int,
	exports:      int,
	rebases:      u32,
	compile_time: time.Duration,
	ok:           bool,
}

@(private = "file")
formula_module_install_log :: proc(name: string, summary: Formula_Install_Summary) {
	if summary.odin_bytes > 0 {
		delta := summary.module_bytes - summary.odin_bytes
		sign := delta >= 0 ? "+" : ""
		fmt.printfln(
			"modustool: formula module %s: %d bytes (Odin/LLVM: %d bytes, %s%d bytes) in %.1f ms (%d exports, %d rebases)",
			name,
			summary.module_bytes,
			summary.odin_bytes,
			sign,
			delta,
			time.duration_milliseconds(summary.compile_time),
			summary.exports,
			summary.rebases,
		)
	} else {
		fmt.printfln(
			"modustool: formula module %s: %d bytes in %.1f ms (%d exports, %d rebases)",
			name,
			summary.module_bytes,
			time.duration_milliseconds(summary.compile_time),
			summary.exports,
			summary.rebases,
		)
	}
}

@(private = "file")
formula_module_install_core :: proc(
	toolchain: Formula_Toolchain,
	desc: foundation.Module_Description,
	release := true,
) -> (result: Formula_Module_Result, summary: Formula_Install_Summary, ok: bool) {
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
		return {}, {}, false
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

	summary = Formula_Install_Summary{
		module_bytes = len(built.module_bytes),
		odin_bytes   = odin_size,
		exports      = int(module.count(built.module_bytes, .Exports)) - 1,
		rebases      = module.count(built.module_bytes, .Rebases),
		compile_time = built.compile_time,
		ok           = true,
	}
	return built, summary, true
}

// formula_module_install compiles `desc` with Formula, writes `<name>.module`
// and `<name>.debug` into `foundation.module_build_folder`, clears any stale
// Odin incremental build records (so a later default build rebuilds with Odin),
// and logs compile time and binary size comparison.
formula_module_install :: proc(toolchain: Formula_Toolchain, desc: foundation.Module_Description, release := true) -> (result: Formula_Module_Result, ok: bool) {
	built, summary := formula_module_install_core(toolchain, desc, release) or_return
	formula_module_install_log(desc.name, summary)
	return built, true
}

// formula_modules_install_level compiles and installs a slice of independent
// same-level Formula modules across up to `workers` OS threads, printing logs
// deterministically in slice order after workers join.
formula_modules_install_level :: proc(
	toolchain: Formula_Toolchain,
	descs: []foundation.Module_Description,
	workers := 0,
	release := true,
	verbose := false,
) -> (summaries: []Formula_Install_Summary, all_ok: bool) {
	if len(descs) == 0 {
		return nil, true
	}
	summaries = make([]Formula_Install_Summary, len(descs), context.temp_allocator)
	Install_Level_Context :: struct {
		toolchain: Formula_Toolchain,
		descs:     []foundation.Module_Description,
		summaries: []Formula_Install_Summary,
		release:   bool,
		cursor:    int,
	}
	level_worker :: proc(t: ^thread.Thread) {
		ctx := (^Install_Level_Context)(t.data)
		for {
			slot := sync.atomic_add(&ctx.cursor, 1)
			if slot >= len(ctx.descs) {
				break
			}
			free_all(context.temp_allocator)
			_, summary, ok := formula_module_install_core(ctx.toolchain, ctx.descs[slot], ctx.release)
			summary.ok = ok
			ctx.summaries[slot] = summary
		}
	}
	effective_workers := workers
	if effective_workers <= 0 {
		effective_workers = foundation.test_processors_of(os.get_processor_core_count(), os.get_env("NIX_BUILD_CORES", context.temp_allocator))
	}
	worker_count := min(max(effective_workers, 1), len(descs))
	if worker_count <= 1 {
		for desc, slot in descs {
			_, summary, ok := formula_module_install_core(toolchain, desc, release)
			summary.ok = ok
			summaries[slot] = summary
		}
	} else {
		ctx := Install_Level_Context{
			toolchain = toolchain,
			descs     = descs,
			summaries = summaries,
			release   = release,
			cursor    = 0,
		}
		threads := make([]^thread.Thread, worker_count, context.temp_allocator)
		for i in 0 ..< worker_count {
			threads[i] = thread.create(level_worker)
			threads[i].data = &ctx
			thread.start(threads[i])
		}
		for i in 0 ..< worker_count {
			thread.join(threads[i])
			thread.destroy(threads[i])
		}
	}
	all_ok = true
	for desc, slot in descs {
		if !summaries[slot].ok {
			fmt.eprintfln("modustool: the Formula build of %s failed", desc.name)
			all_ok = false
		} else if verbose {
			formula_module_install_log(desc.name, summaries[slot])
		}
	}
	return summaries, all_ok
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
