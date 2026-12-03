package build

import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

// `build --formula-all` sets `formula_all`, `formula_boot`, `formula_kernel`,
// and `formula_modules` (selecting all eligible `src/modules/` modules),
// composes with `--fast` and a named volume, and refuses duplicate `--formula-all`.
@(test)
formula_all_cli_flag_sets_all_three_flags_and_refuses_duplicate :: proc(t: ^testing.T) {
	testing.expect(t, strings.contains(BUILD_COMMAND_USAGE, BUILD_FORMULA_ALL_FLAG), "BUILD_COMMAND_USAGE documents --formula-all")

	opts, problem := build_arguments_parse([]string{BUILD_FORMULA_ALL_FLAG})
	testing.expect_value(t, problem, "")
	testing.expect(t, opts.formula_all, "`build --formula-all` sets formula_all")
	testing.expect(t, opts.formula_boot, "`build --formula-all` sets formula_boot")
	testing.expect(t, opts.formula_kernel, "`build --formula-all` sets formula_kernel")
	testing.expect(t, opts.formula_modules, "`build --formula-all` sets formula_modules")
	selected := strings.split(opts.formula_modules_spec, ",", context.temp_allocator)
	expected := formula_verified_module_names(context.temp_allocator)
	testing.expect_value(t, len(selected), len(expected))
	testing.expect(t, slice.contains(selected, "root"), "--formula-all includes root")
	testing.expect(t, slice.contains(selected, "compositor"), "--formula-all includes compositor")
	testing.expect(t, slice.contains(selected, "math"), "--formula-all includes math")
	testing.expect(t, slice.contains(selected, "entropy"), "--formula-all includes entropy")
	testing.expect(t, slice.contains(selected, "store_library"), "--formula-all includes store_library")

	fast_opts, fast_problem := build_arguments_parse([]string{BUILD_FAST_FLAG, BUILD_FORMULA_ALL_FLAG, "main"})
	testing.expect_value(t, fast_problem, "")
	testing.expect_value(t, fast_opts.optimization, Optimization_Mode.None)
	testing.expect_value(t, fast_opts.volume_path, BOOT_VOLUME)
	testing.expect(t, fast_opts.formula_boot && fast_opts.formula_kernel && fast_opts.formula_modules, "--formula-all sets all three flags with --fast main")

	_, dup_problem := build_arguments_parse([]string{BUILD_FORMULA_ALL_FLAG, BUILD_FORMULA_ALL_FLAG})
	testing.expect(t, dup_problem != "", "duplicate --formula-all is refused")
	testing.expect(t, strings.contains(dup_problem, BUILD_FORMULA_ALL_FLAG), "duplicate error names --formula-all")
}

// `formula_all_volume_options` configures a single signed UEFI boot volume with
// Formula `BOOTX64.EFI`, Formula `kernel.module`, and the Formula boot image.
@(test)
formula_all_volume_options_builds_combined_signed_volume :: proc(t: ^testing.T) {
	vol := formula_all_volume_options(FORMULA_ALL_VOLUME, FORMULA_ALL_IMAGE, FORMULA_KERNEL_OUTPUT_FILE)
	testing.expect_value(t, vol.path, FORMULA_ALL_VOLUME)
	testing.expect_value(t, vol.image, FORMULA_ALL_IMAGE)
	testing.expect_value(t, vol.kernel, "kernel")
	testing.expect_value(t, vol.kernel_module_path, FORMULA_KERNEL_OUTPUT_FILE)
	testing.expect(t, vol.formula_boot, "combined volume enables Formula BOOTX64.EFI")
	testing.expect_value(t, boot_volume_kernel_module_path(vol), FORMULA_KERNEL_OUTPUT_FILE)

	tc := Formula_Toolchain{
		compiler_path  = "/dev/formula/build/clang-optimised/formula",
		source_folder  = "/dev/formula",
		library_folder = "/dev/formula/library",
		translate_path = "/dev/formula/build/translate",
	}
	cmd := formula_boot_compile_command(tc, vol, release = true, out_folder = FORMULA_ALL_DETERMINISM_FOLDER + "/boot")
	testing.expect(t, slice.contains(cmd, FORMULA_ALL_DETERMINISM_FOLDER + "/boot"), "boot compile command respects explicit determinism out_folder")
}

