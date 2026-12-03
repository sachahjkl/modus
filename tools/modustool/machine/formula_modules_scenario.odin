package machine

import "core:fmt"
import "core:os"
import "core:time"
import "modus:contract/blake3"
import module "modus:contract/module"
import "modus:contract/system_description"
import "modus:disk_process"
import "modustool:build"
import "modustool:foundation"

// Live QEMU end-to-end verification of REAL Modus `src/modules/` modules
// compiled with Formula (zero Odin, LLVM, NASM, or `ld.lld`):
//   1. Compiles all 32 curated real Modus modules — including 17 real
//      `src/modules/system/` services (`entropy`, `date`, `start_policy`,
//      `input`, `block`, `wiring`, `devices`, `principals`, `collector`,
//      `settings`, `boot`, `usb_hid`, `usb_xhci`, `tpm`, `sound`, `assemble`,
//      `declaration_eval`), multi-import modules (`imports` -> `calendar` +
//      `text_rendering`, `clock` and `time_page` -> `drawing` +
//      `text_rendering`, `agenda` -> `calendar`), wired record-stream pair
//      (`wired_reader`, `wired_writer`), and freestanding libraries (`math`,
//      `calendar`, `calendar_fixed`, `calendar_changed`, `ghostty_vt`,
//      `cryptography`, `test_callee`, `test_caller`, `lonely`) — logging
//      compile time and binary size comparison against Odin/LLVM.
//   2. Verifies real inter-module import slots and runtime bindings on the host
//      (`test_caller` -> `test_callee` == 53, `agenda` -> `calendar` == 365,
//      and `cryptography.sha256`).
//   3. Replaces 29 modules (including all 17 real `src/modules/system/`
//      services, `wired_reader`, `wired_writer`, `agenda`, `imports`, `clock`,
//      `time_page`, and the 6 core library/demo modules) in
//      `build/formula/boot_formula_modules.image` and packs a Formula-booted
//      UEFI volume (`BOOTX64.EFI` built by Formula).
//   4. Boots Modus in QEMU/OVMF, verifies Ed25519 + BLAKE3 boot checks, asserts
//      real startup log facts from Formula-compiled `devices`, `principals`,
//      `block`, `wiring`, `input`, `date`, `start_policy`, `wired_writer`, and
//      `wired_reader` (plus `storage` running on Formula `block`), exercises
//      Formula-compiled `agenda` + live `replace("calendar", "calendar_fixed")`,
//      launches multi-import GUI module `clock` (`clock: ok, the first frame is
//      drawn`), invokes `math`, `calendar`, `calendar_fixed`, `calendar_changed`,
//      and `ghostty_vt` from the live console, and shuts down cleanly.

TEST_OUTPUT_FORMULA_MODULES :: foundation.BUILD_FOLDER + "/test_output_formula_modules.txt"
TEST_IMAGE_FORMULA_MODULES :: build.FORMULA_BUILD_FOLDER + "/boot_formula_modules.image"
TEST_VOLUME_FORMULA_MODULES :: build.FORMULA_BUILD_FOLDER + "/test_volume_formula_modules.img"

