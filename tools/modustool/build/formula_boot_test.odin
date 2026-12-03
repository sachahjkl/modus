package build

import "modus:contract/blake3"
import module "modus:contract/module"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "modustool:foundation"

@(private = "file")
formula_test_files: []string

@(private = "file")
formula_test_dirs: []string

@(private = "file")
formula_test_file_exists :: proc(path: string) -> bool {
	return slice.contains(formula_test_files, path)
}

@(private = "file")
formula_test_dir_exists :: proc(path: string) -> bool {
	return slice.contains(formula_test_dirs, path)
}

// formula_toolchain_resolve refuses missing compilers, missing translators, and
// invalid explicit overrides, and resolves Nix, FORMULA_SOURCE, PATH, and
// sibling ../formula layouts cleanly.
@(test)
formula_toolchain_resolve_checks_refusals_and_layouts :: proc(t: ^testing.T) {
	defer {
		formula_test_files = nil
		formula_test_dirs = nil
	}
	// Refusals first: empty environment with no sibling checkout or PATH entry.
	formula_test_files = nil
	formula_test_dirs = nil
	_, problem := formula_toolchain_resolve("", "", "", "", "/work/modus", formula_test_file_exists, formula_test_dir_exists)
	testing.expect(t, problem != "", "empty environment with no Formula toolchain is refused")

	// Explicit FORMULA_BIN that does not exist.
	_, problem = formula_toolchain_resolve("/missing/formula", "", "", "", "/work/modus", formula_test_file_exists, formula_test_dir_exists)
	testing.expect(t, strings.contains(problem, FORMULA_BIN_ENV), "missing FORMULA_BIN is refused")

	// Explicit FORMULA_SOURCE that does not exist.
	_, problem = formula_toolchain_resolve("", "/missing/formula_src", "", "", "/work/modus", formula_test_file_exists, formula_test_dir_exists)
	testing.expect(t, strings.contains(problem, FORMULA_SOURCE_ENV), "missing FORMULA_SOURCE is refused")

	// Explicit FORMULA_SOURCE without any compiler binary or PATH formula.
	formula_test_dirs = {"/src/formula", "/src/formula/library"}
	formula_test_files = {"/src/formula/library/pe/pe.fm", "/src/formula/tools/translate/main.odin"}
	_, problem = formula_toolchain_resolve("", "/src/formula", "", "", "/work/modus", formula_test_file_exists, formula_test_dir_exists)
	testing.expect(t, problem != "", "FORMULA_SOURCE without a built compiler binary is refused")

	// Explicit FORMULA_BIN without translator binary or tools/translate source.
	formula_test_dirs = {"/nix/store/bin"}
	formula_test_files = {"/nix/store/bin/formula"}
	_, problem = formula_toolchain_resolve("/nix/store/bin/formula", "", "", "", "/work/modus", formula_test_file_exists, formula_test_dir_exists)
	testing.expect(t, strings.contains(problem, FORMULA_TRANSLATE_BIN_ENV), "compiler without translator is refused")

	// Explicit FORMULA_TRANSLATE_BIN that does not exist.
	_, problem = formula_toolchain_resolve("/nix/store/bin/formula", "", "/missing/translate", "", "/work/modus", formula_test_file_exists, formula_test_dir_exists)
	testing.expect(t, strings.contains(problem, FORMULA_TRANSLATE_BIN_ENV), "missing FORMULA_TRANSLATE_BIN is refused")

	// Nix read-only store layout: explicit FORMULA_BIN, FORMULA_SOURCE, FORMULA_TRANSLATE_BIN.
	formula_test_dirs = {"/nix/store/formula-src", "/nix/store/formula-src/library"}
	formula_test_files = {
		"/nix/store/formula-bin/bin/formula",
		"/nix/store/formula-bin/bin/translate",
		"/nix/store/formula-src/library/pe/pe.fm",
	}
	tc, nix_problem := formula_toolchain_resolve(
		"/nix/store/formula-bin/bin/formula",
		"/nix/store/formula-src",
		"/nix/store/formula-bin/bin/translate",
		"",
		"/build/source",
		formula_test_file_exists,
		formula_test_dir_exists,
	)
	testing.expect_value(t, nix_problem, "")
	testing.expect_value(t, tc.compiler_path, "/nix/store/formula-bin/bin/formula")
	testing.expect_value(t, tc.source_folder, "/nix/store/formula-src")
	testing.expect_value(t, tc.library_folder, "/nix/store/formula-src/library")
	testing.expect_value(t, tc.translate_path, "/nix/store/formula-bin/bin/translate")

	// FORMULA_SOURCE layout prefers clang-optimised over clang over chibicc and picks prebuilt translate.
	formula_test_dirs = {"/dev/formula", "/dev/formula/library"}
	formula_test_files = {
		"/dev/formula/library/pe/pe.fm",
		"/dev/formula/build/clang-optimised/formula",
		"/dev/formula/build/clang/formula",
		"/dev/formula/build/translate",
	}
	tc, problem = formula_toolchain_resolve("", "/dev/formula/", "", "", "/dev/kernel", formula_test_file_exists, formula_test_dir_exists)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, tc.compiler_path, "/dev/formula/build/clang-optimised/formula")
	testing.expect_value(t, tc.source_folder, "/dev/formula")
	testing.expect_value(t, tc.library_folder, "/dev/formula/library")
	testing.expect_value(t, tc.translate_path, "/dev/formula/build/translate")

	// Sibling ../formula fallback with on-demand translate (no prebuilt build/translate).
	formula_test_dirs = {"/dev/formula", "/dev/formula/library"}
	formula_test_files = {
		"/dev/formula/library/pe/pe.fm",
		"/dev/formula/build/clang/formula",
		"/dev/formula/tools/translate/main.odin",
	}
	tc, problem = formula_toolchain_resolve("", "", "", "", "/dev/kernel", formula_test_file_exists, formula_test_dir_exists)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, tc.compiler_path, "/dev/formula/build/clang/formula")
	testing.expect_value(t, tc.source_folder, "/dev/formula")
	testing.expect_value(t, tc.library_folder, "/dev/formula/library")
	testing.expect_value(t, tc.translate_path, "")

	// PATH lookup for formula and formula-translate with share/formula/library.
	formula_test_dirs = {"/usr/local/share/formula/library"}
	formula_test_files = {"/usr/local/bin/formula", "/usr/local/bin/formula-translate"}
	tc, problem = formula_toolchain_resolve("", "", "", "/bin:/usr/local/bin", "/work/modus", formula_test_file_exists, formula_test_dir_exists)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, tc.compiler_path, "/usr/local/bin/formula")
	testing.expect_value(t, tc.library_folder, "/usr/local/share/formula/library")
	testing.expect_value(t, tc.translate_path, "/usr/local/bin/formula-translate")

	// Refusal: explicit FORMULA_LIBRARY that does not exist.
	_, problem = formula_toolchain_resolve_with_library("/usr/local/bin/formula", "", "/usr/local/bin/formula-translate", "/missing/library", "", "/work/modus", formula_test_file_exists, formula_test_dir_exists)
	testing.expect(t, strings.contains(problem, FORMULA_LIBRARY_ENV), "missing FORMULA_LIBRARY is refused")

	// Explicit FORMULA_BIN + FORMULA_LIBRARY + PATH formula-translate stays isolated
	// from an unrelated sibling ../formula checkout on disk.
	formula_test_dirs = {
		"/nix/store/formula/share/formula/library",
		"/dev/formula",
		"/dev/formula/library",
	}
	formula_test_files = {
		"/nix/store/formula/bin/formula",
		"/nix/store/translate/bin/formula-translate",
		"/dev/formula/library/pe/pe.fm",
		"/dev/formula/build/clang-optimised/formula",
		"/dev/formula/build/translate",
	}
	tc, problem = formula_toolchain_resolve_with_library(
		"/nix/store/formula/bin/formula",
		"",
		"",
		"/nix/store/formula/share/formula/library",
		"/nix/store/formula/bin:/nix/store/translate/bin",
		"/dev/kernel",
		formula_test_file_exists,
		formula_test_dir_exists,
	)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, tc.compiler_path, "/nix/store/formula/bin/formula")
	testing.expect_value(t, tc.source_folder, "")
	testing.expect_value(t, tc.library_folder, "/nix/store/formula/share/formula/library")
	testing.expect_value(t, tc.translate_path, "/nix/store/translate/bin/formula-translate")
}

