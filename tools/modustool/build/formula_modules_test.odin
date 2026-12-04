package build

import "modus:contract/blake3"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import module "modus:contract/module"
import "core:fmt"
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

	// Default full set (every eligible freestanding module under `src/modules/`).
	curated, cur_err := formula_modules_selection_parse(BUILD_FORMULA_MODULES_FLAG)
	testing.expect_value(t, cur_err, "")
	testing.expect(t, len(curated) >= 180, "full Formula set covers all freestanding modules under src/modules/")
	boot_set := formula_boot_image_module_names()
	testing.expect(t, len(boot_set) >= 150, "Formula boot image set covers every main boot-image module")
	expected_members := []string {
		// Libraries (including zero-rebase .Library modules).
		"math", "calendar", "calendar_fixed", "calendar_changed", "ghostty_vt", "cryptography",
		"drawing", "text_rendering", "store_library", "store_importer",
		// Inter-module import, multi-import, GUI, asm, and wired record-stream modules.
		"test_callee", "test_caller", "agenda", "imports", "clock", "wired_reader", "wired_writer",
		"fault_ring", "debugged", "extended_state", "return_fault", "gears",
		// System services (including compositor, root, console, storage, network, terminal, unlock, c_compiler).
		"root", "compositor", "console", "storage", "network", "terminal", "unlock", "c_compiler",
		"entropy", "date", "start_policy", "block", "input", "wiring", "devices", "principals", "usb_hid",
		// Applications (all 6 including doom).
		"assistant", "code", "doom", "files", "grants", "notes",
	}
	for name in expected_members {
		testing.expectf(t, slice.contains(curated, name), "full Formula set includes %s", name)
	}

	// Explicit comma list combined with `--fast`, `--formula-boot`, volume, and workers.
	opts, problem := build_arguments_parse([]string{BUILD_FAST_FLAG, BUILD_FORMULA_BOOT_FLAG, "--formula-modules=math,calendar_fixed", "main", "4"})
	testing.expect_value(t, problem, "")
	testing.expect_value(t, opts, Build_Command_Options{
		whole                = false,
		optimization         = .None,
		formula_boot         = true,
		formula_modules      = true,
		formula_modules_spec = "math,calendar_fixed",
		volume_path          = BOOT_VOLUME,
		host_processes       = 4,
	})
}

