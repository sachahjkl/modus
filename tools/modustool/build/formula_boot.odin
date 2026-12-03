package build

import module "modus:contract/module"
import "modus:contract/system_description"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "modustool:foundation"

// Formula compiler integration for building the UEFI boot program (BOOTX64.EFI)
// and Modus modules without Odin, NASM, or lld-link on the Formula output path.

// Flag for `modustool build --formula-boot` and `modustool volume <name> --formula-boot`.
BUILD_FORMULA_BOOT_FLAG :: "--formula-boot"

// Environment variables that locate the Formula toolchain in Nix and local
// development shells without writing into a read-only source tree.
FORMULA_BIN_ENV :: "FORMULA_BIN"
FORMULA_SOURCE_ENV :: "FORMULA_SOURCE"
FORMULA_TRANSLATE_BIN_ENV :: "FORMULA_TRANSLATE_BIN"

// Working folders under build/ for translated sources, the translator binary
// (when built on demand), and Formula-built examples.
FORMULA_BUILD_FOLDER :: foundation.BUILD_FOLDER + "/formula"
FORMULA_MODUS_TREE_FOLDER :: FORMULA_BUILD_FOLDER + "/modus"
FORMULA_TRANSLATE_BINARY :: FORMULA_BUILD_FOLDER + "/translate"
FORMULA_BOOT_BUILD_FILE :: FORMULA_MODUS_TREE_FOLDER + "/modus_boot_build.fm"
FORMULA_FIRST_MODULE_FOLDER :: FORMULA_BUILD_FOLDER + "/first_module"
FORMULA_FIRST_MODULE_BUILD_FILE :: FORMULA_FIRST_MODULE_FOLDER + "/build.fm"
FORMULA_FIRST_MODULE_PROGRAM_FILE :: FORMULA_FIRST_MODULE_FOLDER + "/program.fm"
FORMULA_FIRST_MODULE_OUTPUT :: FORMULA_FIRST_MODULE_FOLDER + "/answer.module"

// Export name exposed by the Formula first module on a live Modus machine.
// Modus forbids calling head.entry_export through isolated call hosts, so the
// callable export uses its own name rather than "entry".
FORMULA_FIRST_MODULE_EXPORT_NAME :: "answer"

// When true, boot_volumes_build and boot_volume_build compile BOOTX64.EFI with
// Formula instead of Odin, NASM, and lld-link. Opt-in via `--formula-boot`.
build_formula_boot := false

// Resolved paths of the Formula compiler, library collection, source tree, and
// Odin-to-Formula translator.
Formula_Toolchain :: struct {
	compiler_path:  string, // Executable path of `formula`.
	source_folder:  string, // Formula repository root (optional when binary and translate are explicit).
	library_folder: string, // Path to `library` (`formula:` collection), or "" for compiler auto-probe.
	translate_path: string, // Prebuilt `translate` executable, or "" when built on demand into build/formula/translate.
}

