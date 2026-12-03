package build

import "modus:contract/blake3"
import "modus:contract/system_description"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "modustool:foundation"

// Combined 100% Formula operating-system build (`--formula-all`): compiles
// Modus's UEFI boot program (`BOOTX64.EFI`), freestanding kernel
// (`kernel.module`, passing `vector_check` and `module.validate`), and ALL
// freestanding `src/modules/` user-space modules (all 187 modules, replacing
// all 159 main boot-image modules) with Formula, packs one signed UEFI boot
// volume, and proves `clang == chibicc` compiler-binary determinism whenever
// `build/chibicc/formula` is present in `FORMULA_SOURCE`.

// Flag for `modustool build --formula-all`.
BUILD_FORMULA_ALL_FLAG :: "--formula-all"

// Working paths under `build/formula/all/` for the combined 100% Formula volume
// and the `clang == chibicc` determinism verification pass.
FORMULA_ALL_FOLDER :: FORMULA_BUILD_FOLDER + "/all"
FORMULA_ALL_IMAGE :: FORMULA_ALL_FOLDER + "/boot_formula_all.image"
FORMULA_ALL_VOLUME :: FORMULA_ALL_FOLDER + "/boot_volume_formula_all.img"
FORMULA_ALL_DETERMINISM_FOLDER :: FORMULA_ALL_FOLDER + "/chibicc_determinism"

// Core modules verified byte-for-byte between clang-built and chibicc-built
// Formula alongside `BOOTX64.EFI` and `kernel.module`.
FORMULA_ALL_DETERMINISM_MODULES :: [3]string{"math", "entropy", "store_library"}

// One artifact compared byte-for-byte between clang-built and chibicc-built
// Formula compilers.
Formula_Determinism_Item :: struct {
	name:         string,
	bytes:        int,
	clang_hash:   string,
	chibicc_hash: string,
	equal:        bool,
	clang_time:   time.Duration,
	chibicc_time: time.Duration,
}

// Summary of the `clang == chibicc` determinism check.
Formula_Determinism_Check :: struct {
	checked:          bool,
	clang_compiler:   string,
	chibicc_compiler: string,
	skipped_reason:   string,
	items:            []Formula_Determinism_Item,
}

// Measured output of a complete 100% Formula OS build (`formula_all_build`).
Formula_All_Result :: struct {
	volume_path:         string,
	image_path:          string,
	boot_program_path:   string,
	boot_program_bytes:  int,
	boot_program_hash:   string,
	boot_program_time:   time.Duration,
	kernel:              Formula_Kernel_Result,
	kernel_hash:         string,
	modules:             []Formula_Module_Result,
	modules_wall_time:   time.Duration,
	boot_image_replaced: int,
	boot_image_total:    int,
	determinism:         Formula_Determinism_Check,
	total_time:          time.Duration,
}

// formula_blake3_hex formats the 32-byte BLAKE3 digest of `data` as 64 lower-case
// hex digits.
formula_blake3_hex :: proc(data: []u8, allocator := context.allocator) -> string {
	hex := "0123456789abcdef"
	digest := blake3.hash(data)
	out := make([]u8, 64, allocator)
	for b, idx in digest {
		out[2 * idx] = hex[b >> 4]
		out[2 * idx + 1] = hex[b & 0x0F]
	}
	return string(out)
}

// formula_all_volume_options constructs the `Boot_Volume` for a 100% Formula
// signed UEFI volume: Formula-built `BOOTX64.EFI`, Formula-built `kernel.module`,
// and the Formula-populated boot image.
formula_all_volume_options :: proc(volume_path, image_path, kernel_module_path: string) -> Boot_Volume {
	return Boot_Volume{
		path               = volume_path,
		image              = image_path,
		kernel             = system_description.KERNEL_ENTRY_NAME,
		kernel_module_path = kernel_module_path,
		formula_boot       = true,
	}
}

