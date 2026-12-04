package machine

import "core:fmt"
import "core:slice"
import "modus:contract/blake3"
import "modus:contract/system_description"
import "modus:disk_process"
import "modustool:build"
import "modustool:foundation"

// Live QEMU machine verification of the Formula boot program and first Formula
// module:
//   1. Builds `TEST_VOLUME_FORMULA_BOOT` with `formula --release` and
//      `formula:pe` (zero Odin, NASM, or `lld-link` for `BOOTX64.EFI`).
//   2. Compiles Formula's `examples/first_module/program.fm` into
//      `answer.module` through Modus's own translated
//      `modus:contract/module_file_writer` and validates it with
//      `modus:contract/module.validate`.
//   3. Boots Modus in QEMU/OVMF from `TEST_VOLUME_FORMULA_BOOT`, verifying
//      Ed25519 signature and BLAKE3 hashes, kernel, SMP, root service,
//      compositor, and console.
//   4. Fetches `answer.module` from the host over HTTP through `module_files`,
//      isolates it in a call host via `isolate_memory`, invokes `answer.answer()`
//      asserting `42`, unloads it, and shuts the machine down cleanly.

TEST_OUTPUT_FORMULA_BOOT :: foundation.BUILD_FOLDER + "/test_output_formula_boot.txt"
TEST_VOLUME_FORMULA_BOOT :: foundation.BUILD_FOLDER + "/test_volume_formula_boot.img"

FORMULA_ANSWER_NICKNAME :: "answer"
FORMULA_ANSWER_HTTP_PATH :: "/answer.module"

@(private = "file")
formula_owned_text :: proc(owned: ^[dynamic]string, format: string, args: ..any) -> string {
	text := fmt.aprintf(format, ..args)
	append(owned, text)
	return text
}

// formula_boot_scenario_steps builds the live QEMU scenario that verifies the
// Formula boot program and runs `answer.module` inside Modus.
formula_boot_scenario_steps :: proc(answer_size: int, answer_hash: string, owned: ^[dynamic]string, allocator := context.allocator) -> []Step {
	steps := make([dynamic]Step, allocator)
	append(&steps,
		// Boot program (compiled by Formula) -> Ed25519 + BLAKE3 -> kernel -> SMP -> root -> console.
		Step{kind = .Wait, text = "boot program: started"},
		Step{kind = .Wait, text = "boot program: the kernel and each module and resource have the hash of the system description"},
		Step{kind = .Wait, text = "boot program: ok"},
		Step{kind = .Wait, text = "kernel: ok"},
		Step{kind = .Wait, text = "kernel: boot: kernel: other processors: ", any_order = true},
		Step{kind = .Wait, text = "root: ok"},
		Step{kind = .Wait, text = "storage: ok, a new disk: ", any_order = true},
		Step{kind = .Wait, text = "display: console" + WINDOW_TAKEN, any_order = true},
		// Fetch Formula-compiled `answer.module` over HTTP into `module_files`.
		Step{kind = .Front, text = "console"},
		Step{kind = .Type, text = "connect(\"module_files\")"},
		Step{kind = .Wait, text = "module_files: serves the store module_files of principal 0: a file from the web server 10.0.2.100 port 80, and the list of the files with the hash of their bytes", any_order = true},
		Step{kind = .Wait, text = "[console]   module     module_files"},
		Step{kind = .Type, text = formula_owned_text(owned, "module_files.receive(\"%s\", \"%s\")", FORMULA_ANSWER_NICKNAME, FORMULA_ANSWER_HTTP_PATH)},
		Step{kind = .Wait, text = formula_owned_text(owned, "module_files: stored %s from %s: %d bytes, the BLAKE3 hash of its bytes %s", FORMULA_ANSWER_NICKNAME, FORMULA_ANSWER_HTTP_PATH, answer_size, answer_hash)},
		// Load `answer.module` into an isolated call host and invoke its exported procedure.
		Step{kind = .Type, text = "f = buffer(16)"},
		Step{kind = .Type, text = formula_owned_text(owned, "n = module_files.read(\"%s\", f)", FORMULA_ANSWER_NICKNAME)},
		Step{kind = .Type, text = formula_owned_text(owned, "a = isolate_memory(\"%s\", f, n)", FORMULA_ANSWER_NICKNAME)},
		Step{kind = .Wait, text = formula_owned_text(owned, "[%s] host: ready, 1 exports", FORMULA_ANSWER_NICKNAME), any_order = true},
		Step{kind = .Wait, text = formula_owned_text(owned, "console: %s is a module from memory: ", FORMULA_ANSWER_NICKNAME)},
		Step{kind = .Type, text = formula_owned_text(owned, "a.%s()", build.FORMULA_FIRST_MODULE_EXPORT_NAME)},
		Step{kind = .Wait, text = "[console] 42"},
		Step{kind = .Type, text = "unload(a)"},
		Step{kind = .Wait, text = formula_owned_text(owned, "[console]   module    %s", FORMULA_ANSWER_NICKNAME)},
		Step{kind = .Type, text = "release(f)"},
		// Clean shutdown.
		Step{kind = .Type, text = "shutdown()"},
		Step{kind = .Wait, text = "kernel: the machine stops with code 0"},
	)
	return steps[:]
}

formula_boot_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	toolchain, problem := build.formula_toolchain_find()
	if problem != "" {
		fmt.printfln("modustool: the part formula_boot skipped on this host: %s", problem)
		foundation.test_passed_print("formula_boot: Formula toolchain absent on this host (%s); skipped", problem)
		return true
	}

	build.formula_boot_volume_build(toolchain, TEST_VOLUME_FORMULA_BOOT, build.BOOT_IMAGE, system_description.KERNEL_ENTRY_NAME) or_return
	build.boot_volume_ready_note(TEST_VOLUME_FORMULA_BOOT)
	foundation.test_passed_print("Formula built %s with zero Odin, NASM, or lld-link for BOOTX64.EFI", TEST_VOLUME_FORMULA_BOOT)

	answer_bytes := build.formula_first_module_build(toolchain, release = true) or_return
	defer delete(answer_bytes)

	hash_digits: [disk_process.HASH_DIGITS]u8
	disk_process.hash_write(&hash_digits, blake3.hash(answer_bytes))
	answer_hash := string(hash_digits[:])
	foundation.test_passed_print("Formula built %s (%d bytes, BLAKE3 %s)", build.FORMULA_FIRST_MODULE_OUTPUT, len(answer_bytes), answer_hash)

	owned := make([dynamic]string)
	defer {
		for text in owned {
			delete(text)
		}
		delete(owned)
	}
	steps := formula_boot_scenario_steps(len(answer_bytes), answer_hash, &owned)
	defer delete(steps)
	served_bytes := slice.clone(answer_bytes)
	defer delete(served_bytes)
	served := [1]Listener_File{{path = FORMULA_ANSWER_HTTP_PATH, bytes = served_bytes}}

	return machine_test(part, steps, {
		volume       = TEST_VOLUME_FORMULA_BOOT,
		output       = TEST_OUTPUT_FORMULA_BOOT,
		exit_status  = build.MACHINE_STOP_OK,
		user_network = true,
		served_files = served[:],
	})
}

// A binary of the tool runs the test part formula_boot only when it holds this
// file (test_parts.odin, test_part_scenario_register).
@(init)
formula_boot_test_part_register :: proc "contextless" () {
	test_part_scenario_register("formula_boot", formula_boot_tests_run)
}