// Formula build program that compiles the translated `boot` package and emits
// `BOOTX64.EFI` directly with `formula:pe`, binding the three no-body assembly
// procedures (`boot_jump`, `erase_secret_bytes`, `erase_stack_below_the_caller`)
// to their exact x86-64 machine instructions.
FORMULA_BOOT_BUILD_SOURCE :: `module build

import "base:compiler"
import "formula:pe"

#run build()

// boot_jump(page_table, entry, boot_info, stack: u64) -> !, win64 ABI (rcx, rdx, r8, r9).
BOOT_JUMP :: [?]u8{
	0xFA,                               // cli
	0x49, 0x89, 0xCA,                   // mov r10, rcx
	0x49, 0x89, 0xD3,                   // mov r11, rdx
	0xB9, 0x80, 0x00, 0x00, 0xC0,       // mov ecx, 0xC0000080 (IA32_EFER)
	0x0F, 0x32,                         // rdmsr
	0x0D, 0x00, 0x08, 0x00, 0x00,       // or eax, 1 << 11 (NXE)
	0x0F, 0x30,                         // wrmsr
	0x0F, 0x20, 0xC0,                   // mov rax, cr0
	0x48, 0x0D, 0x00, 0x00, 0x01, 0x00, // or rax, 1 << 16 (WP)
	0x0F, 0x22, 0xC0,                   // mov cr0, rax
	0x41, 0x0F, 0x22, 0xDA,             // mov cr3, r10
	0x4C, 0x89, 0xCC,                   // mov rsp, r9
	0x31, 0xED,                         // xor ebp, ebp
	0x4C, 0x89, 0xC7,                   // mov rdi, r8 (System V first argument)
	0x6A, 0x00,                         // push 0
	0x41, 0xFF, 0xE3,                   // jmp r11
}

// erase_secret_bytes(destination: rawptr, count: int) -> rawptr, System V ABI (rdi, rsi -> rax).
ERASE_SECRET_BYTES :: [?]u8{
	0x48, 0x89, 0xF8,                   // mov rax, rdi
	0x48, 0x85, 0xF6,                   // test rsi, rsi
	0x74, 0x0B,                         // jz .done
	0xC6, 0x07, 0x00,                   // .loop: mov byte [rdi], 0
	0x48, 0xFF, 0xC7,                   // inc rdi
	0x48, 0xFF, 0xCE,                   // dec rsi
	0x75, 0xF5,                         // jnz .loop
	0xC3,                               // .done: ret
}

// erase_stack_below_the_caller(), System V ABI. Zeroes 16 KiB below the caller return address.
ERASE_STACK :: [?]u8{
	0x48, 0x8D, 0x7C, 0x24, 0xF8,                   // lea rdi, [rsp - 8]
	0x48, 0x8D, 0x8C, 0x24, 0x00, 0xC0, 0xFF, 0xFF, // lea rcx, [rsp - 16384]
	0x31, 0xC0,                                     // xor eax, eax
	0x48, 0x89, 0x07,                               // .erase: mov [rdi], rax
	0x48, 0x83, 0xEF, 0x08,                         // sub rdi, 8
	0x48, 0x39, 0xCF,                               // cmp rdi, rcx
	0x73, 0xF4,                                     // jae .erase
	0xC3,                                           // ret
}

build :: proc() {
	w := compiler.workspace_create()
	assert(compiler.workspace_compile(w, "boot"))
	jump := BOOT_JUMP
	erase_secret := ERASE_SECRET_BYTES
	erase_stack := ERASE_STACK
	bindings := [3]pe.Binding{
		{name = "boot_jump", code = jump[:]},
		{name = "erase_secret_bytes", code = erase_secret[:]},
		{name = "erase_stack_below_the_caller", code = erase_stack[:]},
	}
	assert(pe.write(w, "efi_main", bindings[:], "BOOTX64.EFI"))
}
`

// Fallback source for examples/first_module/program.fm when FORMULA_SOURCE is not
// set (for example when only FORMULA_BIN and FORMULA_TRANSLATE_BIN are supplied).
FORMULA_FIRST_MODULE_PROGRAM_FALLBACK :: `module program

entry :: proc "contextless" () -> int {
	return 42
}
`

// Formula build program that compiles `program.fm` and writes `answer.module`
// through Modus's own translated `modus:contract/module_file_writer`, exposing
// the callable export `answer` returning 42 and validating the bytes with
// `modus:contract/module.validate`.
FORMULA_FIRST_MODULE_BUILD_SOURCE :: `module build

import "base:compiler"
import module "modus:contract/module"
import writer "modus:contract/module_file_writer"

STACK_PAGES :: 16

#run build()

pages_round :: proc(size: u64) -> u64 {
	return (size + module.PAGE_SIZE - 1) & ~u64(module.PAGE_SIZE - 1)
}

segment_add :: proc(segments: []writer.Segment_Part, count: int, image: []u8, start: int, end: int, flags: module.Segment_Flags) -> int {
	result := count
	if end > start {
		segments[count] = writer.Segment_Part{
			memory_offset = u64(start),
			memory_size = pages_round(u64(end - start)),
			flags = flags,
			data = image[start:end],
		}
		result = count + 1
	}
	return result
}

build :: proc() {
	w := compiler.workspace_create()
	assert(compiler.workspace_compile(w, "program.fm"))
	entry_place := compiler.procedure_place(w, "entry")
	assert(entry_place >= 0)
	image := compiler.output_image(w)
	rodata := compiler.output_rodata_start(w)
	data := compiler.output_data_start(w)
	places := compiler.output_rebases(w)

	segments: [3]writer.Segment_Part
	count := 0
	count = segment_add(segments[:], count, image, 0, rodata, {.Read, .Execute})
	count = segment_add(segments[:], count, image, rodata, data, {.Read, .Write, .Read_Only_After_Load})
	count = segment_add(segments[:], count, image, data, len(image), {.Read, .Write})

	rebases_bytes := compiler.bytes_new(8 * len(places))
	rebases := ([^]u64)(raw_data(rebases_bytes))[:len(places)]
	for place, index in places do rebases[index] = u64(place)

	exports := [1]writer.Export_Part{{
		name = "answer",
		code_offset = u64(entry_place),
		about = "Gives 42.",
		result = .Integer,
	}}
	memory_pages := pages_round(u64(len(image))) / module.PAGE_SIZE
	parts := writer.Module_Parts{
		segments = segments[:count],
		exports = exports[:],
		rebases = rebases,
		about = "First Formula module running live on modus.",
		category = .Test,
		has_floor = true,
		floor = {pages = memory_pages + STACK_PAGES, processes = 1, threads = 1},
	}
	size, refusal := writer.file_size_needed(parts)
	assert(refusal.refusal == .None)
	file := compiler.bytes_new(int(size))
	_, refusal = writer.write(parts, file)
	assert(refusal.refusal == .None)
	assert(module.validate(file) == .None)
	assert(compiler.output_write("answer.module", file, false))
}
`

