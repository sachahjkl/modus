package machine

import "core:fmt"
import "core:time"
import "modus:contract/blake3"
import "modustool:build"
import "modustool:foundation"

// Live QEMU end-to-end verification of 100% Formula-compiled Modus (zero Odin,
// zero LLVM for the entire booted OS):
//   1. Compiles `BOOTX64.EFI` (`formula --release`, `formula:pe`),
//      `kernel.module` (`formula --no-simd`, `vector_check` 0 forbidden
//      instructions, `module.validate`), and ALL 187 freestanding
//      `src/modules/` modules in topological parallel waves.
//   2. Replaces ALL 159/159 main boot-image modules in a single signed UEFI
//      boot volume alongside the Formula kernel and Formula boot program.
//   3. Proves `clang == chibicc` byte-for-byte determinism for `BOOTX64.EFI`,
//      `kernel.module`, `math.module`, `entropy.module`, and
//      `store_library.module` whenever `build/chibicc/formula` is present in
//      `FORMULA_SOURCE`.
//   4. Boots the 100% Formula signed UEFI volume live in QEMU/OVMF and
//      verifies Ed25519 + BLAKE3 checks, `kernel: ok`, 4 SMP CPUs, `root: ok`,
//      `compositor: ok`, `compositor: first frame`, `storage: ok`,
//      `start_policy: each needed row runs: the machine is usable`, wired
//      record streams, Formula `imports` (`imports: ok, 12 cases`), GUI
//      `clock`, `notes`, `files`, console execution of `math`, `agenda` +
//      `replace("calendar", "calendar_fixed")`, `ghostty_vt`, and clean
//      `shutdown()` with code 0.

TEST_OUTPUT_FORMULA_ALL :: foundation.BUILD_FOLDER + "/test_output_formula_all.txt"
TEST_IMAGE_FORMULA_ALL :: build.FORMULA_ALL_IMAGE
TEST_VOLUME_FORMULA_ALL :: build.FORMULA_ALL_VOLUME

