package build

import "modus:contract/call_outcome"
import "modus:contract/errors"
import module "modus:contract/module"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "modustool:foundation"

// `--formula-modules` and `--formula-modules=<comma-list>` parse valid module
// selections and refuse empty lists, duplicates, whitespace, or repeated flags.
@(test)
formula_modules_cli_parsing_and_refusals :: proc(t: ^testing.T) {
	// Refusals first.
	bad_flags := []string {
		"--formula-modules=",
		"--formula-modules=,",
		"--formula-modules=math,",
		"--formula-modules=,math",
		"--formula-modules=math,,calendar",
		"--formula-modules=math,math",
		"--formula-modules= math",
		"--formula-modules=math ",
	}
	for flag in bad_flags {
		_, problem := formula_modules_selection_parse(flag)
		testing.expectf(t, problem != "", "`%s` is refused", flag)
	}

	_, dup_problem := build_arguments_parse([]string{BUILD_FORMULA_MODULES_FLAG, BUILD_FORMULA_MODULES_FLAG})
	testing.expect(t, dup_problem != "", "duplicate `--formula-modules` is refused")

	_, dup_mixed := build_arguments_parse([]string{BUILD_FORMULA_MODULES_FLAG, "--formula-modules=math"})
	testing.expect(t, dup_mixed != "", "mixed duplicate `--formula-modules` is refused")

	// Default curated set.
	curated, cur_err := formula_modules_selection_parse(BUILD_FORMULA_MODULES_FLAG)
	testing.expect_value(t, cur_err, "")
	testing.expect(t, len(curated) == len(FORMULA_VERIFIED_MODULES), "curated set matches FORMULA_VERIFIED_MODULES")
	testing.expect(t, slice.contains(curated, "math"), "curated set includes math")
	testing.expect(t, slice.contains(curated, "calendar_fixed"), "curated set includes calendar_fixed")
	testing.expect(t, slice.contains(curated, "test_callee"), "curated set includes test_callee")
	testing.expect(t, slice.contains(curated, "test_caller"), "curated set includes test_caller")

	// Explicit comma list combined with `--fast`, `--formula-boot`, volume, and workers.
	opts, problem := build_arguments_parse([]string{BUILD_FAST_FLAG, BUILD_FORMULA_BOOT_FLAG, "--formula-modules=math,calendar_fixed", "main", "4"})
	testing.expect_value(t, problem, "")
	testing.expect_value(t, opts, Build_Command_Options{
		whole                = false,
		optimization         = .None,
		formula_boot         = true,
		formula_modules_spec = "math,calendar_fixed",
		volume_path          = BOOT_VOLUME,
		host_processes       = 4,
	})
}

// Eligibility validation accepts every curated real Modus module and refuses
// unknown names, kernel modules, library modules, Hex0 seeds, and C modules.
@(test)
formula_modules_validate_curated_and_refusals :: proc(t: ^testing.T) {
	testing.expect_value(t, formula_modules_validate(formula_verified_module_names()), "")

	refused_names := []string {
		"does_not_exist_module",
		"kernel",
		"text_rendering",
		"store_library",
		"c_compiler",
	}
	for name in refused_names {
		problem := formula_modules_validate([]string{name})
		testing.expectf(t, problem != "", "module `%s` is refused by Formula eligibility validation", name)
	}
}