@(private = "file")
formula_parent_folder :: proc(path: string) -> string {
	trimmed := strings.trim_right(path, "/")
	slash := strings.last_index_byte(trimmed, '/')
	if slash <= 0 {
		return slash == 0 ? "/" : ""
	}
	return trimmed[:slash]
}

@(private = "file")
formula_path_join :: proc(base, tail: string, allocator := context.temp_allocator) -> string {
	clean_base := strings.trim_right(base, "/")
	clean_tail := strings.trim_left(tail, "/")
	if clean_base == "" {
		return strings.clone(clean_tail, allocator)
	}
	return strings.concatenate({clean_base, "/", clean_tail}, allocator)
}

@(private = "file")
formula_source_looks_valid :: proc(folder: string, file_exists: proc(path: string) -> bool, dir_exists: proc(path: string) -> bool) -> bool {
	if folder == "" || !dir_exists(folder) {
		return false
	}
	return file_exists(formula_path_join(folder, "library/pe/pe.fm"))
}

// formula_toolchain_resolve locates the Formula compiler, library collection,
// source root, and Odin-to-Formula translator from explicit environment values,
// PATH, or a sibling `../formula` checkout. All filesystem checks go through
// `file_exists` and `dir_exists` so host tests exercise every branch without
// touching the machine.
formula_toolchain_resolve :: proc(
	formula_bin_env: string,
	formula_source_env: string,
	formula_translate_env: string,
	path_env: string,
	cwd: string,
	file_exists: proc(path: string) -> bool,
	dir_exists: proc(path: string) -> bool,
	allocator := context.temp_allocator,
) -> (toolchain: Formula_Toolchain, problem: string) {
	// 1. Validate explicit FORMULA_SOURCE when provided.
	source_folder := strings.trim_right(formula_source_env, "/")
	if source_folder != "" {
		if !dir_exists(source_folder) {
			return {}, fmt.tprintf("%s=%s does not name an existing folder", FORMULA_SOURCE_ENV, source_folder)
		}
	}

	// 2. Locate compiler binary: FORMULA_BIN -> FORMULA_SOURCE/build/... -> sibling ../formula/build/... -> PATH.
	compiler_path := formula_bin_env
	if compiler_path != "" {
		if !file_exists(compiler_path) {
			return {}, fmt.tprintf("%s=%s does not name an existing file", FORMULA_BIN_ENV, compiler_path)
		}
	}

	// Probe source folder from compiler ancestors or sibling ../formula when FORMULA_SOURCE is unset.
	if source_folder == "" && compiler_path != "" {
		dir := formula_parent_folder(compiler_path)
		for _ in 0 ..< 3 {
			if dir == "" || dir == "/" {
				break
			}
			if formula_source_looks_valid(dir, file_exists, dir_exists) {
				source_folder = dir
				break
			}
			dir = formula_parent_folder(dir)
		}
	}
	if source_folder == "" {
		sibling := cwd != "" ? formula_path_join(formula_parent_folder(cwd), "formula") : "../formula"
		if formula_source_looks_valid(sibling, file_exists, dir_exists) {
			source_folder = sibling
		} else if formula_source_looks_valid("../formula", file_exists, dir_exists) {
			source_folder = "../formula"
		}
	}

	if compiler_path == "" && source_folder != "" {
		candidates := [3]string{
			"build/clang-optimised/formula",
			"build/clang/formula",
			"build/chibicc/formula",
		}
		for rel in candidates {
			candidate := formula_path_join(source_folder, rel)
			if file_exists(candidate) {
				compiler_path = candidate
				break
			}
		}
	}
	if compiler_path == "" && path_env != "" {
		for entry in strings.split(path_env, ":", context.temp_allocator) {
			if entry == "" {
				continue
			}
			candidate := formula_path_join(entry, "formula")
			if file_exists(candidate) {
				compiler_path = candidate
				break
			}
		}
	}
	if compiler_path == "" {
		return {}, fmt.tprintf("no Formula compiler found: set %s or %s, put `formula` on PATH, or place a built `../formula` checkout beside this repository", FORMULA_BIN_ENV, FORMULA_SOURCE_ENV)
	}

	// 3. Locate the `formula:` library folder.
	library_folder := ""
	if source_folder != "" {
		candidate := formula_path_join(source_folder, "library")
		if dir_exists(candidate) {
			library_folder = candidate
		}
	}
	if library_folder == "" {
		bin_dir := formula_parent_folder(compiler_path)
		parent := formula_parent_folder(bin_dir)
		grandparent := formula_parent_folder(parent)
		probes := [4]string{
			formula_path_join(bin_dir, "library"),
			formula_path_join(parent, "share/formula/library"),
			formula_path_join(parent, "library"),
			formula_path_join(grandparent, "library"),
		}
		for probe in probes {
			if probe != "" && dir_exists(probe) {
				library_folder = probe
				break
			}
		}
	}

	// 4. Locate translate binary or verify tools/translate source exists for on-demand build.
	translate_path := formula_translate_env
	if translate_path != "" {
		if !file_exists(translate_path) {
			return {}, fmt.tprintf("%s=%s does not name an existing file", FORMULA_TRANSLATE_BIN_ENV, translate_path)
		}
	} else {
		if source_folder != "" {
			prebuilt := formula_path_join(source_folder, "build/translate")
			if file_exists(prebuilt) {
				translate_path = prebuilt
			}
		}
		if translate_path == "" && path_env != "" {
			for entry in strings.split(path_env, ":", context.temp_allocator) {
				if entry == "" {
					continue
				}
				candidate := formula_path_join(entry, "formula-translate")
				if file_exists(candidate) {
					translate_path = candidate
					break
				}
			}
		}
		if translate_path == "" {
			has_translate_source := source_folder != "" && file_exists(formula_path_join(source_folder, "tools/translate/main.odin"))
			if !has_translate_source {
				return {}, fmt.tprintf("no Formula translator found: set %s or point %s to a Formula source tree containing tools/translate", FORMULA_TRANSLATE_BIN_ENV, FORMULA_SOURCE_ENV)
			}
		}
	}

	return Formula_Toolchain{
		compiler_path  = strings.clone(compiler_path, allocator),
		source_folder  = strings.clone(source_folder, allocator),
		library_folder = strings.clone(library_folder, allocator),
		translate_path = strings.clone(translate_path, allocator),
	}, ""
}