// formula_all_scenario_steps builds the live QEMU scenario that boots the 100%
// Formula operating system through SMP, system services, GUI applications,
// console calls, live module replacement, and clean shutdown.
formula_all_scenario_steps :: proc(allocator := context.allocator) -> []Step {
	steps := make([dynamic]Step, allocator)
	append(&steps,
		// Formula BOOTX64.EFI -> Ed25519 + BLAKE3 checks -> Formula kernel -> 4 SMP CPUs -> Formula root & system services.
		Step{kind = .Wait, text = "boot program: started"},
		Step{kind = .Wait, text = "boot program: the kernel and each module and resource have the hash of the system description"},
		Step{kind = .Wait, text = "boot program: ok"},
		Step{kind = .Wait, text = "kernel: ok"},
		Step{kind = .Wait, text = "kernel: boot: kernel: other processors: ", any_order = true},
		Step{kind = .Wait, text = "root: ok"},
		Step{kind = .Wait, text = "compositor: ok ", any_order = true},
		Step{kind = .Wait, text = "compositor: first frame", any_order = true},
		Step{kind = .Wait, text = "terminal: ok, console writes in a ring of ", any_order = true},
		Step{kind = .Wait, text = "settings: the boot pass: no settings kept: the defaults: ", any_order = true},
		Step{kind = .Wait, text = "disk_processes: ready", any_order = true},
		Step{kind = .Wait, text = "devices: ready, known identities ", any_order = true},
		Step{kind = .Wait, text = "principals: ready with ", any_order = true},
		Step{kind = .Wait, text = "block: ok, ", any_order = true},
		Step{kind = .Wait, text = "storage: ok, a new disk: ", any_order = true},
		Step{kind = .Wait, text = "wiring: ready, read-only boot image ", any_order = true},
		Step{kind = .Wait, text = "wiring: wired the record output 1 of wired_writer to wired_reader", any_order = true},
		Step{kind = .Wait, text = "input: ok, the mouse has ", any_order = true},
		Step{kind = .Wait, text = "date: ok, ", any_order = true},
		Step{kind = .Wait, text = "start_policy: each needed row runs: the machine is usable", any_order = true},
		Step{kind = .Wait, text = "wired_writer: wrote 16 numbers to 1 reader, and ended numbers", any_order = true, fails_on = "wired_writer: wrote 16 numbers to 0 reader"},
		Step{kind = .Wait, text = "wired_reader: read the joined record of 0, the 16 numbers of wired_writer in order, and a clean end", any_order = true, fails_on = "wired_reader: WRONG"},
		Step{kind = .Wait, text = "display: console" + WINDOW_TAKEN, any_order = true},
		Step{kind = .Front, text = "console"},
		// Launch & verify Formula `imports` (`imports: ok, 12 cases` inside the 256 KiB stack).
		Step{kind = .Launch, text = "imports"},
		Step{kind = .Wait, text = "imports: ok, 12 cases"},
		Step{kind = .Wait, text = "imports: a call through an import slot: "},
		Step{kind = .Wait, text = "imports: two processes import calendar at two places: one copy of its code, "},
		Step{kind = .Close, text = "imports"},
		Step{kind = .Wait, text = "root: imports stopped"},
		// Launch & verify Formula `clock`, `notes`, and `files`.
		Step{kind = .Launch, text = "clock"},
		Step{kind = .Wait, text = "clock: ok, the first frame is drawn"},
		Step{kind = .Close, text = "clock"},
		Step{kind = .Wait, text = "root: clock stopped"},
		Step{kind = .Launch, text = "notes"},
		Step{kind = .Wait, text = "notes: ok, the first picture is presented"},
		Step{kind = .Close, text = "notes"},
		Step{kind = .Wait, text = "root: notes stopped"},
		Step{kind = .Launch, text = "files"},
		Step{kind = .Wait, text = "files: first picture presented"},
		Step{kind = .Close, text = "files"},
		Step{kind = .Wait, text = "root: files stopped"},
		Step{kind = .Front, text = "console"},
		// Console execution of Formula `math`.
		Step{kind = .Type, text = "m = isolate(\"math\")"},
		Step{kind = .Wait, text = "[math] host: ready, 8 exports", any_order = true},
		Step{kind = .Wait, text = "[console]   module     math"},
		Step{kind = .Type, text = "m.gcd(84, 36) + m.power(2, 10)"},
		Step{kind = .Wait, text = "[console] 1036"},
		Step{kind = .Type, text = "m.reverse(m.roman(2026)) + m.roman(length(m.roman(3888)))"},
		Step{kind = .Wait, text = "[console] IVXXMMXV"},
		Step{kind = .Type, text = "unload(m)"},
		Step{kind = .Wait, text = "[console]   module    math"},
		// Console execution of Formula `agenda` + live `replace("calendar", "calendar_fixed")`.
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
		// Console execution of Formula `ghostty_vt`.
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

formula_all_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	toolchain, problem := build.formula_toolchain_find()
	if problem != "" {
		fmt.printfln("modustool: the part formula_all skipped on this host: %s", problem)
		foundation.test_passed_print("formula_all: Formula toolchain absent on this host (%s); skipped", problem)
		return true
	}

	res := build.formula_all_build(
		toolchain,
		build.BOOT_IMAGE,
		TEST_IMAGE_FORMULA_ALL,
		TEST_VOLUME_FORMULA_ALL,
		verify_determinism = true,
		allocator = context.allocator,
	) or_return
	defer build.formula_all_result_destroy(&res)

	foundation.test_passed_print(
		"Formula compiled 100%% of Modus: BOOTX64.EFI (%d bytes, BLAKE3 %s) + kernel.module (%d bytes, %.1f ms, vector_check %d/%d refused, BLAKE3 %s) + %d/%d modules (%d/%d boot-image modules, %.1f s wall)",
		res.boot_program_bytes,
		res.boot_program_hash,
		len(res.kernel.module_bytes),
		time.duration_milliseconds(res.kernel.compile_time),
		res.kernel.vector_instructions_scanned,
		res.kernel.vector_instructions_refused,
		res.kernel_hash,
		len(res.modules),
		len(res.modules),
		res.boot_image_replaced,
		res.boot_image_total,
		time.duration_seconds(res.modules_wall_time),
	)

	if res.determinism.checked {
		for item in res.determinism.items {
			foundation.test_passed_print(
				"Formula clang == chibicc determinism verified for %s: %d bytes, BLAKE3 %s (clang %.1f ms, chibicc %.1f ms)",
				item.name,
				item.bytes,
				item.clang_hash,
				time.duration_milliseconds(item.clang_time),
				time.duration_milliseconds(item.chibicc_time),
			)
		}
	} else {
		fmt.printfln("modustool: formula_all: %s", res.determinism.skipped_reason)
	}

	build.boot_volume_ready_note(TEST_VOLUME_FORMULA_ALL)

	// Register every Formula-compiled boot-image module in the machine fact
	// catalog so log facts emitted by Formula-compiled services render with
	// their exact Formula typeid_of keys and BLAKE3 module hashes.
	boot_names := build.formula_boot_image_module_names(context.temp_allocator)
	boot_set := make(map[string]bool, len(boot_names), context.temp_allocator)
	for name in boot_names {
		boot_set[name] = true
	}
	outside_facts := make([dynamic]build.Fact_Catalog_Module, 0, len(boot_names))
	defer delete(outside_facts)
	for mod in res.modules {
		if !boot_set[mod.name] {
			continue
		}
		append(&outside_facts, build.Fact_Catalog_Module{
			hash = blake3.hash(mod.module_bytes),
			file = mod.module_bytes,
		})
	}

	steps := formula_all_scenario_steps()
	defer delete(steps)
	return machine_test(part, steps, {
		volume               = TEST_VOLUME_FORMULA_ALL,
		output               = TEST_OUTPUT_FORMULA_ALL,
		exit_status          = build.MACHINE_STOP_OK,
		fact_outside_modules = outside_facts[:],
	})
}

// A binary of the tool runs the test part formula_all only when it holds this
// file (test_parts.odin, test_part_scenario_register).
@(init)
formula_all_test_part_register :: proc "contextless" () {
	test_part_scenario_register("formula_all", formula_all_tests_run)
}
