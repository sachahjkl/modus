#+build !freestanding
package build

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import "modustool:foundation"

// Proves that Modus's self-hosted chibicc (stage1 == stage2, built via
// c_self_host from src/outside/chibicc) compiles FORMULA_SOURCE/src/formula.c
// cleanly into Modus assembly text matching clang-built Stage 0 chibicc
// byte-for-byte, and refuses a syntax-corrupted formula.c with a diagnostic
// naming the source file.
@(test)
bootstrap_self_hosted_chibicc_compiles_formula_cleanly :: proc(t: ^testing.T) {
	chibicc_dir := os.get_env(foundation.CHIBICC.variable, context.temp_allocator)
	if chibicc_dir == "" {
		fmt.printfln("%s is not set; skipping self-hosted chibicc -> Formula compile check", foundation.CHIBICC.variable)
		return
	}
	tc, tc_problem := formula_toolchain_find(context.temp_allocator)
	if tc_problem != "" || tc.source_folder == "" {
		fmt.printfln("FORMULA_SOURCE not available (%s); skipping self-hosted chibicc -> Formula compile check", tc_problem)
		return
	}

	// Refusal first: missing Formula source directory is refused cleanly.
	_, _, bad_loaded := bootstrap_formula_c_program("/nonexistent/formula/path", context.temp_allocator)
	testing.expect(t, !bad_loaded, "nonexistent FORMULA_SOURCE must be refused")

	temp_base, _ := os.temp_dir(context.temp_allocator)
	if temp_base == "" {
		temp_base = "/tmp"
	}
	work := fmt.tprintf("%s/modus_chibicc_formula_%d", strings.trim_right(temp_base, "/"), os.get_pid())
	_ = os.remove_all(work)
	if !testing.expect(t, os.make_directory_all(work) == nil, "must create temporary work directory") {
		return
	}
	defer _ = os.remove_all(work)

	program, prog_ok := c_self_host_program(chibicc_dir)
	if !testing.expect(t, prog_ok, "c_self_host_program must load chibicc sources") {
		return
	}
	stage_zero, s0_ok := c_self_host_stage_zero(work)
	if !testing.expect(t, s0_ok, "stage 0 chibicc must build") {
		return
	}
	defer delete(stage_zero)

	self_report, self_ok := c_self_host_chain(program, stage_zero, work)
	if !testing.expect(t, self_ok && self_report.fixed_point && self_report.texts_equal, "chibicc must reach stage1 == stage2 fixed point") {
		return
	}

	stage_one, s1_err := os.read_entire_file(foundation.join(work, "/stage_one/chibicc.modus"), context.allocator)
	if !testing.expect(t, s1_err == nil, "must read self-hosted stage1/chibicc.modus") {
		return
	}
	defer delete(stage_one)

	// Adversarial check: syntax error in formula.c must be refused by self-hosted Stage 1 chibicc.
	f_prog, _, f_ok := bootstrap_formula_c_program(tc.source_folder, context.temp_allocator)
	if !testing.expect(t, f_ok, "must load FORMULA_SOURCE/src") {
		return
	}
	_, bad_diag, bad_compiled := c_stage_compile(stage_one, f_prog, {
		name  = BOOTSTRAP_FORMULA_SOURCE_FOLDER + "/formula.c",
		bytes = transmute([]u8)string("#include \"base.h\"\nint broken_formula( {\n"),
	}, context.temp_allocator, BOOTSTRAP_FORMULA_CHIBICC_ARENA_BYTES)
	testing.expect(t, !bad_compiled, "self-hosted stage1 chibicc must refuse broken formula.c")
	testing.expectf(t, strings.contains(bad_diag, "formula/formula.c:"), "diagnostic must name formula/formula.c, got %q", bad_diag)

	report, compiled_ok := bootstrap_chibicc_compile_formula(stage_zero, stage_one, tc.source_folder, context.allocator)
	defer delete(report.diagnostic)
	if !testing.expectf(t, compiled_ok, "self-hosted chibicc -> formula.c failed: %s", report.diagnostic) {
		return
	}
	testing.expect(t, report.source_files >= 30, "Formula must include all unified C and header files")
	testing.expect(t, report.stage_one_asm_bytes > 0, "emitted Modus assembly must be non-empty")
	testing.expect_value(t, report.stage_zero_asm_bytes, report.stage_one_asm_bytes)
	testing.expectf(t, report.assembly_equal, "stage 0 and self-hosted stage 1 chibicc diverged on formula.c at byte %d", report.first_difference_offset)
	testing.expect(t, report.stage_zero_asm_hash == report.stage_one_asm_hash, "stage0 == stage1 BLAKE3 hash on formula.c")

	fmt.printfln(
		"self-hosted chibicc (stage1 %s) compiled Formula (%d files) -> %d bytes Modus asm, BLAKE3 %s (stage0 %.2f s, stage1 %.2f s; stage0 == stage1)",
		hash_as_hexadecimal(self_report.stage_one_hash),
		report.source_files,
		report.stage_one_asm_bytes,
		hash_as_hexadecimal(report.stage_one_asm_hash),
		time.duration_seconds(report.stage_zero_elapsed),
		time.duration_seconds(report.stage_one_elapsed),
	)
}

// Proves that chibicc-built Formula (`build/chibicc/formula`) compiles Modus's
// `math.module`, `entropy.module`, `store_library.module`, `kernel.module`, and
// `BOOTX64.EFI` to the EXACT SAME BYTES as `clang`-built Formula.
@(test)
bootstrap_chibicc_formula_matches_clang_formula_on_modus :: proc(t: ^testing.T) {
	tc, tc_problem := formula_toolchain_find(context.temp_allocator)
	if tc_problem != "" || tc.source_folder == "" {
		fmt.printfln("FORMULA_SOURCE not available (%s); skipping chibicc vs clang Formula Modus check", tc_problem)
		return
	}
	work := fmt.tprintf("%s/bootstrap_formula_det_%d", foundation.BUILD_FOLDER, os.get_pid())
	defer _ = os.remove_all(work)

	check, ok := bootstrap_formula_modus_determinism(tc, work, context.allocator)
	defer {
		delete(check.clang_compiler)
		delete(check.chibicc_compiler)
		delete(check.skipped_reason)
		for item in check.items {
			delete(item.name)
			delete(item.clang_hash)
			delete(item.chibicc_hash)
		}
		delete(check.items)
	}
	if !testing.expect(t, ok, "chibicc-built Formula must match clang-built Formula byte-for-byte on Modus artifacts") {
		return
	}
	if !check.checked {
		fmt.printfln("skipping chibicc vs clang Formula Modus check: %s", check.skipped_reason)
		return
	}
	testing.expect_value(t, len(check.items), 5)
	for item in check.items {
		testing.expectf(t, item.equal, "%s diverged between clang Formula (%s) and chibicc Formula (%s)", item.name, item.clang_hash, item.chibicc_hash)
		testing.expect(t, item.bytes > 0, "artifact must be non-empty")
		fmt.printfln(
			"chibicc Formula == clang Formula for %s: %d bytes, BLAKE3 %s (clang %.1f ms, chibicc %.1f ms)",
			item.name,
			item.bytes,
			item.clang_hash,
			time.duration_milliseconds(item.clang_time),
			time.duration_milliseconds(item.chibicc_time),
		)
	}
}