// Native `.fm` folder detection and overlay syncing handle pure-Odin, mixed,
// and pure-Formula packages cleanly while ignoring `_test.fm` files and
// clearing stale translated `.fm` output.
@(test)
formula_boot_native_sources_detection_and_sync :: proc(t: ^testing.T) {
	root, mk_err := os.make_directory_temp("", "formula_native_sync_*", context.temp_allocator)
	testing.expect_value(t, mk_err, nil)
	defer os.remove_all(root)

	src_root := fmt.tprintf("%s/src", root)
	dst_root := fmt.tprintf("%s/out", root)
	pure_odin := fmt.tprintf("%s/modules/odin_only", src_root)
	pure_fm := fmt.tprintf("%s/modules/fm_only", src_root)
	mixed := fmt.tprintf("%s/modules/mixed", src_root)
	for dir in ([]string{pure_odin, pure_fm, mixed, fmt.tprintf("%s/modules/mixed", dst_root)}) {
		_ = os.make_directory_all(dir)
	}
	_ = os.write_entire_file(fmt.tprintf("%s/a.odin", pure_odin), "package odin_only\n")
	_ = os.write_entire_file(fmt.tprintf("%s/b.fm", pure_fm), "module fm_only\n// native\n")
	_ = os.write_entire_file(fmt.tprintf("%s/b_test.fm", pure_fm), "module fm_only\n// test\n")
	_ = os.write_entire_file(fmt.tprintf("%s/c.odin", mixed), "package mixed\n")
	_ = os.write_entire_file(fmt.tprintf("%s/c_native.fm", mixed), "module mixed\n// native wins\n")
	// Pre-populate a stale translated file in dst_root/modules/mixed to prove overlay clears it.
	_ = os.write_entire_file(fmt.tprintf("%s/modules/mixed/c.fm", dst_root), "module mixed\n// stale translated\n")

	testing.expect(t, !formula_folder_has_native_sources(pure_odin), "odin-only folder has no native .fm sources")
	testing.expect(t, !formula_folder_is_native(pure_odin), "odin-only folder is not native")
	testing.expect(t, formula_folder_has_native_sources(pure_fm), "fm-only folder has native .fm sources")
	testing.expect(t, formula_folder_is_native(pure_fm), "fm-only folder is native")
	testing.expect(t, formula_folder_has_native_sources(mixed), "mixed folder has native .fm sources")
	testing.expect(t, !formula_folder_is_native(mixed), "mixed folder with .odin is not pure-native")
	testing.expect(t, formula_src_has_odin_files(src_root), "src tree with .odin reports odin files present")

	folders, files, ok := formula_native_sources_sync(src_root, dst_root)
	testing.expect(t, ok, "formula_native_sources_sync succeeds")
	testing.expect_value(t, folders, 2)
	testing.expect_value(t, files, 2)
	testing.expect(t, os.is_file(fmt.tprintf("%s/modules/fm_only/b.fm", dst_root)), "native fm_only/b.fm copied")
	testing.expect(t, !os.is_file(fmt.tprintf("%s/modules/fm_only/b_test.fm", dst_root)), "test .fm file is not copied")
	testing.expect(t, os.is_file(fmt.tprintf("%s/modules/mixed/c_native.fm", dst_root)), "native mixed/c_native.fm copied")
	testing.expect(t, !os.is_file(fmt.tprintf("%s/modules/mixed/c.fm", dst_root)), "stale translated mixed/c.fm removed")

	// Permanently converted Modus modules are recognized as native `.fm`.
	for native_mod in ([]string{
		"src/modules/libraries/math",
		"src/modules/libraries/calendar",
		"src/modules/demonstrations/calendar_fixed",
		"src/modules/demonstrations/calendar_changed",
		"src/modules/tests/store_library",
	}) {
		testing.expectf(t, formula_folder_is_native(native_mod), "%s is permanently native Formula (.fm)", native_mod)
	}
}

