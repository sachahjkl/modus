// Native bootstrap proof bridging Modus's self-hosted chibicc -> Formula ->
// Modus (src/md/features/bootstrap.md):
//   1. `bootstrap_chibicc_compile_formula`: compiles `FORMULA_SOURCE/src/formula.c`
//      (the entire Formula C compiler single translation unit) through BOTH
//      Stage 0 (clang-built `chibicc.modus`) and Stage 1 (Modus's self-hosted
//      `chibicc.modus`, proven `stage1 == stage2`), asserting exact byte-for-byte
//      assembly equality (`blake3(stage0_asm) == blake3(stage1_asm)`).
//   2. `bootstrap_formula_modus_determinism`: compiles Modus's `math.module`,
//      `entropy.module`, `store_library.module`, `kernel.module` (`--no-simd`,
//      passing `kernel_has_no_vector_instruction` and `module.validate`), and
//      `BOOTX64.EFI` (`formula:pe`) with BOTH `clang`-built Formula and
//      `chibicc`-built Formula, proving exact byte-for-byte BLAKE3 equality on
//      every artifact.
package build

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import "modus:contract/blake3"
import "modustool:foundation"

// Virtual arena reservation for compiling Formula's ~2.1 MiB unified C
// translation unit (`formula.c`) inside Modus's self-hosted `chibicc.modus`.
// Demand-paged on Linux, so only pages touched by chibicc are committed.
BOOTSTRAP_FORMULA_CHIBICC_ARENA_BYTES :: uint(1024 << 20)

// Logical folder prefix inside `chibicc.modus` virtual file table for
// `FORMULA_SOURCE/src/`.
BOOTSTRAP_FORMULA_SOURCE_FOLDER :: "formula"

// Result of compiling `FORMULA_SOURCE/src/formula.c` through Stage 0 and
// self-hosted Stage 1 `chibicc.modus`.
Bootstrap_Chibicc_Formula_Report :: struct {
	source_files:            int,
	stage_zero_asm_bytes:    int,
	stage_one_asm_bytes:     int,
	stage_zero_asm_hash:     blake3.Hash,
	stage_one_asm_hash:      blake3.Hash,
	assembly_equal:          bool,
	first_difference_offset: int,
	stage_zero_elapsed:      time.Duration,
	stage_one_elapsed:       time.Duration,
	diagnostic:              string,
}

// bootstrap_formula_c_program loads `FORMULA_SOURCE/bootstrap/formula.c` and
// every sibling `.c` and `.h` file into a `C_Program` suitable for
// `c_stage_compile`. `export_names` holds a single sentinel so Formula's
// internal C procedures are compiled as standard C functions rather than Modus
// ABI exports.
bootstrap_formula_c_program :: proc(formula_source_dir: string, allocator := context.temp_allocator) -> (program: C_Program, unit: C_Program_File, ok: bool) {
	src_dir := foundation.join(strings.trim_right(formula_source_dir, "/"), "/bootstrap")
	if !os.is_dir(src_dir) {
		fmt.eprintfln("modustool: bootstrap_formula: %s is not a directory", src_dir)
		return {}, {}, false
	}
	unit_path := foundation.join(src_dir, "/formula.c")
	unit_bytes, unit_err := os.read_entire_file(unit_path, allocator)
	if unit_err != nil || len(unit_bytes) == 0 {
		fmt.eprintfln("modustool: bootstrap_formula: cannot read %s", unit_path)
		return {}, {}, false
	}
	unit = C_Program_File{
		name  = BOOTSTRAP_FORMULA_SOURCE_FOLDER + "/formula.c",
		bytes = unit_bytes,
	}

	headers := make([dynamic]C_Readable_File, allocator)
	for suffix in ([2]string{".h", ".c"}) {
		paths := foundation.files_with_suffix(src_dir, suffix) or_return
		for path in paths {
			base := path[len(src_dir) + 1:]
			if base == "formula.c" {
				continue
			}
			bytes, read_err := os.read_entire_file(path, allocator)
			if read_err != nil {
				fmt.eprintfln("modustool: bootstrap_formula: cannot read %s", path)
				return {}, {}, false
			}
			logical := foundation.join(BOOTSTRAP_FORMULA_SOURCE_FOLDER, "/", base)
			append(&headers, C_Readable_File{
				name  = strings.clone_to_cstring(logical, allocator),
				bytes = raw_data(bytes),
				size  = u64(len(bytes)),
			})
		}
	}
	if len(headers) == 0 {
		fmt.eprintfln("modustool: bootstrap_formula: %s holds no C or header files", src_dir)
		return {}, {}, false
	}
	sources := make([]C_Program_File, 1, allocator)
	sources[0] = unit
	export_names := make([]cstring, 1, allocator)
	export_names[0] = "__formula_unit_no_abi_exports"
	program = C_Program{
		sources      = sources,
		headers      = headers[:],
		export_names = export_names,
	}
	return program, unit, true
}