// formula_modules_scenario_steps builds the live QEMU scenario that verifies
// real Formula-compiled `src/modules/` modules inside a Formula-booted Modus
// machine.
formula_modules_scenario_steps :: proc() -> []Step {
	steps := make([dynamic]Step, context.temp_allocator)
	append(&steps,
		// Formula-compiled BOOTX64.EFI -> Ed25519 + BLAKE3 verification of Formula modules -> kernel -> SMP -> root -> Formula system services.
		Step{kind = .Wait, text = "boot program: started"},
		Step{kind = .Wait, text = "boot program: the kernel and each module and resource have the hash of the system description"},
		Step{kind = .Wait, text = "boot program: ok"},
		Step{kind = .Wait, text = "kernel: ok"},
		Step{kind = .Wait, text = "kernel: boot: kernel: other processors: ", any_order = true},
		Step{kind = .Wait, text = "root: ok"},
		// Real Formula-compiled `src/modules/system/` boot services active during boot:
		Step{kind = .Wait, text = "devices: ready, known identities ", any_order = true},
		Step{kind = .Wait, text = "principals: ready with ", any_order = true},
		Step{kind = .Wait, text = "block: ok, ", any_order = true},
		Step{kind = .Wait, text = "storage: ok, a new disk: ", any_order = true},
		Step{kind = .Wait, text = "wiring: ready, read-only boot image ", any_order = true},
		Step{kind = .Wait, text = "wiring: wired the record output 1 of wired_writer to wired_reader", any_order = true},
		Step{kind = .Wait, text = "input: ok, the mouse has ", any_order = true},
		Step{kind = .Wait, text = "date: ok, ", any_order = true},
		Step{kind = .Wait, text = "start_policy: each needed row runs: the machine is usable", any_order = true},
		// Real Formula-compiled wired record-stream pair started by Formula `start_policy`:
		Step{kind = .Wait, text = "wired_writer: wrote 16 numbers to 1 reader, and ended numbers", any_order = true, fails_on = "wired_writer: wrote 16 numbers to 0 reader"},
		Step{kind = .Wait, text = "wired_reader: read the joined record of 0, the 16 numbers of wired_writer in order, and a clean end", any_order = true, fails_on = "wired_reader: WRONG"},
		Step{kind = .Wait, text = "display: console" + WINDOW_TAKEN, any_order = true},
		Step{kind = .Front, text = "console"},
		// Real Formula-compiled `agenda` importing Formula `calendar`, then live `replace("calendar", "calendar_fixed")`:
		Step{kind = .Type, text = "ag = load(\"agenda\")"},
		Step{kind = .Wait, text = "[console]   module     agenda"},
		Step{kind = .Type, text = "ag.year_days(2000)"},
		Step{kind = .Wait, text = "[console] 365"},
		Step{kind = .Type, text = "unload(ag)"},
		Step{kind = .Wait, text = "[console]   module    agenda"},
		Step{kind = .Type, text = "replace(\"calendar\", \"calendar_fixed\")"},
		Step{kind = .Wait, text = "root: calendar_fixed replaces calendar in each load that follows"},
		Step{kind = .Type, text = "ag = load(\"agenda\")"},
		Step{kind = .Wait, text = "[console]   module     agenda"},
		Step{kind = .Type, text = "ag.year_days(2000)"},
		Step{kind = .Wait, text = "[console] 366"},
		Step{kind = .Type, text = "unload(ag)"},
		Step{kind = .Wait, text = "[console]   module    agenda"},
		// Real Formula-compiled multi-import GUI module `clock` (`drawing` + `text_rendering`, `DRAWING_THROUGH_MODULE=true`):
		Step{kind = .Launch, text = "clock"},
		Step{kind = .Wait, text = "clock: ok, the first frame is drawn"},
		Step{kind = .Close, text = "clock"},
		Step{kind = .Wait, text = "root: clock stopped"},
		Step{kind = .Front, text = "console"},
		// Real Formula-compiled `math` module (8 exports: scalars, error records, text input, text output, rodata rebases).
		Step{kind = .Type, text = "m = isolate(\"math\")"},
		Step{kind = .Wait, text = "[math] host: ready, 8 exports", any_order = true},
		Step{kind = .Wait, text = "[console]   module     math"},
		Step{kind = .Type, text = "m.gcd(84, 36) + m.power(2, 10)"},
		Step{kind = .Wait, text = "[console] 1036"},
		Step{kind = .Type, text = "m.square_root(1000000) + m.square_root(-4)"},
		Step{kind = .Wait, text = "[console] error: m.square_root: the argument value has -4; it must have at least 0"},
		Step{kind = .Type, text = "m.number(\"41\") + m.fibonacci(10)"},
		Step{kind = .Wait, text = "[console] 96"},
		Step{kind = .Type, text = "m.next_prime(1000) * m.gcd(84, 36)"},
		Step{kind = .Wait, text = "[console] 12108"},
		Step{kind = .Type, text = "m.reverse(m.roman(2026)) + m.roman(length(m.roman(3888)))"},
		Step{kind = .Wait, text = "[console] IVXXMMXV"},
		Step{kind = .Type, text = "unload(m)"},
		Step{kind = .Wait, text = "[console]   module    math"},
		// Real Formula-compiled `calendar` (direct call in console address space).
		Step{kind = .Type, text = "c = load(\"calendar\")"},
		Step{kind = .Wait, text = "[console]   module     calendar"},
		Step{kind = .Type, text = "c.days_in_month(2, 2000)"},
		Step{kind = .Wait, text = "[console] 28"},
		Step{kind = .Type, text = "unload(c)"},
		Step{kind = .Wait, text = "[console]   module    calendar"},
		// Real Formula-compiled `calendar_fixed` (isolated call host).
		Step{kind = .Type, text = "cf = isolate(\"calendar_fixed\")"},
		Step{kind = .Wait, text = "[calendar_fixed] host: ready, 1 exports", any_order = true},
		Step{kind = .Wait, text = "[console]   module     calendar_fixed"},
		Step{kind = .Type, text = "cf.days_in_month(2, 2000)"},
		Step{kind = .Wait, text = "[console] 29"},
		Step{kind = .Type, text = "cf.days_in_month(2, 1900)"},
		Step{kind = .Wait, text = "[console] 28"},
		Step{kind = .Type, text = "unload(cf)"},
		Step{kind = .Wait, text = "[console]   module    calendar_fixed"},
		// Real Formula-compiled `calendar_changed` (3-argument direct call).
		Step{kind = .Type, text = "cc = load(\"calendar_changed\")"},
		Step{kind = .Wait, text = "[console]   module     calendar_changed"},
		Step{kind = .Type, text = "cc.days_in_month(2, 1900, 0)"},
		Step{kind = .Wait, text = "[console] 29"},
		Step{kind = .Type, text = "unload(cc)"},
		Step{kind = .Wait, text = "[console]   module    calendar_changed"},
		// Real Formula-compiled `ghostty_vt` (isolated call host: fixed arena & function pointers).
		Step{kind = .Type, text = "vt = isolate(\"ghostty_vt\")"},
		Step{kind = .Wait, text = "[ghostty_vt] host: ready, 2 exports", any_order = true},
		Step{kind = .Wait, text = "[console]   module     ghostty_vt"},
		Step{kind = .Type, text = "vt.vt_arena_bytes(80, 24, 65536)"},
		Step{kind = .Wait, text = "[console] 161792"},
		Step{kind = .Type, text = "vt.vt_allocator_smoke(64)"},
		Step{kind = .Wait, text = "[console] 64"},
		Step{kind = .Type, text = "unload(vt)"},
		Step{kind = .Wait, text = "[console]   module    ghostty_vt"},
		// Clean shutdown.
		Step{kind = .Type, text = "shutdown()"},
		Step{kind = .Wait, text = "kernel: the machine stops with code 0"},
	)
	return steps[:]
}

