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
//   1. Compiles the curated set of real Modus modules (`math`, `calendar`,
//      `calendar_fixed`, `calendar_changed`, `ghostty_vt`, `test_callee`,
//      `test_caller`, `lonely`) using Formula (`formula translate` +
//      `formula:module_image` + translated `modus:contract/module_file_writer`),
//      logging compile time and binary size comparison against Odin/LLVM.
//   2. Verifies real inter-module import slots on the host by loading
//      Formula-compiled `test_callee` and `test_caller` through Modus's own
//      loader and asserting `entry(nil) == 53`.
//   3. Replaces `math`, `calendar`, `calendar_fixed`, `calendar_changed`,
//      `ghostty_vt`, and `lonely` in a dedicated Formula boot image
//      (`build/formula/boot_formula_modules.image`) and builds a Formula-booted
//      UEFI volume (`build/formula/test_volume_formula_modules.img`) whose
//      `BOOTX64.EFI` is also compiled by Formula (`formula:pe`).
//   4. Boots Modus in QEMU/OVMF, verifies Ed25519 signature and BLAKE3 hashes
//      of the Formula-compiled modules, loads and isolates `math`, `calendar`,
//      `calendar_fixed`, `calendar_changed`, and `ghostty_vt` from the live
//      console, invokes their real exported procedures asserting exact outputs
//      and error records, unloads each cleanly, and runs `shutdown()`.

TEST_OUTPUT_FORMULA_MODULES :: foundation.BUILD_FOLDER + "/test_output_formula_modules.txt"
TEST_IMAGE_FORMULA_MODULES :: build.FORMULA_BUILD_FOLDER + "/boot_formula_modules.image"
TEST_VOLUME_FORMULA_MODULES :: build.FORMULA_BUILD_FOLDER + "/test_volume_formula_modules.img"

// formula_modules_scenario_steps builds the live QEMU scenario that verifies
// real Formula-compiled `src/modules/` modules inside a Formula-booted Modus
// machine.
formula_modules_scenario_steps :: proc() -> []Step {
	steps := make([dynamic]Step, context.temp_allocator)
	append(&steps,
		// Formula-compiled BOOTX64.EFI -> Ed25519 + BLAKE3 verification of Formula modules -> kernel -> SMP -> root -> console.
		Step{kind = .Wait, text = "boot program: started"},
		Step{kind = .Wait, text = "boot program: the kernel and each module and resource have the hash of the system description"},
		Step{kind = .Wait, text = "boot program: ok"},
		Step{kind = .Wait, text = "kernel: ok"},
		Step{kind = .Wait, text = "kernel: boot: kernel: other processors: ", any_order = true},
		Step{kind = .Wait, text = "root: ok"},
		Step{kind = .Wait, text = "storage: ok, a new disk: ", any_order = true},
		Step{kind = .Wait, text = "display: console" + WINDOW_TAKEN, any_order = true},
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
	built_map := make(map[string][]u8, allocator = context.temp_allocator)
	boot_overrides := make(map[string][]u8, allocator = context.temp_allocator)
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
		res, ok := build.formula_module_build_to_bytes(toolchain, desc, built_map, release = true, allocator = context.temp_allocator)
		if !ok {
			fmt.eprintfln("modustool: formula_modules: Formula failed to compile %s", name)
			return false
		}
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

	// Verify real inter-module import slots on the host (`test_caller` -> `test_callee`).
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

	steps := formula_modules_scenario_steps()
	return machine_test(part, steps, {
		volume      = TEST_VOLUME_FORMULA_MODULES,
		output      = TEST_OUTPUT_FORMULA_MODULES,
		exit_status = build.MACHINE_STOP_OK,
	})
}

// A binary of the tool runs the test part formula_modules only when it holds
// this file (test_parts.odin, test_part_scenario_register).
@(init)
formula_modules_test_part_register :: proc "contextless" () {
	test_part_scenario_register("formula_modules", formula_modules_tests_run)
}