// formula_chibicc_toolchain_resolve locates the matching `clang`-built and
// `chibicc`-built Formula compiler pair inside `toolchain.source_folder` for
// `clang == chibicc` determinism verification. Prefers `build/clang/formula`
// alongside `build/chibicc/formula` (the matching compiler pair built from the
// same C sources), falling back to `toolchain.compiler_path` when distinct.
// All filesystem checks go through `file_exists` so unit tests cover every
// branch without touching disk.
formula_chibicc_toolchain_resolve :: proc(
	toolchain: Formula_Toolchain,
	file_exists: proc(path: string) -> bool = os.is_file,
	allocator := context.temp_allocator,
) -> (clang_tc: Formula_Toolchain, chibicc_tc: Formula_Toolchain, found: bool, reason: string) {
	if toolchain.source_folder == "" {
		return {}, {}, false, "FORMULA_SOURCE is not set; skipping clang == chibicc determinism proof"
	}
	base := strings.trim_right(toolchain.source_folder, "/")
	chibicc_path := strings.concatenate({base, "/build/chibicc/formula"}, context.temp_allocator)
	if !file_exists(chibicc_path) {
		return {}, {}, false, fmt.tprintf("%s is absent; skipping clang == chibicc determinism proof", chibicc_path)
	}
	clang_path := ""
	clang_sibling := strings.concatenate({base, "/build/clang/formula"}, context.temp_allocator)
	if file_exists(clang_sibling) {
		clang_path = clang_sibling
	} else if toolchain.compiler_path != "" && toolchain.compiler_path != chibicc_path {
		clang_path = toolchain.compiler_path
	} else {
		clang_opt := strings.concatenate({base, "/build/clang-optimised/formula"}, context.temp_allocator)
		if file_exists(clang_opt) {
			clang_path = clang_opt
		}
	}
	if clang_path == "" {
		return {}, {}, false, "no distinct clang-built Formula compiler found beside build/chibicc/formula"
	}
	clang_tc = Formula_Toolchain{
		compiler_path  = strings.clone(clang_path, allocator),
		source_folder  = strings.clone(toolchain.source_folder, allocator),
		library_folder = strings.clone(toolchain.library_folder, allocator),
		translate_path = strings.clone(toolchain.translate_path, allocator),
	}
	chibicc_tc = Formula_Toolchain{
		compiler_path  = strings.clone(chibicc_path, allocator),
		source_folder  = strings.clone(toolchain.source_folder, allocator),
		library_folder = strings.clone(toolchain.library_folder, allocator),
		translate_path = strings.clone(toolchain.translate_path, allocator),
	}
	return clang_tc, chibicc_tc, true, ""
}

// formula_bytes_first_diff returns the first byte offset at which `a` and `b`
// differ, or -1 when they are identical.
@(private = "file")
formula_bytes_first_diff :: proc(a, b: []u8) -> int {
	limit := min(len(a), len(b))
	for i in 0 ..< limit {
		if a[i] != b[i] {
			return i
		}
	}
	if len(a) != len(b) {
		return limit
	}
	return -1
}

// formula_determinism_compare records and checks exact byte-for-byte equality
// between a clang-compiled Formula output and a chibicc-compiled Formula output.
@(private = "file")
formula_determinism_compare :: proc(
	name: string,
	clang_bytes: []u8,
	chibicc_bytes: []u8,
	clang_time: time.Duration,
	chibicc_time: time.Duration,
	allocator := context.allocator,
) -> (item: Formula_Determinism_Item, equal: bool) {
	clang_hash := formula_blake3_hex(clang_bytes, allocator)
	chibicc_hash := formula_blake3_hex(chibicc_bytes, allocator)
	diff := formula_bytes_first_diff(clang_bytes, chibicc_bytes)
	equal = diff < 0
	item = Formula_Determinism_Item{
		name         = strings.clone(name, allocator),
		bytes        = len(clang_bytes),
		clang_hash   = clang_hash,
		chibicc_hash = chibicc_hash,
		equal        = equal,
		clang_time   = clang_time,
		chibicc_time = chibicc_time,
	}
	if !equal {
		fmt.eprintfln(
			"modustool: formula determinism FAILED for %s: clang (%d bytes, BLAKE3 %s) != chibicc (%d bytes, BLAKE3 %s); first diff at byte %d",
			name,
			len(clang_bytes),
			clang_hash,
			len(chibicc_bytes),
			chibicc_hash,
			diff,
		)
	} else {
		fmt.printfln(
			"modustool: formula determinism clang == chibicc for %s: %d bytes, BLAKE3 %s (clang %.1f ms, chibicc %.1f ms)",
			name,
			len(clang_bytes),
			clang_hash,
			time.duration_milliseconds(clang_time),
			time.duration_milliseconds(chibicc_time),
		)
	}
	return item, equal
}