// Eligibility validation accepts every freestanding module under `src/modules/`
// (including `.Library`, C outside-source, and `.asm` modules) and refuses
// unknown names, kernel modules, and Hex0 seeds.
@(test)
formula_modules_validate_curated_and_refusals :: proc(t: ^testing.T) {
	testing.expect_value(t, formula_modules_validate(formula_verified_module_names()), "")

	// Object-linked detection distinguishes C/.asm modules from pure Odin modules.
	if c_desc, found := formula_module_description_find("c_compiler"); found {
		testing.expect(t, formula_module_needs_object_link(c_desc), "c_compiler uses object-linked Formula path")
	}
	if doom_desc, found := formula_module_description_find("doom"); found {
		testing.expect(t, formula_module_needs_object_link(doom_desc), "doom uses object-linked Formula path")
	}
	if fr_desc, found := formula_module_description_find("fault_ring"); found {
		testing.expect(t, formula_module_needs_object_link(fr_desc), "fault_ring uses object-linked Formula path")
	}
	if math_desc, found := formula_module_description_find("math"); found {
		testing.expect(t, !formula_module_needs_object_link(math_desc), "math uses direct Formula module_image path")
	}

	refused_names := []string {
		"does_not_exist_module",
		"kernel",
		"hex0",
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
	cmd := formula_module_compile_command(tc, "math", release = true, defines = {"DRAWING_THROUGH_MODULE=true"})
	testing.expect_value(t, cmd[0], tc.compiler_path)
	testing.expect_value(t, cmd[1], "--release")
	testing.expect(t, slice.contains(cmd, "formula=/dev/formula/library"), "command passes formula collection")
	testing.expect(t, slice.contains(cmd, "modus=build/formula/modus/library/modus"), "command passes modus collection")
	testing.expect(t, slice.contains(cmd, "TARGET_OS=Freestanding"), "command sets TARGET_OS=Freestanding")
	testing.expect(t, slice.contains(cmd, "DRAWING_THROUGH_MODULE=true"), "command propagates module defines")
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

	// System service wiring: `date` emits runtime asm bindings, `code_add` fact
	// key extraction, SplitMix64 mixing, and `own_hash` lookup.
	if date_desc, date_found := formula_module_description_find("date"); date_found {
		date_src, dok := describe_package_for_target(date_desc.source, date_desc.target, false)
		testing.expect(t, dok, "date package describes cleanly")
		date_src.about = date_desc.about
		date_src.category, _ = foundation.module_category_of_row(date_desc)
		date_sources, sok := formula_module_sources_collect(date_desc.source)
		testing.expect(t, sok && len(date_sources) > 0, "date sources collect without Odin")
		if sok {
			date_facts, fok := facts_of_sources(date_sources)
			testing.expect(t, fok && len(date_facts) > 0, "date facts extract from sources")
			if fok {
				_ = facts_merge(&date_src, date_facts)
			}
			date_fm, dfm_ok := formula_module_build_source(date_desc, date_src, nil, nil, true, {pages = 100, processes = 1, threads = 1})
			testing.expect(t, dfm_ok, "build.fm generates cleanly for system service date")
			testing.expect(t, strings.contains(date_fm, `compiler.code_add(w,`), "date build.fm injects fact typeid table via code_add")
			testing.expect(t, strings.contains(date_fm, `formula_fact_key_mix(`), "date build.fm mixes Formula fact keys")
			testing.expect(t, strings.contains(date_fm, `compiler.global_place(w, "own_hash")`), "date build.fm resolves own_hash")
			testing.expect(t, strings.contains(date_fm, `name = "system_enter"`), "date build.fm includes system_enter binding")
			testing.expect(t, strings.contains(date_fm, `name = "port_read_8"`), "date build.fm includes port_read_8 binding")
		}
	}

	// Record-stream wiring: `wired_writer` resolves its `numbers` Record_Output global.
	if ww_desc, ww_found := formula_module_description_find("wired_writer"); ww_found {
		ww_src, wok := describe_package_for_target(ww_desc.source, ww_desc.target, false)
		testing.expect(t, wok, "wired_writer describes cleanly")
		ww_src.about = ww_desc.about
		ww_src.category, _ = foundation.module_category_of_row(ww_desc)
		if ww_sources, sok := formula_module_sources_collect(ww_desc.source); sok {
			outs, ins, rok := record_streams_of_sources(ww_desc.source, ww_sources)
			testing.expect(t, rok && len(outs) == 1 && len(ins) == 0, "wired_writer declares 1 record output")
			if rok {
				_ = record_streams_merge(&ww_src, outs, ins)
			}
			ww_fm, wfm_ok := formula_module_build_source(ww_desc, ww_src, nil, nil, true, {pages = 100, processes = 1, threads = 1})
			testing.expect(t, wfm_ok, "build.fm generates cleanly for wired_writer")
			testing.expect(t, strings.contains(ww_fm, `compiler.global_place(w, "numbers")`), "wired_writer resolves numbers record output")
		}
	}

	// Object-linked build source wiring: `c_compiler` emits `formula:elf` `write_object`.
	if cc_desc, cc_found := formula_module_description_find("c_compiler"); cc_found {
		cc_src, ccok := describe_package_for_target(cc_desc.source, cc_desc.target, false)
		testing.expect(t, ccok, "c_compiler describes cleanly")
		cc_fm, cfm_ok := formula_module_object_build_source(cc_desc, cc_src)
		testing.expect(t, cfm_ok, "object build.fm generates cleanly for c_compiler")
		testing.expect(t, strings.contains(cc_fm, `import "formula:elf"`), "object build.fm imports formula:elf")
		testing.expect(t, strings.contains(cc_fm, `elf.write_object(w, "c_compiler.o")`), "object build.fm writes ET_REL .o")
	}

	// Shadowed support-package fact filtering keeps own-module facts and drops
	// conflicting support-package facts (such as compositor vs display.Surface_Not_Mapped).
	if comp_desc, comp_found := formula_module_description_find("compositor"); comp_found {
		if comp_sources, sok := formula_module_sources_collect(comp_desc.source); sok {
			if raw_facts, fok := facts_of_sources(comp_sources); fok {
				filtered := formula_facts_filter_shadowed(comp_desc.source, raw_facts)
				testing.expect(t, len(filtered) > 0 && len(filtered) < len(raw_facts), "compositor drops shadowed display.Surface_Not_Mapped fact")
			}
		}
	}

	// Procedure range parser rejects out-of-range or malformed lines.
	parsed := formula_module_procs_parse("0 64 gcd\n64 32 power\nbad line\n99999 10 oob\n", 4096)
	testing.expect_value(t, len(parsed), 2)
	if len(parsed) == 2 {
		testing.expect_value(t, parsed[0], Debug_Procedure{start = 0, size = 64, name = "gcd"})
		testing.expect_value(t, parsed[1], Debug_Procedure{start = 64, size = 32, name = "power"})
	}
}

// When FORMULA_SOURCE or FORMULA_BIN is set, compile a representative cross-section
// of real Modus modules in topological parallel waves with Formula — covering pure
// `.Callable`, zero-rebase `.Library` (`store_library`, `text_rendering`, `drawing`),
// `.Process` system services (`date`, `wired_writer`), multi-import (`imports`,
// `store_importer`), and object-linked C/asm (`c_compiler`, `debugged`) — validate
// every header/export/floor, load them through Modus's own loader on the host, and
// execute their real exported x86-64 procedures.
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

	sample_names := []string {
		"math",
		"calendar",
		"calendar_fixed",
		"calendar_changed",
		"ghostty_vt",
		"cryptography",
		"store_library",
		"text_rendering",
		"drawing",
		"test_callee",
		"test_caller",
		"agenda",
		"store_importer",
		"imports",
		"date",
		"wired_writer",
		"debugged",
		"c_compiler",
	}
	results, build_ok := formula_modules_build_parallel(tc, sample_names, release = true, allocator = context.temp_allocator)
	testing.expect(t, build_ok, "Formula compiles representative real Modus modules across every category")
	if !build_ok {
		return
	}
	built_bytes := make(map[string][]u8, len(results), context.temp_allocator)
	for res in results {
		testing.expect_value(t, module.validate(res.module_bytes), module.Error.None)
		built_bytes[res.name] = res.module_bytes
	}
	// All three `.Library` modules have zero rebases and pass `module_is_a_library_check`.
	for lib_name in ([?]string{"store_library", "text_rendering", "drawing"}) {
		testing.expectf(t, module.count(built_bytes[lib_name], .Rebases) == 0, "Formula library module %s has 0 rebases", lib_name)
		testing.expectf(t, module_is_a_library_check(lib_name, built_bytes[lib_name]), "Formula library module %s passes library check", lib_name)
	}

	// Execute Formula-compiled zero-rebase `.Library` module `store_library` on host.
	if sl_mod, sl_ok := load_module_bytes_on_host("store_library", built_bytes["store_library"], nil); sl_ok {
		if addr, ok := module.export_address(sl_mod.file, uintptr(raw_data(sl_mod.memory)), 1); ok {
			triple_fn := cast(proc "c" (v: i64) -> i64)rawptr(addr)
			testing.expect_value(t, triple_fn(14), i64(42))
		}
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

	// Execute Formula-compiled `agenda` calling Formula-compiled `calendar` via import slot.
	if cal_mod, cal_ok := load_module_bytes_on_host("calendar", built_bytes["calendar"], nil); cal_ok {
		if agenda_mod, ag_ok := load_module_bytes_on_host("agenda", built_bytes["agenda"], {cal_mod}); ag_ok {
			if addr, ok := module.export_address(agenda_mod.file, uintptr(raw_data(agenda_mod.memory)), 1); ok {
				year_days := cast(proc "c" (year: i64) -> i64)rawptr(addr)
				testing.expect_value(t, year_days(2000), i64(365))
			}
		}
	}

	// Execute Formula-compiled `cryptography` SHA-256 export on the host.
	if crypto_mod, cr_ok := load_module_bytes_on_host("cryptography", built_bytes["cryptography"], nil); cr_ok {
		for idx in 1 ..< module.count(crypto_mod.file, .Exports) {
			if module_export_name(crypto_mod.file, idx) == "sha256" {
				if addr, ok := module.export_address(crypto_mod.file, uintptr(raw_data(crypto_mod.memory)), idx); ok {
					sha256_fn := cast(proc "c" (text: ^string, out: ^[]u8) -> i64)rawptr(addr)
					msg := "abc"
					digest: [32]u8
					slice_out := digest[:]
					testing.expect_value(t, sha256_fn(&msg, &slice_out), i64(32))
					testing.expect_value(t, digest[0], u8(0xba))
					testing.expect_value(t, digest[1], u8(0x78))
					testing.expect_value(t, digest[31], u8(0xad))
				}
				break
			}
		}
	}
}

// formula_module_sources_collect reads native `.fm` modules directly and
// transitively follows imports into still-`.odin` contract packages.
@(test)
formula_modules_collect_mixes_native_fm_and_odin_imports :: proc(t: ^testing.T) {
	sources, ok := formula_module_sources_collect("src/modules/libraries/math")
	testing.expect(t, ok, "formula_module_sources_collect succeeds on native .fm math module")
	has_math_fm := false
	has_contract_odin := false
	for src in sources {
		if src.path == "src/modules/libraries/math/math.fm" {
			has_math_fm = true
		}
		if strings.has_prefix(src.path, "src/library/modus/contract/call_outcome/") && strings.has_suffix(src.path, ".odin") {
			has_contract_odin = true
		}
	}
	testing.expect(t, has_math_fm, "collected native src/modules/libraries/math/math.fm")
	testing.expect(t, has_contract_odin, "transitively collected still-.odin call_outcome contract")
}

// Incremental BLAKE3 Formula build stamps:
//   (a) second check with identical inputs and intact outputs is a cache hit,
//   (b) editing a source byte, `module.lex`, an imported library byte, or
//       corrupting/deleting an output causes an immediate cache miss,
//   (c) changing `defines`, `release`, or `with_debug` invalidates the stamp,
//   (d) `--clean` parses as a whole build and refuses duplicates.
@(test)
formula_module_incremental_stamp_hit_and_invalidations :: proc(t: ^testing.T) {
	// `--clean` CLI parsing and duplicate refusals.
	clean_opts, clean_err := build_arguments_parse([]string{BUILD_CLEAN_FLAG})
	testing.expect_value(t, clean_err, "")
	testing.expect(t, clean_opts.whole, "`--clean` enables whole rebuild")
	_, dup_clean := build_arguments_parse([]string{BUILD_CLEAN_FLAG, BUILD_CLEAN_FLAG})
	testing.expect(t, dup_clean != "", "duplicate `--clean` is refused")
	_, mixed_clean := build_arguments_parse([]string{"whole", BUILD_CLEAN_FLAG})
	testing.expect(t, mixed_clean != "", "`whole` combined with `--clean` is refused")

	// Stamp parser refuses empty, wrong header, missing key, or truncated hash.
	zero_hex := hash_as_hexadecimal(blake3.hash(nil))
	bad_stamps := []string{
		"",
		fmt.tprintf("wrong header\nkey %s\noutput %s a\n", zero_hex, zero_hex),
		FORMULA_BUILD_STAMP_FIRST_LINE + "\n",
		fmt.tprintf("%s\nkey deadbeef\noutput %s a\n", FORMULA_BUILD_STAMP_FIRST_LINE, zero_hex),
		fmt.tprintf("%s\nkey %s\nunknown field\n", FORMULA_BUILD_STAMP_FIRST_LINE, zero_hex),
	}
	for bad in bad_stamps {
		_, parsed := formula_build_stamp_parse(bad)
		testing.expect(t, !parsed, "damaged formula build stamp is refused")
	}

	root, tmp_err := os.make_directory_temp("", "modus_fm_stamp_*", context.temp_allocator)
	testing.expect_value(t, tmp_err, nil)
	if tmp_err != nil {
		return
	}
	defer _ = os.remove_all(root)

	lib_dir := fmt.tprintf("%s/lib", root)
	mod_dir := fmt.tprintf("%s/mod", root)
	out_dir := fmt.tprintf("%s/out", root)
	testing.expect_value(t, os.make_directory_all(lib_dir), nil)
	testing.expect_value(t, os.make_directory_all(mod_dir), nil)
	testing.expect_value(t, os.make_directory_all(out_dir), nil)

	lib_file := fmt.tprintf("%s/helper.fm", lib_dir)
	mod_file := fmt.tprintf("%s/main.fm", mod_dir)
	lex_file := fmt.tprintf("%s/module.lex", mod_dir)
	testing.expect_value(t, os.write_entire_file(lib_file, "module helper\nVALUE :: 41\n"), nil)
	testing.expect_value(t, os.write_entire_file(mod_file, "module sample\nimport \"../lib\"\nanswer :: proc() -> int { return lib.VALUE + 1 }\n"), nil)
	testing.expect_value(t, os.write_entire_file(lex_file, "{ name = \"sample\", about = \"Sample\", form = .Callable }\n"), nil)

	mod_out := fmt.tprintf("%s/sample.module", out_dir)
	dbg_out := fmt.tprintf("%s/sample.debug", out_dir)
	rf_out := fmt.tprintf("%s/reached_facts.list", out_dir)
	stamp_path := fmt.tprintf("%s/%s", out_dir, FORMULA_BUILD_STAMP_FILE_NAME)
	testing.expect_value(t, os.write_entire_file(mod_out, "FAKE_MODULE_BYTES"), nil)
	testing.expect_value(t, os.write_entire_file(dbg_out, "FAKE_DEBUG_BYTES"), nil)
	testing.expect_value(t, os.write_entire_file(rf_out, ""), nil)
	required := []string{mod_out, dbg_out, rf_out}

	make_cache :: proc(root_dir: string) -> Formula_Stamp_Cache {
		tbl := new(Input_File_Table)
		tbl.root = strings.clone(root_dir)
		cache := Formula_Stamp_Cache{
			table               = tbl,
			owns_table          = true,
			tool_identity       = blake3.hash(transmute([]u8)string("tool-v1")),
			folder_scans        = make(map[string]Formula_Folder_Scan),
			built_module_hashes = make(map[string]blake3.Hash),
			toolchain_id = Formula_Toolchain_Identity{
				compiler_path    = strings.clone("/bin/formula"),
				compiler_version = strings.clone("formula 0.3.0"),
				compiler_hash    = blake3.hash(transmute([]u8)string("compiler-bin-v1")),
				library_hash     = blake3.hash(transmute([]u8)string("formula-lib-v1")),
				valid            = true,
			},
		}
		return cache
	}

	desc := foundation.Module_Description{
		name   = "sample",
		source = mod_dir,
		about  = "Sample",
		form   = .Callable,
		target = .Freestanding,
	}

	// (a) Initial stamp write -> immediate second check is a cache hit.
	cache1 := make_cache(root)
	key1, ok1 := formula_module_stamp_key(&cache1, desc, release = true, with_debug = true)
	formula_stamp_cache_destroy(&cache1)
	testing.expect(t, ok1, "initial formula stamp key computes cleanly")
	_, wrote := formula_build_stamp_write(stamp_path, key1, required)
	testing.expect(t, wrote, "formula build stamp writes cleanly")

	cache2 := make_cache(root)
	key2, ok2 := formula_module_stamp_key(&cache2, desc, release = true, with_debug = true)
	formula_stamp_cache_destroy(&cache2)
	testing.expect(t, ok2 && key2 == key1, "unchanged inputs yield identical BLAKE3 stamp key")
	hit, _, _, why := formula_module_stamp_verify_outputs(stamp_path, key2, required, mod_out)
	testing.expectf(t, hit, "second check is a cache hit (reason=%s)", why)

	// (b1) Editing 1 byte in module source causes a cache miss.
	testing.expect_value(t, os.write_entire_file(mod_file, "module sample\nimport \"../lib\"\nanswer :: proc() -> int { return lib.VALUE + 2 }\n"), nil)
	cache3 := make_cache(root)
	key_src_edit, ok3 := formula_module_stamp_key(&cache3, desc, release = true, with_debug = true)
	formula_stamp_cache_destroy(&cache3)
	testing.expect(t, ok3 && key_src_edit != key1, "editing a module source byte changes stamp key")
	hit_src, _, _, _ := formula_module_stamp_verify_outputs(stamp_path, key_src_edit, required, mod_out)
	testing.expect(t, !hit_src, "source byte edit causes a cache miss")
	// Restore module source.
	testing.expect_value(t, os.write_entire_file(mod_file, "module sample\nimport \"../lib\"\nanswer :: proc() -> int { return lib.VALUE + 1 }\n"), nil)

	// (b2) Editing 1 byte in a transitively imported library file causes a cache miss.
	testing.expect_value(t, os.write_entire_file(lib_file, "module helper\nVALUE :: 42\n"), nil)
	cache4 := make_cache(root)
	key_lib_edit, ok4 := formula_module_stamp_key(&cache4, desc, release = true, with_debug = true)
	formula_stamp_cache_destroy(&cache4)
	testing.expect(t, ok4 && key_lib_edit != key1, "editing an imported library byte changes stamp key")
	hit_lib, _, _, _ := formula_module_stamp_verify_outputs(stamp_path, key_lib_edit, required, mod_out)
	testing.expect(t, !hit_lib, "imported library byte edit causes a cache miss")
	// Restore library source.
	testing.expect_value(t, os.write_entire_file(lib_file, "module helper\nVALUE :: 41\n"), nil)

	// (b3) Editing module.lex invalidates the stamp.
	testing.expect_value(t, os.write_entire_file(lex_file, "{ name = \"sample\", about = \"Sample v2\", form = .Callable }\n"), nil)
	cache5 := make_cache(root)
	key_lex_edit, ok5 := formula_module_stamp_key(&cache5, desc, release = true, with_debug = true)
	formula_stamp_cache_destroy(&cache5)
	testing.expect(t, ok5 && key_lex_edit != key1, "editing module.lex changes stamp key")
	testing.expect_value(t, os.write_entire_file(lex_file, "{ name = \"sample\", about = \"Sample\", form = .Callable }\n"), nil)

	// (c) Changing defines or release flag invalidates the stamp.
	cache6 := make_cache(root)
	key_debug_mode, ok6 := formula_module_stamp_key(&cache6, desc, release = false, with_debug = true)
	desc_defined := desc
	desc_defined.defines = {"EXTRA_FLAG=true"}
	key_defined, ok7 := formula_module_stamp_key(&cache6, desc_defined, release = true, with_debug = true)
	key_no_dbg, ok8 := formula_module_stamp_key(&cache6, desc, release = true, with_debug = false)
	formula_stamp_cache_destroy(&cache6)
	testing.expect(t, ok6 && key_debug_mode != key1, "switching release -> debug changes stamp key")
	testing.expect(t, ok7 && key_defined != key1, "adding a define changes stamp key")
	testing.expect(t, ok8 && key_no_dbg != key1, "switching debug_information flag changes stamp key")

	// (d) Corrupting or deleting an output file causes an immediate cache miss.
	testing.expect_value(t, os.write_entire_file(dbg_out, "CORRUPTED_DEBUG"), nil)
	hit_corrupt, _, _, _ := formula_module_stamp_verify_outputs(stamp_path, key1, required, mod_out)
	testing.expect(t, !hit_corrupt, "mutating .debug output invalidates stamp")
	testing.expect_value(t, os.remove(dbg_out), nil)
	hit_missing, _, _, _ := formula_module_stamp_verify_outputs(stamp_path, key1, required, mod_out)
	testing.expect(t, !hit_missing, "deleting .debug output invalidates stamp")
}

// End-to-end Formula toolchain test: verifies `formula_toolchain_identity_compute`
// and real module stamp consistency on `calendar` when `FORMULA_BIN` or
// `FORMULA_SOURCE` is available.
@(test)
formula_module_real_toolchain_stamp_cache_when_present :: proc(t: ^testing.T) {
	if os.get_env(FORMULA_SOURCE_ENV, context.temp_allocator) == "" && os.get_env(FORMULA_BIN_ENV, context.temp_allocator) == "" {
		return
	}
	tc, problem := formula_toolchain_find()
	testing.expect_value(t, problem, "")
	if problem != "" {
		return
	}
	cal_desc, found := formula_module_description_find("calendar")
	testing.expect(t, found, "calendar module exists")
	if !found {
		return
	}
	cache := formula_stamp_cache_init(tc)
	defer formula_stamp_cache_destroy(&cache)
	testing.expect(t, cache.toolchain_id.valid, "formula toolchain identity computes cleanly")
	testing.expect(t, strings.contains(cache.toolchain_id.compiler_version, "formula"), "formula --version captured")

	key_rel, ok_rel := formula_module_stamp_key(&cache, cal_desc, release = true, with_debug = true)
	key_rel2, ok_rel2 := formula_module_stamp_key(&cache, cal_desc, release = true, with_debug = true)
	key_dbg, ok_dbg := formula_module_stamp_key(&cache, cal_desc, release = false, with_debug = true)
	key_def, ok_def := formula_module_stamp_key(&cache, cal_desc, release = true, with_debug = true, extra_defines = {"TEST_CACHE_FLAG=1"})
	testing.expect(t, ok_rel && ok_rel2 && key_rel == key_rel2, "real calendar stamp key is deterministic")
	testing.expect(t, ok_dbg && key_dbg != key_rel, "real calendar stamp key changes with release flag")
	testing.expect(t, ok_def && key_def != key_rel, "real calendar stamp key changes with extra define")

	// Compile calendar once, write outputs + stamp into an isolated temp dir,
	// verify second check is a cache hit and flag change is a cache miss.
	res, built_ok := formula_module_build_to_bytes(tc, cal_desc, nil, release = true, allocator = context.temp_allocator)
	testing.expect(t, built_ok, "calendar compiles with Formula")
	if !built_ok {
		return
	}
	tmp_dir, tmp_err := os.make_directory_temp("", "modus_fm_real_stamp_*", context.temp_allocator)
	testing.expect_value(t, tmp_err, nil)
	if tmp_err != nil {
		return
	}
	defer _ = os.remove_all(tmp_dir)

	mod_path := fmt.tprintf("%s/calendar.module", tmp_dir)
	dbg_path := fmt.tprintf("%s/calendar.debug", tmp_dir)
	rf_path := fmt.tprintf("%s/reached_facts.list", tmp_dir)
	stamp_path := fmt.tprintf("%s/%s", tmp_dir, FORMULA_BUILD_STAMP_FILE_NAME)
	testing.expect_value(t, os.write_entire_file(mod_path, res.module_bytes), nil)
	testing.expect_value(t, os.write_entire_file(dbg_path, "dbg"), nil)
	testing.expect_value(t, os.write_entire_file(rf_path, ""), nil)
	required := []string{mod_path, dbg_path, rf_path}
	_, wrote := formula_build_stamp_write(stamp_path, key_rel, required)
	testing.expect(t, wrote, "real calendar stamp writes cleanly")

	hit, _, _, why := formula_module_stamp_verify_outputs(stamp_path, key_rel2, required, mod_path)
	testing.expectf(t, hit, "second check on real calendar is a cache hit (reason=%s)", why)
	miss_dbg, _, _, _ := formula_module_stamp_verify_outputs(stamp_path, key_dbg, required, mod_path)
	testing.expect(t, !miss_dbg, "release->debug change misses real calendar stamp")
	miss_def, _, _, _ := formula_module_stamp_verify_outputs(stamp_path, key_def, required, mod_path)
	testing.expect(t, !miss_def, "define change misses real calendar stamp")
}