// `formula_chibicc_toolchain_resolve` resolves the matching `clang` and
// `chibicc` Formula compiler pair inside `FORMULA_SOURCE` and reports clear
// skip reasons when absent or unpaired.
@(test)
formula_all_chibicc_toolchain_resolution :: proc(t: ^testing.T) {
	has_both :: proc(path: string) -> bool {
		return path == "/dev/formula/build/chibicc/formula" || path == "/dev/formula/build/clang/formula"
	}
	has_chibicc_only :: proc(path: string) -> bool {
		return path == "/dev/formula/build/chibicc/formula"
	}
	no_files :: proc(path: string) -> bool {
		return false
	}

	active_tc := Formula_Toolchain{
		compiler_path  = "/dev/formula/build/clang-optimised/formula",
		source_folder  = "/dev/formula",
		library_folder = "/dev/formula/library",
		translate_path = "/dev/formula/build/translate",
	}
	clang_tc, chibicc_tc, found, reason := formula_chibicc_toolchain_resolve(active_tc, has_both, context.temp_allocator)
	testing.expect(t, found, "finds matching build/clang/formula and build/chibicc/formula pair")
	testing.expect_value(t, reason, "")
	testing.expect_value(t, clang_tc.compiler_path, "/dev/formula/build/clang/formula")
	testing.expect_value(t, chibicc_tc.compiler_path, "/dev/formula/build/chibicc/formula")
	testing.expect_value(t, chibicc_tc.library_folder, active_tc.library_folder)

	fallback_clang, fallback_chibicc, fb_found, fb_reason := formula_chibicc_toolchain_resolve(active_tc, has_chibicc_only, context.temp_allocator)
	testing.expect(t, fb_found, "falls back to active clang-optimised compiler when build/clang/formula is absent")
	testing.expect_value(t, fb_reason, "")
	testing.expect_value(t, fallback_clang.compiler_path, active_tc.compiler_path)
	testing.expect_value(t, fallback_chibicc.compiler_path, "/dev/formula/build/chibicc/formula")

	_, _, missing_found, missing_reason := formula_chibicc_toolchain_resolve(active_tc, no_files, context.temp_allocator)
	testing.expect(t, !missing_found, "reports absent when build/chibicc/formula does not exist")
	testing.expect(t, missing_reason != "", "provides skip reason when chibicc binary is absent")

	already_chibicc := active_tc
	already_chibicc.compiler_path = "/dev/formula/build/chibicc/formula"
	_, _, same_found, same_reason := formula_chibicc_toolchain_resolve(already_chibicc, has_chibicc_only, context.temp_allocator)
	testing.expect(t, !same_found, "skips self-comparison when only chibicc compiler exists")
	testing.expect(t, same_reason != "", "provides skip reason when no clang compiler exists")

	no_source := active_tc
	no_source.source_folder = ""
	_, _, ns_found, ns_reason := formula_chibicc_toolchain_resolve(no_source, has_both, context.temp_allocator)
	testing.expect(t, !ns_found, "skips when FORMULA_SOURCE is unset")
	testing.expect(t, ns_reason != "", "provides skip reason when FORMULA_SOURCE is unset")
}

// When FORMULA_SOURCE provides both clang-built and chibicc-built Formula
// compilers, `formula_all_determinism_modules_verify` proves byte-for-byte
// equality across `math`, `entropy`, and `store_library`.
@(test)
formula_all_clang_equals_chibicc_determinism_when_present :: proc(t: ^testing.T) {
	if os.get_env(FORMULA_SOURCE_ENV, context.temp_allocator) == "" {
		return
	}
	active_tc, problem := formula_toolchain_find()
	testing.expect_value(t, problem, "")
	if problem != "" {
		return
	}
	clang_tc, chibicc_tc, found, _ := formula_chibicc_toolchain_resolve(active_tc, os.is_file, context.temp_allocator)
	if !found {
		return
	}
	det_mods := FORMULA_ALL_DETERMINISM_MODULES
	items, ok := formula_all_determinism_modules_verify(clang_tc, chibicc_tc, det_mods[:], nil, nil, context.allocator)
	testing.expect(t, ok, "clang-built and chibicc-built Formula produce byte-identical core modules")
	defer {
		for item in items {
			delete(item.name)
			delete(item.clang_hash)
			delete(item.chibicc_hash)
		}
		delete(items)
	}
	testing.expect_value(t, len(items), len(det_mods))
	for item in items {
		testing.expect(t, item.equal, "clang == chibicc bytes match")
		testing.expect_value(t, item.clang_hash, item.chibicc_hash)
		testing.expect(t, item.bytes > 0, "compiled module is non-empty")
	}
}