// formula_boot_compile_command and formula_first_module_compile_command emit
// exact release/debug flags, collections, defines, and output folders.
@(test)
formula_boot_and_module_commands_match_expected_flags :: proc(t: ^testing.T) {
	tc := Formula_Toolchain{
		compiler_path  = "/dev/formula/build/clang-optimised/formula",
		source_folder  = "/dev/formula",
		library_folder = "/dev/formula/library",
		translate_path = "/dev/formula/build/translate",
	}
	volume := Boot_Volume{path = BOOT_VOLUME, image = BOOT_IMAGE, kernel = "kernel", self_test = 3, formula_boot = true}

	release_cmd := formula_boot_compile_command(tc, volume, release = true)
	testing.expect_value(t, release_cmd[0], tc.compiler_path)
	testing.expect_value(t, release_cmd[1], "--release")
	testing.expect(t, slice.contains(release_cmd, "formula=/dev/formula/library"), "release command passes formula collection")
	testing.expect(t, slice.contains(release_cmd, "modus=build/formula/modus/library/modus"), "release command passes modus collection")
	testing.expect(t, slice.contains(release_cmd, "driver=build/formula/modus/library/driver"), "release command passes driver collection")
	testing.expect(t, slice.contains(release_cmd, "internal=build/formula/modus/library/internal"), "release command passes internal collection")
	testing.expect(t, slice.contains(release_cmd, "modulus=build/formula/modus/modulus"), "release command passes modulus collection")
	testing.expect(t, slice.contains(release_cmd, "TARGET_OS=Freestanding"), "release command sets TARGET_OS=Freestanding")
	testing.expect(t, slice.contains(release_cmd, "SELF_TEST=3"), "release command propagates SELF_TEST")
	testing.expect(t, slice.contains(release_cmd, "KERNEL_MODULE=../../../../build/modules/kernel.module"), "release command passes relative KERNEL_MODULE")
	testing.expect(t, slice.contains(release_cmd, "BOOT_IMAGE=../../../../build/boot_volume.image"), "release command passes relative BOOT_IMAGE")
	testing.expect(t, slice.contains(release_cmd, "SYSTEM_KEY=../../../../build/system_key.bin"), "release command passes relative SYSTEM_KEY")
	testing.expect_value(t, release_cmd[len(release_cmd) - 4], "--out")
	testing.expect_value(t, release_cmd[len(release_cmd) - 3], "build/boot/main")
	testing.expect_value(t, release_cmd[len(release_cmd) - 2], "build")
	testing.expect_value(t, release_cmd[len(release_cmd) - 1], FORMULA_BOOT_BUILD_FILE)

	// Debug mode omits --release; empty library_folder omits --collection formula=...
	tc_no_lib := tc
	tc_no_lib.library_folder = ""
	debug_cmd := formula_boot_compile_command(tc_no_lib, volume, release = false)
	testing.expect(t, !slice.contains(debug_cmd, "--release"), "debug command omits --release")
	testing.expect(t, !slice.contains(debug_cmd, "formula=/dev/formula/library"), "empty library_folder omits formula collection")

	// Translate command.
	tr_cmd := formula_translate_command(tc.translate_path, ".", FORMULA_MODUS_TREE_FOLDER)
	testing.expect_value(t, len(tr_cmd), 4)
	testing.expect_value(t, tr_cmd[0], tc.translate_path)
	testing.expect_value(t, tr_cmd[1], "convert")
	testing.expect_value(t, tr_cmd[2], ".")
	testing.expect_value(t, tr_cmd[3], FORMULA_MODUS_TREE_FOLDER)

	// First module command.
	mod_cmd := formula_first_module_compile_command(tc, release = true)
	testing.expect_value(t, mod_cmd[0], tc.compiler_path)
	testing.expect_value(t, mod_cmd[1], "--release")
	testing.expect(t, slice.contains(mod_cmd, "modus=build/formula/modus/library/modus"), "first module command passes modus collection")
	testing.expect_value(t, mod_cmd[len(mod_cmd) - 4], "--out")
	testing.expect_value(t, mod_cmd[len(mod_cmd) - 3], FORMULA_FIRST_MODULE_FOLDER)
	testing.expect_value(t, mod_cmd[len(mod_cmd) - 2], "build")
	testing.expect_value(t, mod_cmd[len(mod_cmd) - 1], FORMULA_FIRST_MODULE_BUILD_FILE)
}