// formula_toolchain_find resolves the Formula toolchain on this host.
formula_toolchain_find :: proc(allocator := context.temp_allocator) -> (toolchain: Formula_Toolchain, problem: string) {
	cwd, _ := os.get_working_directory(context.temp_allocator)
	return formula_toolchain_resolve(
		os.get_env(FORMULA_BIN_ENV, context.temp_allocator),
		os.get_env(FORMULA_SOURCE_ENV, context.temp_allocator),
		os.get_env(FORMULA_TRANSLATE_BIN_ENV, context.temp_allocator),
		os.get_env("PATH", context.temp_allocator),
		cwd,
		os.is_file,
		os.is_dir,
		allocator,
	)
}

// formula_translate_command gives the command that translates Modus's `src/`
// tree into Formula source files.
formula_translate_command :: proc(translate_binary, modus_root, output_folder: string) -> []string {
	command := make([]string, 4, context.temp_allocator)
	command[0] = translate_binary
	command[1] = "convert"
	command[2] = modus_root
	command[3] = output_folder
	return command
}

// formula_boot_compile_command gives the exact Formula compiler command that
// compiles `src/boot` (translated into `FORMULA_MODUS_TREE_FOLDER`) and writes
// `BOOTX64.EFI` into `out_folder` (or `boot_volume_folder(volume)` when empty)
// using `formula:pe`.
formula_boot_compile_command :: proc(toolchain: Formula_Toolchain, volume: Boot_Volume, release := true, out_folder: string = "") -> []string {
	command := make([dynamic]string, context.temp_allocator)
	to_root := foundation.path_from_folder_to_root(FORMULA_MODUS_TREE_FOLDER + "/boot")
	target_out := out_folder != "" ? out_folder : boot_volume_folder(volume)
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
		"--collection", foundation.join("modulus=", FORMULA_MODUS_TREE_FOLDER, "/modulus"),
		"--define", "TARGET_OS=Freestanding",
		"--define", fmt.tprintf("SELF_TEST=%d", volume.self_test),
		"--define", foundation.join("KERNEL_MODULE=", to_root, boot_volume_kernel_module_path(volume)),
		"--define", foundation.join("BOOT_IMAGE=", to_root, signed_image_path(volume.path)),
		"--define", foundation.join("SYSTEM_KEY=", to_root, boot_volume_system_key_path(volume)),
		"--out", target_out,
		"build", FORMULA_BOOT_BUILD_FILE,
	)
	return command[:]
}