// formula_all_determinism_modules_verify compiles `module_names` with both
// `clang_tc` (using prebuilt `clang_modules` when provided) and `chibicc_tc`,
// asserting exact byte-for-byte equality and matching BLAKE3 hashes.
formula_all_determinism_modules_verify :: proc(
	clang_tc: Formula_Toolchain,
	chibicc_tc: Formula_Toolchain,
	module_names: []string,
	clang_modules: map[string][]u8 = nil,
	clang_times: map[string]time.Duration = nil,
	allocator := context.allocator,
) -> (items: []Formula_Determinism_Item, ok: bool) {
	if !os.is_dir(FORMULA_MODUS_TREE_FOLDER + "/modules") {
		formula_boot_prepare(clang_tc) or_return
	}
	list := make([dynamic]Formula_Determinism_Item, 0, len(module_names), allocator)
	all_ok := true
	for name in module_names {
		desc, found := formula_module_description_find(name)
		if !found {
			fmt.eprintfln("modustool: formula determinism: unknown module %s", name)
			all_ok = false
			break
		}
		clang_bytes: []u8
		clang_time: time.Duration
		have_prebuilt := false
		if clang_modules != nil {
			if existing, exists := clang_modules[name]; exists {
				clang_bytes = existing
				have_prebuilt = true
				if clang_times != nil {
					clang_time = clang_times[name]
				}
			}
		}
		if !have_prebuilt {
			clang_res, clang_ok := formula_module_build_to_bytes(clang_tc, desc, clang_modules, release = true, allocator = context.temp_allocator)
			if !clang_ok {
				fmt.eprintfln("modustool: formula determinism: clang Formula failed on %s", name)
				all_ok = false
				break
			}
			clang_bytes = clang_res.module_bytes
			clang_time = clang_res.compile_time
		}
		chibicc_res, chibicc_ok := formula_module_build_to_bytes(chibicc_tc, desc, clang_modules, release = true, allocator = context.temp_allocator)
		if !chibicc_ok {
			fmt.eprintfln("modustool: formula determinism: chibicc Formula failed on %s", name)
			all_ok = false
			break
		}
		label := fmt.tprintf("%s.module", name)
		item, equal := formula_determinism_compare(label, clang_bytes, chibicc_res.module_bytes, clang_time, chibicc_res.compile_time, allocator)
		append(&list, item)
		if !equal {
			all_ok = false
		}
	}
	if !all_ok {
		for item in list {
			delete(item.name, allocator)
			delete(item.clang_hash, allocator)
			delete(item.chibicc_hash, allocator)
		}
		delete(list)
		return nil, false
	}
	return list[:], true
}