// bootstrap_chibicc_compile_formula compiles `FORMULA_SOURCE/src/formula.c`
// through BOTH `stage_zero` (clang-built `chibicc.modus`) and `stage_one`
// (self-hosted `chibicc.modus`) and verifies exact byte-for-byte identity of
// the emitted Modus assembly text.
bootstrap_chibicc_compile_formula :: proc(
	stage_zero: []u8,
	stage_one: []u8,
	formula_source_dir: string,
	allocator := context.allocator,
) -> (report: Bootstrap_Chibicc_Formula_Report, ok: bool) {
	report.first_difference_offset = -1
	program, unit, loaded := bootstrap_formula_c_program(formula_source_dir, context.temp_allocator)
	if !loaded {
		report.diagnostic = strings.clone("cannot load FORMULA_SOURCE/bootstrap files", allocator)
		return report, false
	}
	report.source_files = 1 + len(program.headers)

	t0 := time.tick_now()
	asm_zero, diag_zero, ok_zero := c_stage_compile(stage_zero, program, unit, context.allocator, BOOTSTRAP_FORMULA_CHIBICC_ARENA_BYTES)
	report.stage_zero_elapsed = time.tick_since(t0)
	if !ok_zero {
		report.diagnostic = strings.clone(fmt.tprintf("stage 0 chibicc refused formula.c: %s", diag_zero), allocator)
		return report, false
	}
	defer delete(asm_zero)

	t1 := time.tick_now()
	asm_one, diag_one, ok_one := c_stage_compile(stage_one, program, unit, context.allocator, BOOTSTRAP_FORMULA_CHIBICC_ARENA_BYTES)
	report.stage_one_elapsed = time.tick_since(t1)
	if !ok_one {
		report.diagnostic = strings.clone(fmt.tprintf("self-hosted stage 1 chibicc refused formula.c: %s", diag_one), allocator)
		return report, false
	}
	defer delete(asm_one)

	report.stage_zero_asm_bytes = len(asm_zero)
	report.stage_one_asm_bytes = len(asm_one)
	report.stage_zero_asm_hash = blake3.hash(asm_zero)
	report.stage_one_asm_hash = blake3.hash(asm_one)
	if slice.equal(asm_zero, asm_one) {
		report.assembly_equal = true
	} else {
		report.assembly_equal = false
		report.first_difference_offset = first_different_offset(asm_zero, asm_one)
	}
	return report, true
}

