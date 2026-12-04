package machine

import "core:fmt"
import "core:time"
import "modus:contract/blake3"
import "modus:disk_process"
import "modustool:build"
import "modustool:foundation"

// Live QEMU machine verification of Modus's actual kernel (`src/modulus/` ->
// `kernel.module`) compiled by Formula (`--no-simd`, zero Odin or LLVM on the
// kernel code path):
//   1. Compiles `src/modulus/` with Formula (`--no-simd`), emits a relocatable
//      ELF64 `ET_REL` object (`kernel_formula.o`), assembles `processor.asm`
//      and `memory.asm -DWITHOUT_VECTOR_REGISTERS`, and links with `ld.lld`.
//   2. Runs Modus's real `kernel_has_no_vector_instruction` proof (asserting 0
//      forbidden x87/MMX/SSE/AVX instructions across the linked kernel) and
//      measures call-graph stack depth from `.stack_sizes`.
//   3. Converts the linked ELF to `kernel.module` via Modus's `convert`,
//      validates with `module.validate`, and packs a signed Formula boot volume
//      (`TEST_VOLUME_FORMULA_KERNEL`, with Formula-built `BOOTX64.EFI`).
//   4. Boots Modus live in QEMU/OVMF on the Formula-compiled kernel: verifies
//      Ed25519 + BLAKE3 checks, `"kernel: ok"`, SMP bringup, `"root: ok"`,
//      `"start_policy: each needed row runs: the machine is usable"`, runs a
//      console command (`isolate("math")` and `m.gcd(84, 36) + m.power(2, 10)`),
//      and shuts down cleanly (`"kernel: the machine stops with code 0"`).

TEST_OUTPUT_FORMULA_KERNEL :: foundation.BUILD_FOLDER + "/test_output_formula_kernel.txt"
TEST_VOLUME_FORMULA_KERNEL :: build.FORMULA_BUILD_FOLDER + "/test_volume_formula_kernel.img"

// formula_kernel_scenario_steps builds the live QEMU scenario that boots the
// Formula-compiled kernel through SMP, root, compositor, console command
// execution, and clean shutdown.
formula_kernel_scenario_steps :: proc(allocator := context.allocator) -> []Step {
	steps := make([dynamic]Step, allocator)
	append(&steps,
		Step{kind = .Wait, text = "boot program: started"},
		Step{kind = .Wait, text = "boot program: the kernel and each module and resource have the hash of the system description"},
		Step{kind = .Wait, text = "boot program: ok"},
		Step{kind = .Wait, text = "kernel: ok"},
		Step{kind = .Wait, text = "kernel: boot: kernel: other processors: ", any_order = true},
		Step{kind = .Wait, text = "root: ok"},
		Step{kind = .Wait, text = "storage: ok, a new disk: ", any_order = true},
		Step{kind = .Wait, text = "start_policy: each needed row runs: the machine is usable", any_order = true},
		Step{kind = .Wait, text = "display: console" + WINDOW_TAKEN, any_order = true},
		Step{kind = .Front, text = "console"},
		Step{kind = .Type, text = "m = isolate(\"math\")"},
		Step{kind = .Wait, text = "[math] host: ready, 8 exports", any_order = true},
		Step{kind = .Wait, text = "[console]   module     math"},
		Step{kind = .Type, text = "m.gcd(84, 36) + m.power(2, 10)"},
		Step{kind = .Wait, text = "[console] 1036"},
		Step{kind = .Type, text = "unload(m)"},
		Step{kind = .Wait, text = "[console]   module    math"},
		Step{kind = .Type, text = "shutdown()"},
		Step{kind = .Wait, text = "kernel: the machine stops with code 0"},
	)
	return steps[:]
}

formula_kernel_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	toolchain, problem := build.formula_toolchain_find()
	if problem != "" {
		fmt.printfln("modustool: the part formula_kernel skipped on this host: %s", problem)
		foundation.test_passed_print("formula_kernel: Formula toolchain absent on this host (%s); skipped", problem)
		return true
	}

	desc, found := build.formula_kernel_description()
	if !found {
		fmt.eprintln("modustool: formula_kernel: main kernel module description not found")
		return false
	}

	build.formula_boot_prepare(toolchain) or_return
	res := build.formula_kernel_build(toolchain, desc, release = true) or_return
	defer {
		delete(res.module_bytes)
		for line in res.stack_lines {
			delete(line)
		}
		delete(res.stack_lines)
		for prob in res.stack_problems {
			delete(prob)
		}
		delete(res.stack_problems)
	}

	hash_digits: [disk_process.HASH_DIGITS]u8
	disk_process.hash_write(&hash_digits, blake3.hash(res.module_bytes))
	kernel_hash := string(hash_digits[:])
	fmt.printfln(
		"modustool: formula kernel: compiled in %.1f ms (total %.1f ms), %d bytes (vs Odin/LLVM %d bytes), BLAKE3 %s, vector_check scanned %d instructions (%d refused)",
		time.duration_milliseconds(res.compile_time),
		time.duration_milliseconds(res.total_time),
		len(res.module_bytes),
		res.odin_bytes,
		kernel_hash,
		res.vector_instructions_scanned,
		res.vector_instructions_refused,
	)
	for line in res.stack_lines {
		fmt.printfln("modustool: formula kernel stack: %s", line)
	}
	for prob in res.stack_problems {
		fmt.printfln("modustool: formula kernel stack note: %s", prob)
	}
	foundation.test_passed_print(
		"Formula compiled kernel.module (%d bytes, %.1f ms, vector_check %d instructions / %d refused)",
		len(res.module_bytes),
		time.duration_milliseconds(res.compile_time),
		res.vector_instructions_scanned,
		res.vector_instructions_refused,
	)

	build.formula_kernel_volume_build(toolchain, TEST_VOLUME_FORMULA_KERNEL, build.BOOT_IMAGE, res.module_path) or_return
	build.boot_volume_ready_note(TEST_VOLUME_FORMULA_KERNEL)

	steps := formula_kernel_scenario_steps()
	defer delete(steps)
	return machine_test(part, steps, {
		volume      = TEST_VOLUME_FORMULA_KERNEL,
		output      = TEST_OUTPUT_FORMULA_KERNEL,
		exit_status = build.MACHINE_STOP_OK,
	})
}

// A binary of the tool runs the test part formula_kernel only when it holds this
// file (test_parts.odin, test_part_scenario_register).
@(init)
formula_kernel_test_part_register :: proc "contextless" () {
	test_part_scenario_register("formula_kernel", formula_kernel_tests_run)
}