// formula_all_determinism_check proves that `chibicc`-built Formula produces
// byte-identical `BOOTX64.EFI`, `kernel.module`, and core modules (`math`,
// `entropy`, `store_library`) to `clang`-built Formula when
// `build/chibicc/formula` exists in `FORMULA_SOURCE`.
formula_all_determinism_check :: proc(
	active_tc: Formula_Toolchain,
	volume: Boot_Volume,
	kernel_desc: foundation.Module_Description,
	boot_active_bytes: []u8,
	boot_active_time: time.Duration,
	kernel_active: Formula_Kernel_Result,
	built_modules: map[string][]u8,
	built_times: map[string]time.Duration,
	allocator := context.allocator,
) -> (check: Formula_Determinism_Check, ok: bool) {
	clang_tc, chibicc_tc, found, reason := formula_chibicc_toolchain_resolve(active_tc, os.is_file, context.temp_allocator)
	if !found {
		return Formula_Determinism_Check{
			checked        = false,
			clang_compiler = strings.clone(active_tc.compiler_path, allocator),
			skipped_reason = strings.clone(reason, allocator),
		}, true
	}
	reuse_active := clang_tc.compiler_path == active_tc.compiler_path

	foundation.make_folder(FORMULA_ALL_FOLDER) or_return
	foundation.reset_folder(FORMULA_ALL_DETERMINISM_FOLDER) or_return
	det_clang_boot_dir := FORMULA_ALL_DETERMINISM_FOLDER + "/clang_boot"
	det_chibicc_boot_dir := FORMULA_ALL_DETERMINISM_FOLDER + "/chibicc_boot"
	det_clang_kernel_dir := FORMULA_ALL_DETERMINISM_FOLDER + "/clang_kernel"
	det_chibicc_kernel_dir := FORMULA_ALL_DETERMINISM_FOLDER + "/chibicc_kernel"
	foundation.reset_folder(det_chibicc_boot_dir) or_return

	items := make([dynamic]Formula_Determinism_Item, 0, 2 + len(FORMULA_ALL_DETERMINISM_MODULES), allocator)
	cleanup_items :: proc(list: ^[dynamic]Formula_Determinism_Item, alloc := context.allocator) {
		for item in list^ {
			delete(item.name, alloc)
			delete(item.clang_hash, alloc)
			delete(item.chibicc_hash, alloc)
		}
		delete(list^)
	}

	// 1. BOOTX64.EFI with clang-built Formula vs chibicc-built Formula.
	boot_clang_bytes := boot_active_bytes
	boot_clang_time := boot_active_time
	if !reuse_active {
		foundation.reset_folder(det_clang_boot_dir) or_return
		clang_boot_started := time.tick_now()
		if !foundation.run(formula_boot_compile_command(clang_tc, volume, release = true, out_folder = det_clang_boot_dir)) {
			fmt.eprintln("modustool: formula determinism: clang Formula failed to build BOOTX64.EFI")
			cleanup_items(&items, allocator)
			return {}, false
		}
		boot_clang_time = time.tick_since(clang_boot_started)
		clang_boot_path := foundation.join(det_clang_boot_dir, "/", BOOT_PROGRAM_FILE_NAME)
		clang_read_ok: bool
		boot_clang_bytes, clang_read_ok = foundation.read_file(clang_boot_path)
		if !clang_read_ok {
			cleanup_items(&items, allocator)
			return {}, false
		}
	}
	boot_started := time.tick_now()
	if !foundation.run(formula_boot_compile_command(chibicc_tc, volume, release = true, out_folder = det_chibicc_boot_dir)) {
		fmt.eprintln("modustool: formula determinism: chibicc Formula failed to build BOOTX64.EFI")
		cleanup_items(&items, allocator)
		return {}, false
	}
	boot_chibicc_time := time.tick_since(boot_started)
	chibicc_boot_path := foundation.join(det_chibicc_boot_dir, "/", BOOT_PROGRAM_FILE_NAME)
	chibicc_boot_bytes, boot_read_ok := foundation.read_file(chibicc_boot_path)
	if !boot_read_ok {
		cleanup_items(&items, allocator)
		return {}, false
	}
	boot_item, boot_equal := formula_determinism_compare(
		BOOT_PROGRAM_FILE_NAME,
		boot_clang_bytes,
		chibicc_boot_bytes,
		boot_clang_time,
		boot_chibicc_time,
		allocator,
	)
	append(&items, boot_item)
	if !boot_equal {
		cleanup_items(&items, allocator)
		return {}, false
	}

	// 2. kernel.module with clang-built Formula vs chibicc-built Formula.
	kernel_clang_bytes := kernel_active.module_bytes
	kernel_clang_time := kernel_active.compile_time
	if !reuse_active {
		clang_kernel, clang_kernel_ok := formula_kernel_build(
			clang_tc,
			kernel_desc,
			release = false,
			allocator = context.temp_allocator,
			work_folder = det_clang_kernel_dir,
		)
		if !clang_kernel_ok {
			fmt.eprintln("modustool: formula determinism: clang Formula failed to build kernel.module")
			cleanup_items(&items, allocator)
			return {}, false
		}
		kernel_clang_bytes = clang_kernel.module_bytes
		kernel_clang_time = clang_kernel.compile_time
	}
	chibicc_kernel, kernel_ok := formula_kernel_build(
		chibicc_tc,
		kernel_desc,
		release = false,
		allocator = context.temp_allocator,
		work_folder = det_chibicc_kernel_dir,
	)
	if !kernel_ok {
		fmt.eprintln("modustool: formula determinism: chibicc Formula failed to build kernel.module")
		cleanup_items(&items, allocator)
		return {}, false
	}
	kernel_item, kernel_equal := formula_determinism_compare(
		"kernel.module",
		kernel_clang_bytes,
		chibicc_kernel.module_bytes,
		kernel_clang_time,
		chibicc_kernel.compile_time,
		allocator,
	)
	append(&items, kernel_item)
	if !kernel_equal {
		cleanup_items(&items, allocator)
		return {}, false
	}

	// 3. Core modules (math, entropy, store_library) with clang vs chibicc Formula.
	det_modules := FORMULA_ALL_DETERMINISM_MODULES
	prebuilt_mods := reuse_active ? built_modules : nil
	prebuilt_times := reuse_active ? built_times : nil
	mod_items, mods_ok := formula_all_determinism_modules_verify(
		clang_tc,
		chibicc_tc,
		det_modules[:],
		prebuilt_mods,
		prebuilt_times,
		allocator,
	)
	if !mods_ok {
		cleanup_items(&items, allocator)
		return {}, false
	}
	defer delete(mod_items, allocator)
	for item in mod_items {
		append(&items, item)
	}

	return Formula_Determinism_Check{
		checked          = true,
		clang_compiler   = strings.clone(clang_tc.compiler_path, allocator),
		chibicc_compiler = strings.clone(chibicc_tc.compiler_path, allocator),
		items            = items[:],
	}, true
}