// `formula_module_compile_command` and `formula_module_build_source` emit exact
// collections, freestanding target defines, `formula:module_image` wiring,
// export resolution, and procedure range output.
@(test)
formula_module_command_and_build_source_wiring :: proc(t: ^testing.T) {
	tc := Formula_Toolchain{
		compiler_path  = "/dev/formula/build/clang-optimised/formula",
		source_folder  = "/dev/formula",
		library_folder = "/dev/formula/library",
		translate_path = "/dev/formula/build/translate",
	}
	cmd := formula_module_compile_command(tc, "math", release = true)
	testing.expect_value(t, cmd[0], tc.compiler_path)
	testing.expect_value(t, cmd[1], "--release")
	testing.expect(t, slice.contains(cmd, "formula=/dev/formula/library"), "command passes formula collection")
	testing.expect(t, slice.contains(cmd, "modus=build/formula/modus/library/modus"), "command passes modus collection")
	testing.expect(t, slice.contains(cmd, "TARGET_OS=Freestanding"), "command sets TARGET_OS=Freestanding")
	testing.expect_value(t, cmd[len(cmd) - 4], "--out")
	testing.expect_value(t, cmd[len(cmd) - 3], formula_module_folder("math"))
	testing.expect_value(t, cmd[len(cmd) - 2], "build")
	testing.expect_value(t, cmd[len(cmd) - 1], formula_module_build_file("math"))

	math_desc, found := formula_module_description_find("math")
	testing.expect(t, found, "math module description exists")
	if !found {
		return
	}
	src_desc, ok := describe_package_for_target(math_desc.source, math_desc.target, false)
	testing.expect(t, ok, "math package describes cleanly")
	src_desc.about = math_desc.about
	src_desc.category, _ = foundation.module_category_of_row(math_desc)

	build_fm, fm_ok := formula_module_build_source(math_desc, src_desc, nil, nil, false, {})
	testing.expect(t, fm_ok, "build.fm generates cleanly for math")
	testing.expect(t, strings.contains(build_fm, `import "formula:module_image"`), "build.fm imports formula:module_image")
	testing.expect(t, strings.contains(build_fm, `import writer "modus:contract/module_file_writer"`), "build.fm imports module_file_writer")
	testing.expect(t, strings.contains(build_fm, `compiler.workspace_compile(w, "modules/libraries/math")`), "build.fm targets translated math package")
	testing.expect(t, strings.contains(build_fm, `compiler.procedure_place(w, "gcd")`), "build.fm resolves gcd export")
	testing.expect(t, strings.contains(build_fm, `compiler.procedure_place(w, "roman")`), "build.fm resolves roman export")
	testing.expect(t, strings.contains(build_fm, `module.validate(file) == .None`), "build.fm validates emitted module bytes")
	testing.expect(t, strings.contains(build_fm, `compiler.output_write("math.module"`), "build.fm writes math.module")

	// Procedure range parser rejects out-of-range or malformed lines.
	parsed := formula_module_procs_parse("0 64 gcd\n64 32 power\nbad line\n99999 10 oob\n", 4096)
	testing.expect_value(t, len(parsed), 2)
	if len(parsed) == 2 {
		testing.expect_value(t, parsed[0], Debug_Procedure{start = 0, size = 64, name = "gcd"})
		testing.expect_value(t, parsed[1], Debug_Procedure{start = 64, size = 32, name = "power"})
	}
}