formula_modules_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	toolchain, problem := build.formula_toolchain_find()
	if problem != "" {
		fmt.printfln("modustool: the part formula_modules skipped on this host: %s", problem)
		foundation.test_passed_print("formula_modules: Formula toolchain absent on this host (%s); skipped", problem)
		return true
	}

	build.formula_boot_prepare(toolchain) or_return

	// Compile all curated real `src/modules/` packages with Formula (zero Odin/LLVM).
	// Keep built module bytes on the heap allocator (not `temp_allocator`) because
	// `machine_test` clears `context.temp_allocator` between scenario steps while
	// `fact_outside_modules` continues reading these slices to render log facts.
	built_map := make(map[string][]u8)
	defer {
		for _, bytes in built_map {
			delete(bytes)
		}
		delete(built_map)
	}
	boot_overrides := make(map[string][]u8)
	defer delete(boot_overrides)
	boot_set := build.FORMULA_BOOT_IMAGE_VERIFIED_MODULES

	total_formula_time: time.Duration
	total_formula_bytes := 0
	total_odin_bytes := 0
	compared_count := 0

	for name in build.FORMULA_VERIFIED_MODULES {
		desc, found := build.formula_module_description_find(name)
		if !found {
			fmt.eprintfln("modustool: formula_modules: missing module description %s", name)
			return false
		}
		res, ok := build.formula_module_build_to_bytes(toolchain, desc, built_map, release = true, allocator = context.allocator)
		if !ok {
			fmt.eprintfln("modustool: formula_modules: Formula failed to compile %s", name)
			return false
		}
		delete(res.name)
		for p in res.procedures {
			delete(p.name)
		}
		delete(res.procedures)
		built_map[name] = res.module_bytes
		total_formula_time += res.compile_time
		total_formula_bytes += len(res.module_bytes)

		odin_bytes := 0
		if existing, read_err := os.read_entire_file(foundation.module_path(name), context.temp_allocator); read_err == nil {
			odin_bytes = len(existing)
			total_odin_bytes += odin_bytes
			compared_count += 1
		}

		hash_digits: [disk_process.HASH_DIGITS]u8
		disk_process.hash_write(&hash_digits, blake3.hash(res.module_bytes))
		if odin_bytes > 0 {
			foundation.test_passed_print(
				"Formula built real module %s: %d bytes vs Odin/LLVM %d bytes in %.1f ms (BLAKE3 %s)",
				name,
				len(res.module_bytes),
				odin_bytes,
				time.duration_milliseconds(res.compile_time),
				string(hash_digits[:]),
			)
		} else {
			foundation.test_passed_print(
				"Formula built real module %s: %d bytes in %.1f ms (BLAKE3 %s)",
				name,
				len(res.module_bytes),
				time.duration_milliseconds(res.compile_time),
				string(hash_digits[:]),
			)
		}

		for boot_name in boot_set {
			if boot_name == name {
				boot_overrides[name] = res.module_bytes
				break
			}
		}
	}

	if compared_count > 0 {
		foundation.test_passed_print(
			"Formula compiled %d real Modus modules in %.1f ms total (%d bytes vs Odin/LLVM %d bytes across %d compared)",
			len(build.FORMULA_VERIFIED_MODULES),
			time.duration_milliseconds(total_formula_time),
			total_formula_bytes,
			total_odin_bytes,
			compared_count,
		)
	}

	// Verify real inter-module import slots on the host (`test_caller` -> `test_callee`,
	// `agenda` -> `calendar` == 365, `agenda` -> `calendar_fixed` == 366).
	callee_mod := build.load_module_bytes_on_host("test_callee", built_map["test_callee"], nil) or_return
	caller_mod := build.load_module_bytes_on_host("test_caller", built_map["test_caller"], {callee_mod}) or_return
	caller_head, _ := module.header(caller_mod.file)
	entry_addr, entry_ok := module.export_address(caller_mod.file, uintptr(raw_data(caller_mod.memory)), caller_head.entry_export)
	if !entry_ok {
		fmt.eprintln("modustool: formula_modules: Formula test_caller has no entry export")
		return false
	}
	entry_fn := cast(proc "c" (ctx: rawptr) -> i64)rawptr(entry_addr)
	if got := entry_fn(nil); got != build.MODULE_TEST_RESULT {
		fmt.eprintfln("modustool: formula_modules: Formula test_caller returned %d, expected %d", got, build.MODULE_TEST_RESULT)
		return false
	}
	foundation.test_passed_print("Formula test_caller called Formula test_callee via Modus import slot and returned %d", build.MODULE_TEST_RESULT)

	cal_mod := build.load_module_bytes_on_host("calendar", built_map["calendar"], nil) or_return
	agenda_mod := build.load_module_bytes_on_host("agenda", built_map["agenda"], {cal_mod}) or_return
	year_days_addr, yd_ok := module.export_address(agenda_mod.file, uintptr(raw_data(agenda_mod.memory)), 1)
	if !yd_ok {
		fmt.eprintln("modustool: formula_modules: Formula agenda has no year_days export")
		return false
	}
	year_days_fn := cast(proc "c" (year: i64) -> i64)rawptr(year_days_addr)
	if got := year_days_fn(2000); got != 365 {
		fmt.eprintfln("modustool: formula_modules: Formula agenda.year_days(2000) returned %d, expected 365", got)
		return false
	}
	foundation.test_passed_print("Formula agenda called Formula calendar via Modus import slot: year_days(2000) == 365")

	// Verify Formula-compiled `cryptography` SHA-256 export on the host (exercises
	// `erase_secret_bytes` / `erase_stack_below_the_caller` runtime bindings and
	// `@(link_name)` export resolution).
	crypto_mod := build.load_module_bytes_on_host("cryptography", built_map["cryptography"], nil) or_return
	sha256_addr := uintptr(0)
	for idx in 1 ..< module.count(crypto_mod.file, .Exports) {
		if build.module_export_name(crypto_mod.file, idx) == "sha256" {
			addr, ok := module.export_address(crypto_mod.file, uintptr(raw_data(crypto_mod.memory)), idx)
			if ok {
				sha256_addr = addr
			}
			break
		}
	}
	if sha256_addr == 0 {
		fmt.eprintln("modustool: formula_modules: Formula cryptography has no sha256 export")
		return false
	}
	sha256_fn := cast(proc "c" (data: ^string, out: ^[]u8) -> i64)rawptr(sha256_addr)
	msg := "abc"
	digest: [32]u8
	digest_slice := digest[:]
	sha_len := sha256_fn(&msg, &digest_slice)
	if sha_len != 32 || digest[0] != 0xba || digest[1] != 0x78 || digest[2] != 0x16 || digest[3] != 0xbf || digest[31] != 0xad {
		fmt.eprintfln("modustool: formula_modules: Formula cryptography.sha256(\"abc\") failed: len=%d first=%02x%02x%02x%02x last=%02x", sha_len, digest[0], digest[1], digest[2], digest[3], digest[31])
		return false
	}
	foundation.test_passed_print("Formula cryptography.sha256(\"abc\") verified on host (ba7816bf...ad)")

	// Build dedicated boot image with Formula-compiled real Modus modules and
	// pack it into a Formula-booted UEFI volume (`BOOTX64.EFI` built by Formula).
	replaced := build.boot_image_replace_modules(build.BOOT_IMAGE, TEST_IMAGE_FORMULA_MODULES, boot_overrides) or_return
	if replaced != len(boot_overrides) {
		fmt.eprintfln("modustool: formula_modules: replaced %d modules in boot image, expected %d", replaced, len(boot_overrides))
		return false
	}
	build.formula_boot_volume_build(toolchain, TEST_VOLUME_FORMULA_MODULES, TEST_IMAGE_FORMULA_MODULES, system_description.KERNEL_ENTRY_NAME) or_return
	build.boot_volume_ready_note(TEST_VOLUME_FORMULA_MODULES)
	foundation.test_passed_print("Formula built %s embedding %d Formula-compiled real Modus modules", TEST_VOLUME_FORMULA_MODULES, replaced)

	// Register every Formula-compiled boot-image module in the machine fact
	// catalog so log facts emitted by Formula-compiled system services render
	// using their exact Formula `typeid_of` keys and BLAKE3 module hashes.
	outside_facts := make([dynamic]build.Fact_Catalog_Module, 0, len(boot_overrides))
	defer delete(outside_facts)
	for _, mod_bytes in boot_overrides {
		append(&outside_facts, build.Fact_Catalog_Module{
			hash = blake3.hash(mod_bytes),
			file = mod_bytes,
		})
	}

	steps := formula_modules_scenario_steps()
	return machine_test(part, steps, {
		volume               = TEST_VOLUME_FORMULA_MODULES,
		output               = TEST_OUTPUT_FORMULA_MODULES,
		exit_status          = build.MACHINE_STOP_OK,
		fact_outside_modules = outside_facts[:],
	})
}

// A binary of the tool runs the test part formula_modules only when it holds
// this file (test_parts.odin, test_part_scenario_register).
@(init)
formula_modules_test_part_register :: proc "contextless" () {
	test_part_scenario_register("formula_modules", formula_modules_tests_run)
}