// formula_all_build builds 100% of Modus with Formula (zero Odin, zero LLVM for
// the entire booted OS):
//   1. Translates `src/` once via `formula_boot_prepare`.
//   2. Compiles `kernel.module` via `formula_kernel_build` (`--no-simd`,
//      `vector_check` 0 forbidden instructions, `module.validate`).
//   3. Compiles ALL 187 freestanding `src/modules/` modules in topological
//      parallel waves via `formula_modules_build_parallel`.
//   4. Replaces ALL 159 main boot-image modules in `target_image_path`.
//   5. Builds a single signed UEFI boot volume (`boot_volume_build` with
//      `formula_boot = true`, Formula `kernel.module`, and the 159-module
//      Formula boot image).
//   6. When `verify_determinism` is true and `build/chibicc/formula` exists in
//      `FORMULA_SOURCE`, verifies byte-for-byte `clang == chibicc` equality for
//      `BOOTX64.EFI`, `kernel.module`, `math.module`, `entropy.module`, and
//      `store_library.module`.
formula_all_build :: proc(
	toolchain: Formula_Toolchain,
	source_image_path: string = BOOT_IMAGE,
	target_image_path: string = FORMULA_ALL_IMAGE,
	target_volume_path: string = FORMULA_ALL_VOLUME,
	verify_determinism := true,
	allocator := context.allocator,
) -> (result: Formula_All_Result, ok: bool) {
	total_started := time.tick_now()
	kernel_desc, has_kernel := formula_kernel_description()
	if !has_kernel {
		fmt.eprintln("modustool: formula_all: main kernel module description not found")
		return {}, false
	}

	foundation.make_folder(FORMULA_ALL_FOLDER) or_return
	foundation.make_folder(BOOT_OBJECT_FOLDER) or_return
	system_key_write() or_return
	formula_boot_prepare(toolchain) or_return

	// 1. Formula-compiled Modus kernel (`--no-simd`, vector_check 0 refused, module.validate).
	kernel_res := formula_kernel_build(toolchain, kernel_desc, release = false, allocator = allocator) or_return
	kernel_cleanup := true
	defer if kernel_cleanup {
		delete(kernel_res.module_bytes, allocator)
		for line in kernel_res.stack_lines {
			delete(line, allocator)
		}
		delete(kernel_res.stack_lines, allocator)
		for prob in kernel_res.stack_problems {
			delete(prob, allocator)
		}
		delete(kernel_res.stack_problems, allocator)
	}

	// 2. ALL freestanding `src/modules/` modules compiled in topological parallel waves.
	all_names := formula_verified_module_names(context.temp_allocator)
	boot_names := formula_boot_image_module_names(context.temp_allocator)
	boot_set := make(map[string]bool, len(boot_names), context.temp_allocator)
	for name in boot_names {
		boot_set[name] = true
	}

	mods_started := time.tick_now()
	modules, mods_ok := formula_modules_build_parallel(toolchain, all_names, release = true, allocator = allocator)
	mods_wall_time := time.tick_since(mods_started)
	if !mods_ok {
		fmt.eprintln("modustool: formula_all: Formula parallel module build failed")
		return {}, false
	}
	mods_cleanup := true
	defer if mods_cleanup {
		for mod in modules {
			delete(mod.name, allocator)
			delete(mod.module_bytes, allocator)
			for p in mod.procedures {
				delete(p.name, allocator)
			}
			delete(mod.procedures, allocator)
		}
		delete(modules, allocator)
	}

	built_map := make(map[string][]u8, len(modules), context.temp_allocator)
	built_times := make(map[string]time.Duration, len(modules), context.temp_allocator)
	boot_overrides := make(map[string][]u8, len(boot_names), context.temp_allocator)
	for mod in modules {
		built_map[mod.name] = mod.module_bytes
		built_times[mod.name] = mod.compile_time
		if boot_set[mod.name] {
			boot_overrides[mod.name] = mod.module_bytes
		}
	}

	// 3. Replace ALL main boot-image modules (159/159) in the combined boot image.
	replaced := boot_image_replace_modules(source_image_path, target_image_path, boot_overrides) or_return
	if replaced != len(boot_overrides) {
		fmt.eprintfln("modustool: formula_all: replaced %d boot-image modules, expected %d", replaced, len(boot_overrides))
		return {}, false
	}

	// 4. Pack the single signed UEFI boot volume with Formula BOOTX64.EFI,
	//    Formula kernel.module, and all 159 Formula boot-image modules.
	volume := formula_all_volume_options(target_volume_path, target_image_path, kernel_res.module_path)
	boot_started := time.tick_now()
	boot_volume_build(volume) or_return
	boot_elapsed := time.tick_since(boot_started)

	boot_program_path := boot_volume_program_path(volume)
	boot_program_bytes := foundation.read_file(boot_program_path) or_return

	// 5. Optional clang == chibicc determinism proof.
	determinism: Formula_Determinism_Check
	if verify_determinism {
		determinism = formula_all_determinism_check(
			toolchain,
			volume,
			kernel_desc,
			boot_program_bytes,
			boot_elapsed,
			kernel_res,
			built_map,
			built_times,
			allocator,
		) or_return
	}

	kernel_cleanup = false
	mods_cleanup = false
	return Formula_All_Result{
		volume_path         = strings.clone(target_volume_path, allocator),
		image_path          = strings.clone(target_image_path, allocator),
		boot_program_path   = strings.clone(boot_program_path, allocator),
		boot_program_bytes  = len(boot_program_bytes),
		boot_program_hash   = formula_blake3_hex(boot_program_bytes, allocator),
		boot_program_time   = boot_elapsed,
		kernel              = kernel_res,
		kernel_hash         = formula_blake3_hex(kernel_res.module_bytes, allocator),
		modules             = modules,
		modules_wall_time   = mods_wall_time,
		boot_image_replaced = replaced,
		boot_image_total    = len(boot_names),
		determinism         = determinism,
		total_time          = time.tick_since(total_started),
	}, true
}