// `build --formula-boot` and `volume <name> --formula-boot` parse valid
// combinations and refuse duplicates or invalid flags.
@(test)
formula_boot_cli_flags_parse_and_refuse_duplicates :: proc(t: ^testing.T) {
	// Refusals first.
	_, dup_problem := build_arguments_parse([]string{BUILD_FORMULA_BOOT_FLAG, BUILD_FORMULA_BOOT_FLAG})
	testing.expect(t, dup_problem != "", "duplicate --formula-boot is refused in build")

	bad_volume := [][]string {
		{BUILD_FORMULA_BOOT_FLAG},
		{"main", BUILD_FORMULA_BOOT_FLAG, BUILD_FORMULA_BOOT_FLAG},
		{"main", "speed", "none"},
		{"main", "speed", BUILD_FORMULA_BOOT_FLAG, "extra"},
	}
	for args in bad_volume {
		_, _, _, ok := volume_arguments_parse(args)
		testing.expectf(t, !ok, "`volume %v` is refused", args)
	}

	// Valid `build` combinations.
	opts, problem := build_arguments_parse([]string{BUILD_FORMULA_BOOT_FLAG})
	testing.expect_value(t, problem, "")
	testing.expect(t, opts.formula_boot, "`build --formula-boot` sets formula_boot")
	testing.expect_value(t, opts.optimization, Optimization_Mode.Speed)

	opts, problem = build_arguments_parse([]string{BUILD_FAST_FLAG, BUILD_FORMULA_BOOT_FLAG, "main", "4"})
	testing.expect_value(t, problem, "")
	testing.expect_value(t, opts, Build_Command_Options{whole = false, optimization = .None, formula_boot = true, volume_path = BOOT_VOLUME, host_processes = 4})

	// Valid `volume` combinations.
	name, opt, fb, ok := volume_arguments_parse([]string{"main", BUILD_FORMULA_BOOT_FLAG})
	testing.expect(t, ok && name == "main" && opt == .Speed && fb, "`volume main --formula-boot` parses")

	name, opt, fb, ok = volume_arguments_parse([]string{"main", "none", BUILD_FORMULA_BOOT_FLAG})
	testing.expect(t, ok && name == "main" && opt == .None && fb, "`volume main none --formula-boot` parses")

	name, opt, fb, ok = volume_arguments_parse([]string{"main", BUILD_FORMULA_BOOT_FLAG, "speed"})
	testing.expect(t, ok && name == "main" && opt == .Speed && fb, "`volume main --formula-boot speed` parses")
}