// formula_first_module_compile_command gives the Formula compiler command that
// builds `answer.module` into `FORMULA_FIRST_MODULE_FOLDER`.
formula_first_module_compile_command :: proc(toolchain: Formula_Toolchain, release := true) -> []string {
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
		"--out", FORMULA_FIRST_MODULE_FOLDER,
		"build", FORMULA_FIRST_MODULE_BUILD_FILE,
	)
	return command[:]
}

// formula_boot_prepare translates Modus's `src/` tree into
// `FORMULA_MODUS_TREE_FOLDER` and writes `FORMULA_BOOT_BUILD_FILE`. Runs once
// before any parallel Formula boot volume build so worker processes never race
// on the translated tree and never write into `toolchain.source_folder`.
formula_boot_prepare :: proc(toolchain: Formula_Toolchain) -> bool {
	foundation.make_folder(foundation.BUILD_FOLDER) or_return
	foundation.make_folder(FORMULA_BUILD_FOLDER) or_return
	translate_binary := toolchain.translate_path
	if translate_binary == "" {
		translate_source := formula_path_join(toolchain.source_folder, "tools/translate")
		foundation.run([]string{"odin", "build", translate_source, foundation.join("-out:", FORMULA_TRANSLATE_BINARY)}) or_return
		translate_binary = FORMULA_TRANSLATE_BINARY
	}
	foundation.reset_folder(FORMULA_MODUS_TREE_FOLDER) or_return
	modus_root, cwd_err := os.get_working_directory(context.temp_allocator)
	if cwd_err != nil || modus_root == "" {
		fmt.eprintfln("modustool: cannot read the working directory for Formula translation: %v", cwd_err)
		return false
	}
	foundation.run(formula_translate_command(translate_binary, modus_root, FORMULA_MODUS_TREE_FOLDER)) or_return
	if !os.is_file(FORMULA_MODUS_TREE_FOLDER + "/boot/main.fm") {
		fmt.eprintfln("modustool: Formula translation produced no %s/boot/main.fm", FORMULA_MODUS_TREE_FOLDER)
		return false
	}
	// Mix Formula's small sequential `typeid_of(T)` into a full-entropy 64-bit
	// key (bijective SplitMix64 finalizer) inside the translated `modus:system`
	// package so Modus's 24-bit serial fact key tags (`key >> 40`) stay unique
	// per fact type, matching `formula_fact_key_mix` in `formula_modules.odin`.
	text_fm_path := FORMULA_MODUS_TREE_FOLDER + "/library/modus/system/text.fm"
	if text_bytes, read_ok := foundation.read_file(text_fm_path); read_ok {
		old_line :: "fact.key = transmute(u64)typeid_of(T)"
		new_lines :: "_fm_k := transmute(u64)typeid_of(T)\n\t_fm_k = (_fm_k ~ (_fm_k >> 30)) * 0xbf58476d1ce4e5b9\n\t_fm_k = (_fm_k ~ (_fm_k >> 27)) * 0x94d049bb133111eb\n\tfact.key = _fm_k ~ (_fm_k >> 31)"
		patched, _ := strings.replace(string(text_bytes), old_line, new_lines, 1, context.temp_allocator)
		if patched != string(text_bytes) {
			if err := os.write_entire_file(text_fm_path, patched); err != nil {
				fmt.eprintfln("modustool: cannot write %s: %v", text_fm_path, err)
				return false
			}
		}
	}
	if err := os.write_entire_file(FORMULA_BOOT_BUILD_FILE, FORMULA_BOOT_BUILD_SOURCE); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", FORMULA_BOOT_BUILD_FILE, err)
		return false
	}
	return true
}

