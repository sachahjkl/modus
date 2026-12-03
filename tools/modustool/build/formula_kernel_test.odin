package build

import module "modus:contract/module"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

// formula_kernel_compile_command emits `--no-simd`, Freestanding defines,
// kernel collections (`formula`, `modus`, `internal`, `modulus`), and the
// kernel Formula build file, toggling `--release` on request.
@(test)
formula_kernel_compile_command_matches_expected_flags :: proc(t: ^testing.T) {
	tc := Formula_Toolchain{
		compiler_path  = "/dev/formula/build/clang-optimised/formula",
		source_folder  = "/dev/formula",
		library_folder = "/dev/formula/library",
		translate_path = "/dev/formula/build/translate",
	}
	debug_cmd := formula_kernel_compile_command(tc, FORMULA_KERNEL_OBJECTS_FOLDER, release = false, defines = {"EXTRA_FLAG=true"})
	testing.expect_value(t, debug_cmd[0], tc.compiler_path)
	testing.expect_value(t, debug_cmd[1], "--no-simd")
	testing.expect(t, !slice.contains(debug_cmd, "--release"), "debug kernel command omits --release")
	testing.expect(t, slice.contains(debug_cmd, "formula=/dev/formula/library"), "command passes formula collection")
	testing.expect(t, slice.contains(debug_cmd, "modus=build/formula/modus/library/modus"), "command passes modus collection")
	testing.expect(t, slice.contains(debug_cmd, "internal=build/formula/modus/library/internal"), "command passes internal collection")
	testing.expect(t, slice.contains(debug_cmd, "modulus=build/formula/modus/modulus"), "command passes modulus collection")
	testing.expect(t, slice.contains(debug_cmd, "TARGET_OS=Freestanding"), "command sets TARGET_OS=Freestanding")
	testing.expect(t, slice.contains(debug_cmd, "KERNEL_EDGE_COUNTERS=false"), "command sets KERNEL_EDGE_COUNTERS=false")
	testing.expect(t, slice.contains(debug_cmd, "EXTRA_FLAG=true"), "command appends extra defines")
	testing.expect_value(t, debug_cmd[len(debug_cmd) - 4], "--out")
	testing.expect_value(t, debug_cmd[len(debug_cmd) - 3], FORMULA_KERNEL_OBJECTS_FOLDER)
	testing.expect_value(t, debug_cmd[len(debug_cmd) - 2], "build")
	testing.expect_value(t, debug_cmd[len(debug_cmd) - 1], FORMULA_KERNEL_BUILD_FILE)

	release_cmd := formula_kernel_compile_command(tc, FORMULA_KERNEL_OBJECTS_FOLDER, release = true)
	testing.expect(t, slice.contains(release_cmd, "--no-simd"), "release kernel command keeps --no-simd")
	testing.expect(t, slice.contains(release_cmd, "--release"), "release kernel command includes --release")
}

// `build --formula-kernel` parses cleanly alongside other build flags and
// refuses duplicate `--formula-kernel`.
@(test)
formula_kernel_cli_flag_parses_and_refuses_duplicate :: proc(t: ^testing.T) {
	_, dup_problem := build_arguments_parse([]string{BUILD_FORMULA_KERNEL_FLAG, BUILD_FORMULA_KERNEL_FLAG})
	testing.expect(t, dup_problem != "", "duplicate --formula-kernel is refused")

	opts, problem := build_arguments_parse([]string{BUILD_FAST_FLAG, BUILD_FORMULA_BOOT_FLAG, BUILD_FORMULA_KERNEL_FLAG, "main"})
	testing.expect_value(t, problem, "")
	testing.expect(t, opts.formula_kernel, "`build --formula-kernel` sets formula_kernel")
	testing.expect(t, opts.formula_boot, "`build --formula-boot` stays set alongside --formula-kernel")
	testing.expect_value(t, opts.optimization, Optimization_Mode.None)
	testing.expect_value(t, opts.volume_path, BOOT_VOLUME)
}

// `Boot_Volume.kernel_module_path` overrides `boot_volume_kernel_module_path`
// without altering the standard path when unset.
@(test)
formula_kernel_volume_path_override_resolves_cleanly :: proc(t: ^testing.T) {
	standard := Boot_Volume{path = BOOT_VOLUME, image = BOOT_IMAGE, kernel = "kernel"}
	testing.expect_value(t, boot_volume_kernel_module_path(standard), "build/modules/kernel.module")

	overridden := Boot_Volume{
		path               = BOOT_VOLUME,
		image              = BOOT_IMAGE,
		kernel             = "kernel",
		kernel_module_path = FORMULA_KERNEL_OUTPUT_FILE,
	}
	testing.expect_value(t, boot_volume_kernel_module_path(overridden), FORMULA_KERNEL_OUTPUT_FILE)
}

// When FORMULA_SOURCE or FORMULA_BIN is set, formula_kernel_build compiles
// Modus's real kernel with Formula (`--no-simd`), links it with `processor.asm`
// and `memory.asm`, proves 0 forbidden vector instructions, and emits a
// `module.validate`-clean `kernel.module`.
@(test)
formula_kernel_builds_and_passes_vector_proof_when_toolchain_present :: proc(t: ^testing.T) {
	if os.get_env(FORMULA_SOURCE_ENV, context.temp_allocator) == "" && os.get_env(FORMULA_BIN_ENV, context.temp_allocator) == "" {
		return
	}
	tc, problem := formula_toolchain_find()
	testing.expect_value(t, problem, "")
	if problem != "" {
		return
	}
	desc, found := formula_kernel_description()
	testing.expect(t, found, "main kernel description exists")
	if !found {
		return
	}
	res, ok := formula_kernel_build(tc, desc, release = false)
	testing.expect(t, ok, "formula_kernel_build succeeds")
	if !ok {
		return
	}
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
	testing.expect_value(t, module.validate(res.module_bytes), module.Error.None)
	testing.expect_value(t, res.vector_instructions_refused, 0)
	testing.expect(t, res.vector_instructions_scanned >= VECTOR_CHECK_LEAST_INSTRUCTIONS, "vector check scanned full kernel disassembly")
	head, head_err := module.header(res.module_bytes)
	testing.expect_value(t, head_err, module.Error.None)
	testing.expect(t, head.entry_export != 0, "Formula kernel exposes entry export")
	fn, fn_ok := module.function(res.module_bytes, head.entry_export)
	testing.expect(t, fn_ok, "Formula kernel entry export is readable")
	testing.expect(t, strings.equal_fold(module.string_at(res.module_bytes, fn.name_offset, fn.name_count), "entry"), "entry export is named entry")
	testing.expect(t, len(res.stack_lines) > 0 || len(res.stack_problems) > 0, "kernel_stack_measure ran on Formula kernel")
	if len(res.stack_problems) > 0 {
		for p in res.stack_problems[:min(len(res.stack_problems), 15)] {
			testing.expectf(t, true, "stack note: %s", p)
		}
	}
}