// A boot volume built with Formula has a distinct build key from the same
// volume built with Odin, so incremental builds never reuse one for the other.
@(test)
formula_boot_volume_has_distinct_build_key :: proc(t: ^testing.T) {
	root, mk_err := os.make_directory_temp("", "formula_boot_key_test_*", context.temp_allocator)
	testing.expect_value(t, mk_err, nil)
	defer os.remove_all(root)
	for name in ([]string{foundation.SOURCE_FOLDER_BOOT, foundation.SOURCE_FOLDER_RUNTIME, "resources/keys"}) {
		_ = os.make_directory_all(fmt.tprintf("%s/%s", root, name))
	}
	_ = os.write_entire_file(fmt.tprintf("%s/%s/main.odin", root, foundation.SOURCE_FOLDER_BOOT), "package boot\n\nefi_main :: proc() {}\n")
	_ = os.write_entire_file(fmt.tprintf("%s/%s", root, BOOT_PROGRAM_JUMP_SOURCE), "global jump\njump: ret\n")
	_ = os.write_entire_file(fmt.tprintf("%s/%s", root, RUNTIME_MEMORY), "global copy\ncopy: ret\n")
	_ = os.write_entire_file(fmt.tprintf("%s/%s", root, TEST_SIGNING_KEY_FILE), "00\n")

	built_files := [4]Record_Output{
		{path = BOOT_IMAGE, hash = blake3.hash(transmute([]u8)string("boot image"))},
		{path = foundation.module_path("kernel"), hash = blake3.hash(transmute([]u8)string("kernel"))},
		{path = DEBUG_IMAGE, hash = blake3.hash(transmute([]u8)string("debug image"))},
		{path = SYSTEM_KEY_FILE, hash = blake3.hash(transmute([]u8)string("system key"))},
	}
	shared := Boot_Volume_Shared_Inputs{
		settings    = []string{"host program odin: /store/odin"},
		built_files = built_files[:],
	}
	sources := []string{fmt.tprintf("%s/%s/main.odin", root, foundation.SOURCE_FOLDER_BOOT)}

	odin_volume := Boot_Volume{path = BOOT_VOLUME, image = BOOT_IMAGE, kernel = "kernel", formula_boot = false}
	formula_volume := Boot_Volume{path = BOOT_VOLUME, image = BOOT_IMAGE, kernel = "kernel", formula_boot = true}

	odin_inputs, ok1 := boot_volume_key_inputs(odin_volume, shared, sources, nil)
	formula_inputs, ok2 := boot_volume_key_inputs(formula_volume, shared, sources, nil)
	testing.expect(t, ok1 && ok2, "both Odin and Formula boot volume key inputs succeed")

	table := input_file_table_make(root, {foundation.SOURCE_FOLDER_BOOT})
	defer input_file_table_destroy(table)
	odin_key, complete1 := build_key(odin_inputs, table)
	formula_key, complete2 := build_key(formula_inputs, table)
	testing.expect(t, complete1 && complete2, "both build keys complete")
	testing.expect(t, odin_key != formula_key, "Formula boot volume key differs from Odin boot volume key")
}