// formula_boot_program_build compiles `src/boot` with Formula (`formula:pe`),
// emitting `BOOTX64.EFI` into `boot_volume_folder(volume)` with zero Odin,
// NASM, or lld-link invocations.
formula_boot_program_build :: proc(toolchain: Formula_Toolchain, volume: Boot_Volume, release := true) -> bool {
	if !os.is_file(FORMULA_BOOT_BUILD_FILE) {
		formula_boot_prepare(toolchain) or_return
	}
	foundation.run(formula_boot_compile_command(toolchain, volume, release)) or_return
	program_path := boot_volume_program_path(volume)
	bytes := foundation.read_file(program_path) or_return
	if len(bytes) < 0x400 || bytes[0] != 'M' || bytes[1] != 'Z' {
		fmt.eprintfln("modustool: Formula boot program %s has no PE/DOS header", program_path)
		return false
	}
	return true
}

// formula_boot_volume_build prepares the Formula translated tree and builds one
// boot volume whose `BOOTX64.EFI` is compiled by Formula (`--release`).
formula_boot_volume_build :: proc(
	toolchain: Formula_Toolchain,
	volume_path: string,
	image_path: string = BOOT_IMAGE,
	kernel_name: string = system_description.KERNEL_ENTRY_NAME,
) -> bool {
	foundation.make_folder(BOOT_OBJECT_FOLDER) or_return
	system_key_write() or_return
	formula_boot_prepare(toolchain) or_return
	volume := Boot_Volume{
		path         = volume_path,
		image        = image_path,
		kernel       = kernel_name,
		formula_boot = true,
	}
	return boot_volume_build(volume)
}

// formula_first_module_build compiles Formula's `examples/first_module/program.fm`
// into `answer.module` using Modus's own translated `modus:contract/module_file_writer`,
// validates the resulting module with Odin's `modus:contract/module.validate`,
// and returns a caller-owned byte slice.
formula_first_module_build :: proc(toolchain: Formula_Toolchain, release := true, allocator := context.allocator) -> (bytes: []u8, ok: bool) {
	if !os.is_dir(FORMULA_MODUS_TREE_FOLDER + "/library/modus") {
		formula_boot_prepare(toolchain) or_return
	}
	foundation.reset_folder(FORMULA_FIRST_MODULE_FOLDER) or_return

	program_source := FORMULA_FIRST_MODULE_PROGRAM_FALLBACK
	if toolchain.source_folder != "" {
		example_path := formula_path_join(toolchain.source_folder, "examples/first_module/program.fm")
		if os.is_file(example_path) {
			read_bytes := foundation.read_file(example_path) or_return
			program_source = string(read_bytes)
		}
	}
	if err := os.write_entire_file(FORMULA_FIRST_MODULE_PROGRAM_FILE, program_source); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", FORMULA_FIRST_MODULE_PROGRAM_FILE, err)
		return nil, false
	}
	if err := os.write_entire_file(FORMULA_FIRST_MODULE_BUILD_FILE, FORMULA_FIRST_MODULE_BUILD_SOURCE); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", FORMULA_FIRST_MODULE_BUILD_FILE, err)
		return nil, false
	}
	foundation.run(formula_first_module_compile_command(toolchain, release)) or_return

	built := foundation.read_file(FORMULA_FIRST_MODULE_OUTPUT) or_return
	if validation_error := module.validate(built); validation_error != .None {
		fmt.eprintfln("modustool: Formula module %s failed module.validate: %v", FORMULA_FIRST_MODULE_OUTPUT, validation_error)
		return nil, false
	}
	if module.count(built, .Exports) != 2 {
		fmt.eprintfln("modustool: Formula module %s must have 1 export, got %d", FORMULA_FIRST_MODULE_OUTPUT, int(module.count(built, .Exports)) - 1)
		return nil, false
	}
	return slice.clone(built, allocator), true
}