// formula_all_result_destroy frees all heap allocations owned by `res`.
formula_all_result_destroy :: proc(res: ^Formula_All_Result, allocator := context.allocator) {
	delete(res.volume_path, allocator)
	delete(res.image_path, allocator)
	delete(res.boot_program_path, allocator)
	delete(res.boot_program_hash, allocator)
	delete(res.kernel_hash, allocator)
	delete(res.kernel.module_bytes, allocator)
	for line in res.kernel.stack_lines {
		delete(line, allocator)
	}
	delete(res.kernel.stack_lines, allocator)
	for prob in res.kernel.stack_problems {
		delete(prob, allocator)
	}
	delete(res.kernel.stack_problems, allocator)
	for mod in res.modules {
		delete(mod.name, allocator)
		delete(mod.module_bytes, allocator)
		for p in mod.procedures {
			delete(p.name, allocator)
		}
		delete(mod.procedures, allocator)
	}
	delete(res.modules, allocator)
	delete(res.determinism.clang_compiler, allocator)
	delete(res.determinism.chibicc_compiler, allocator)
	delete(res.determinism.skipped_reason, allocator)
	for item in res.determinism.items {
		delete(item.name, allocator)
		delete(item.clang_hash, allocator)
		delete(item.chibicc_hash, allocator)
	}
	delete(res.determinism.items, allocator)
	res^ = {}
}