// bootstrap_formula_modus_determinism proves that `chibicc`-built Formula
// (`build/chibicc/formula`) compiles Modus's `math.module`, `entropy.module`,
// `store_library.module`, `kernel.module` (`--no-simd`), and `BOOTX64.EFI`
// (`formula:pe`) to the EXACT SAME BYTES as `clang`-built Formula
// (`build/clang/formula`).
bootstrap_formula_modus_determinism :: proc(
	toolchain: Formula_Toolchain,
	work_folder: string,
	allocator := context.allocator,
) -> (check: Formula_Determinism_Check, ok: bool) {
	clang_tc, chibicc_tc, found, reason := formula_chibicc_toolchain_resolve(toolchain, os.is_file, context.temp_allocator)
	if !found {
		return Formula_Determinism_Check{
			checked        = false,
			clang_compiler = strings.clone(toolchain.compiler_path, allocator),
			skipped_reason = strings.clone(reason, allocator),
		}, true
	}

	if !os.is_dir(FORMULA_MODUS_TREE_FOLDER + "/modules") || !os.is_file(FORMULA_BOOT_BUILD_FILE) {
		formula_boot_prepare(clang_tc) or_return
	}
	foundation.make_folder(BOOT_OBJECT_FOLDER) or_return
	system_key_write() or_return
	if os.make_directory_all(work_folder) != nil && !os.is_dir(work_folder) {
		fmt.eprintfln("modustool: bootstrap_formula: cannot create %s", work_folder)
		return {}, false
	}

	items := make([dynamic]Formula_Determinism_Item, 0, 5, allocator)
	cleanup_items :: proc(list: ^[dynamic]Formula_Determinism_Item, alloc := context.allocator) {
		for item in list^ {
			delete(item.name, alloc)
			delete(item.clang_hash, alloc)
			delete(item.chibicc_hash, alloc)
		}
		delete(list^)
	}

	// 1. Core Modus modules: math, entropy, store_library.
	det_modules := FORMULA_ALL_DETERMINISM_MODULES
	mod_items, mods_ok := formula_all_determinism_modules_verify(clang_tc, chibicc_tc, det_modules[:], allocator = allocator)
	if !mods_ok {
		cleanup_items(&items, allocator)
		return {}, false
	}
	defer delete(mod_items, allocator)
	for item in mod_items {
		append(&items, item)
	}

	// 2. Modus kernel (`src/modulus/` -> `kernel.module`) with `--no-simd` + vector proof.
	kernel_desc, has_kernel := formula_kernel_description()
	if !has_kernel {
		fmt.eprintln("modustool: bootstrap_formula: kernel module description not found")
		cleanup_items(&items, allocator)
		return {}, false
	}
	clang_kernel_dir := foundation.join(work_folder, "/clang_kernel")
	chibicc_kernel_dir := foundation.join(work_folder, "/chibicc_kernel")
	clang_kernel, clang_k_ok := formula_kernel_build(clang_tc, kernel_desc, release = true, allocator = context.temp_allocator, work_folder = clang_kernel_dir)
	if !clang_k_ok {
		fmt.eprintln("modustool: bootstrap_formula: clang Formula failed on kernel.module")
		cleanup_items(&items, allocator)
		return {}, false
	}
	chibicc_kernel, chibicc_k_ok := formula_kernel_build(chibicc_tc, kernel_desc, release = true, allocator = context.temp_allocator, work_folder = chibicc_kernel_dir)
	if !chibicc_k_ok {
		fmt.eprintln("modustool: bootstrap_formula: chibicc Formula failed on kernel.module")
		cleanup_items(&items, allocator)
		return {}, false
	}
	k_clang_hash := formula_blake3_hex(clang_kernel.module_bytes, allocator)
	k_chibicc_hash := formula_blake3_hex(chibicc_kernel.module_bytes, allocator)
	k_equal := slice.equal(clang_kernel.module_bytes, chibicc_kernel.module_bytes)
	append(&items, Formula_Determinism_Item{
		name         = strings.clone("kernel.module", allocator),
		bytes        = len(clang_kernel.module_bytes),
		clang_hash   = k_clang_hash,
		chibicc_hash = k_chibicc_hash,
		equal        = k_equal,
		clang_time   = clang_kernel.compile_time,
		chibicc_time = chibicc_kernel.compile_time,
	})
	if !k_equal {
		fmt.eprintfln("modustool: bootstrap_formula: kernel.module diverged at byte %d", first_different_offset(clang_kernel.module_bytes, chibicc_kernel.module_bytes))
		cleanup_items(&items, allocator)
		return {}, false
	}

	// 3. UEFI boot program (`src/boot` -> `BOOTX64.EFI`) via `formula:pe`.
	// Uses a deterministic volume referencing the freshly built kernel.module
	// and a deterministic signed boot image (or the real boot image if present).
	det_vol_path := foundation.join(work_folder, "/det_boot_volume.img")
	det_signed_img := signed_image_path(det_vol_path)
	if os.is_file(signed_image_path(BOOT_VOLUME)) {
		real_img := foundation.read_file(signed_image_path(BOOT_VOLUME)) or_return
		if os.write_entire_file(det_signed_img, real_img) != nil {
			cleanup_items(&items, allocator)
			return {}, false
		}
	} else {
		// Deterministic minimal placeholder image when no full boot image exists yet.
		placeholder := make([]u8, 4096, context.temp_allocator)
		copy(placeholder, "MODUS-DET-BOOT-IMAGE")
		if os.write_entire_file(det_signed_img, placeholder) != nil {
			cleanup_items(&items, allocator)
			return {}, false
		}
	}
	defer _ = os.remove(det_signed_img)

	volume := Boot_Volume{
		path               = det_vol_path,
		kernel             = kernel_desc.name,
		kernel_module_path = clang_kernel.module_path,
		formula_boot       = true,
	}
	clang_boot_dir := foundation.join(work_folder, "/clang_boot")
	chibicc_boot_dir := foundation.join(work_folder, "/chibicc_boot")
	foundation.reset_folder(clang_boot_dir) or_return
	foundation.reset_folder(chibicc_boot_dir) or_return

	b0 := time.tick_now()
	if !foundation.run(formula_boot_compile_command(clang_tc, volume, release = true, out_folder = clang_boot_dir)) {
		fmt.eprintln("modustool: bootstrap_formula: clang Formula failed on BOOTX64.EFI")
		cleanup_items(&items, allocator)
		return {}, false
	}
	b0_elapsed := time.tick_since(b0)
	clang_boot_bytes, b0_read := foundation.read_file(foundation.join(clang_boot_dir, "/", BOOT_PROGRAM_FILE_NAME))
	if !b0_read || len(clang_boot_bytes) < 0x400 || clang_boot_bytes[0] != 'M' || clang_boot_bytes[1] != 'Z' {
		fmt.eprintln("modustool: bootstrap_formula: clang BOOTX64.EFI missing or invalid MZ header")
		cleanup_items(&items, allocator)
		return {}, false
	}

	b1 := time.tick_now()
	if !foundation.run(formula_boot_compile_command(chibicc_tc, volume, release = true, out_folder = chibicc_boot_dir)) {
		fmt.eprintln("modustool: bootstrap_formula: chibicc Formula failed on BOOTX64.EFI")
		cleanup_items(&items, allocator)
		return {}, false
	}
	b1_elapsed := time.tick_since(b1)
	chibicc_boot_bytes, b1_read := foundation.read_file(foundation.join(chibicc_boot_dir, "/", BOOT_PROGRAM_FILE_NAME))
	if !b1_read || len(chibicc_boot_bytes) < 0x400 || chibicc_boot_bytes[0] != 'M' || chibicc_boot_bytes[1] != 'Z' {
		fmt.eprintln("modustool: bootstrap_formula: chibicc BOOTX64.EFI missing or invalid MZ header")
		cleanup_items(&items, allocator)
		return {}, false
	}

	b_clang_hash := formula_blake3_hex(clang_boot_bytes, allocator)
	b_chibicc_hash := formula_blake3_hex(chibicc_boot_bytes, allocator)
	b_equal := slice.equal(clang_boot_bytes, chibicc_boot_bytes)
	append(&items, Formula_Determinism_Item{
		name         = strings.clone(BOOT_PROGRAM_FILE_NAME, allocator),
		bytes        = len(clang_boot_bytes),
		clang_hash   = b_clang_hash,
		chibicc_hash = b_chibicc_hash,
		equal        = b_equal,
		clang_time   = b0_elapsed,
		chibicc_time = b1_elapsed,
	})
	if !b_equal {
		fmt.eprintfln("modustool: bootstrap_formula: BOOTX64.EFI diverged at byte %d", first_different_offset(clang_boot_bytes, chibicc_boot_bytes))
		cleanup_items(&items, allocator)
		return {}, false
	}

	return Formula_Determinism_Check{
		checked          = true,
		clang_compiler   = strings.clone(clang_tc.compiler_path, allocator),
		chibicc_compiler = strings.clone(chibicc_tc.compiler_path, allocator),
		items            = items[:],
	}, true
}