// When FORMULA_SOURCE or FORMULA_BIN is set, formula_first_module_build builds
// answer.module from examples/first_module/program.fm, passes module.validate,
// and exposes one callable export `answer` returning Integer (with entry_export == 0).
@(test)
formula_first_module_builds_and_validates_when_toolchain_present :: proc(t: ^testing.T) {
	if os.get_env(FORMULA_SOURCE_ENV, context.temp_allocator) == "" && os.get_env(FORMULA_BIN_ENV, context.temp_allocator) == "" {
		return
	}
	tc, problem := formula_toolchain_find()
	testing.expect_value(t, problem, "")
	if problem != "" {
		return
	}
	bytes, ok := formula_first_module_build(tc, release = true)
	testing.expect(t, ok, "formula_first_module_build succeeds")
	if !ok {
		return
	}
	defer delete(bytes)
	testing.expect_value(t, module.validate(bytes), module.Error.None)
	head, head_err := module.header(bytes)
	testing.expect_value(t, head_err, module.Error.None)
	testing.expect_value(t, head.entry_export, u32(0))
	testing.expect_value(t, module.count(bytes, .Exports), u32(2))
	fn, fn_ok := module.function(bytes, 1)
	testing.expect(t, fn_ok, "export 1 description is readable")
	testing.expect_value(t, module.string_at(bytes, fn.name_offset, fn.name_count), FORMULA_FIRST_MODULE_EXPORT_NAME)
	testing.expect_value(t, fn.parameter_count, u8(0))
	testing.expect_value(t, fn.result, u8(module.Type.Integer))
}