// When FORMULA_SOURCE or FORMULA_BIN is set, compile ALL 8 curated real Modus
// modules with Formula (zero Odin/LLVM!), validate every header/export/floor,
// load them through Modus's own loader on the host, and execute their real
// exported x86-64 procedures (including error records, string slices, rebases,
// writable globals, and inter-module import slots).
@(test)
formula_real_modules_compile_validate_and_execute_when_toolchain_present :: proc(t: ^testing.T) {
	if os.get_env(FORMULA_SOURCE_ENV, context.temp_allocator) == "" && os.get_env(FORMULA_BIN_ENV, context.temp_allocator) == "" {
		return
	}
	tc, problem := formula_toolchain_find()
	testing.expect_value(t, problem, "")
	if problem != "" {
		return
	}

	built_bytes := make(map[string][]u8, allocator = context.temp_allocator)
	for name in FORMULA_VERIFIED_MODULES {
		desc, found := formula_module_description_find(name)
		testing.expectf(t, found, "curated module %s exists", name)
		if !found {
			return
		}
		res, ok := formula_module_build_to_bytes(tc, desc, built_bytes, release = true, allocator = context.temp_allocator)
		testing.expectf(t, ok, "Formula compiles real Modus module %s", name)
		if !ok {
			return
		}
		testing.expect_value(t, module.validate(res.module_bytes), module.Error.None)
		built_bytes[name] = res.module_bytes
	}

	// Execute real Formula-compiled `math` exports on the host.
	math_mod, math_loaded := load_module_bytes_on_host("math", built_bytes["math"], nil)
	testing.expect(t, math_loaded, "Formula math.module loads on host")
	if math_loaded {
		export_addr :: proc(mod: Host_Module, wanted: string) -> (uintptr, bool) {
			for idx in 1 ..< module.count(mod.file, .Exports) {
				if module_export_name(mod.file, idx) == wanted {
					return module.export_address(mod.file, uintptr(raw_data(mod.memory)), idx)
				}
			}
			return 0, false
		}
		if addr, ok := export_addr(math_mod, "gcd"); ok {
			fn := cast(proc "c" (a, b: i64, err: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64))rawptr(addr)
			err: errors.Error_Record
			out, val := fn(84, 36, &err)
			testing.expect_value(t, out, call_outcome.Call_Outcome.Succeeded)
			testing.expect_value(t, val, i64(12))
			out, val = fn(min(i64), 1, &err)
			testing.expect_value(t, out, call_outcome.Call_Outcome.Argument_Refused)
			testing.expect_value(t, err.kind, i64(errors.Kind.Too_Small))
		}
		if addr, ok := export_addr(math_mod, "power"); ok {
			fn := cast(proc "c" (base, exp: i64) -> i64)rawptr(addr)
			testing.expect_value(t, fn(2, 10), i64(1024))
		}
		if addr, ok := export_addr(math_mod, "fibonacci"); ok {
			fn := cast(proc "c" (n: i64) -> i64)rawptr(addr)
			testing.expect_value(t, fn(10), i64(55))
		}
		if addr, ok := export_addr(math_mod, "next_prime"); ok {
			fn := cast(proc "c" (from: i64, err: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64))rawptr(addr)
			err: errors.Error_Record
			out, val := fn(100, &err)
			testing.expect_value(t, out, call_outcome.Call_Outcome.Succeeded)
			testing.expect_value(t, val, i64(101))
		}
		if addr, ok := export_addr(math_mod, "number"); ok {
			fn := cast(proc "c" (text: ^string) -> i64)rawptr(addr)
			s := "-42"
			testing.expect_value(t, fn(&s), i64(-42))
		}
		if addr, ok := export_addr(math_mod, "square_root"); ok {
			fn := cast(proc "c" (v: i64, err: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64))rawptr(addr)
			err: errors.Error_Record
			out, val := fn(99, &err)
			testing.expect_value(t, out, call_outcome.Call_Outcome.Succeeded)
			testing.expect_value(t, val, i64(9))
			out, _ = fn(-4, &err)
			testing.expect_value(t, out, call_outcome.Call_Outcome.Argument_Refused)
			testing.expect_value(t, err.kind, i64(errors.Kind.Too_Small))
		}
		if addr, ok := export_addr(math_mod, "roman"); ok {
			fn := cast(proc "c" (n: i64, result: ^[]u8) -> i64)rawptr(addr)
			buf: [32]u8
			slice_buf := buf[:]
			count := fn(2026, &slice_buf)
			testing.expect_value(t, count, i64(6))
			testing.expect_value(t, string(buf[:count]), "MMXXVI")
		}
		if addr, ok := export_addr(math_mod, "reverse"); ok {
			fn := cast(proc "c" (text: ^string, result: ^[]u8) -> i64)rawptr(addr)
			src := "modus"
			buf: [16]u8
			slice_buf := buf[:]
			count := fn(&src, &slice_buf)
			testing.expect_value(t, count, i64(5))
			testing.expect_value(t, string(buf[:count]), "sudom")
		}
	}

	// Execute Formula-compiled `calendar` and `calendar_fixed` and `calendar_changed`.
	if cal_mod, ok := load_module_bytes_on_host("calendar", built_bytes["calendar"], nil); ok {
		addr, found := module.export_address(cal_mod.file, uintptr(raw_data(cal_mod.memory)), 1)
		testing.expect(t, found, "calendar export 1 exists")
		fn := cast(proc "c" (m, y: i64) -> i64)rawptr(addr)
		testing.expect_value(t, fn(2, 2000), i64(28))
	}
	if calf_mod, ok := load_module_bytes_on_host("calendar_fixed", built_bytes["calendar_fixed"], nil); ok {
		addr, found := module.export_address(calf_mod.file, uintptr(raw_data(calf_mod.memory)), 1)
		testing.expect(t, found, "calendar_fixed export 1 exists")
		fn := cast(proc "c" (m, y: i64) -> i64)rawptr(addr)
		testing.expect_value(t, fn(2, 2000), i64(29))
		testing.expect_value(t, fn(2, 1900), i64(28))
	}
	if calc_mod, ok := load_module_bytes_on_host("calendar_changed", built_bytes["calendar_changed"], nil); ok {
		addr, found := module.export_address(calc_mod.file, uintptr(raw_data(calc_mod.memory)), 1)
		testing.expect(t, found, "calendar_changed export 1 exists")
		fn := cast(proc "c" (m, y, g: i64) -> i64)rawptr(addr)
		testing.expect_value(t, fn(2, 1900, 0), i64(29))
		testing.expect_value(t, fn(2, 1900, 1), i64(28))
	}

	// Execute Formula-compiled `ghostty_vt`.
	if vt_mod, ok := load_module_bytes_on_host("ghostty_vt", built_bytes["ghostty_vt"], nil); ok {
		addr1, ok1 := module.export_address(vt_mod.file, uintptr(raw_data(vt_mod.memory)), 1)
		addr2, ok2 := module.export_address(vt_mod.file, uintptr(raw_data(vt_mod.memory)), 2)
		testing.expect(t, ok1 && ok2, "ghostty_vt exports exist")
		if ok1 && ok2 {
			err: errors.Error_Record
			arena_bytes := cast(proc "c" (cols, rows, scrollback: i64, err: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64))rawptr(addr1)
			out, bytes := arena_bytes(80, 24, 65536, &err)
			testing.expect_value(t, out, call_outcome.Call_Outcome.Succeeded)
			testing.expect_value(t, bytes, i64(80 * 24 * 16 + 65536 + 65536))

			smoke := cast(proc "c" (req: i64, err: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64))rawptr(addr2)
			smoke_out, used := smoke(64, &err)
			testing.expect_value(t, smoke_out, call_outcome.Call_Outcome.Succeeded)
			testing.expect_value(t, used, i64(64))
		}
	}

	// Execute Formula-compiled `test_callee` + `test_caller` across a real Modus import slot!
	callee_mod, callee_ok := load_module_bytes_on_host("test_callee", built_bytes["test_callee"], nil)
	testing.expect(t, callee_ok, "Formula test_callee loads on host")
	if callee_ok {
		caller_mod, caller_ok := load_module_bytes_on_host("test_caller", built_bytes["test_caller"], {callee_mod})
		testing.expect(t, caller_ok, "Formula test_caller binds to Formula test_callee via import slot")
		if caller_ok {
			head, _ := module.header(caller_mod.file)
			addr, entry_ok := module.export_address(caller_mod.file, uintptr(raw_data(caller_mod.memory)), head.entry_export)
			testing.expect(t, entry_ok, "Formula test_caller has entry export")
			if entry_ok {
				entry := cast(proc "c" (ctx: rawptr) -> i64)rawptr(addr)
				testing.expect_value(t, entry(nil), i64(MODULE_TEST_RESULT))
			}
		}
	}
}
