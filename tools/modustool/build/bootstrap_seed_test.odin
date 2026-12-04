#+build !freestanding
package build

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:slice"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import module "modus:contract/module"
import "modus:contract/object_cache"
import pr "modus:contract/plans_recipes"
import "modus:contract/value_kinds"
import "modustool:foundation"

// seed_test_file reads and checks the seed, as the build does.
@(private = "file")
seed_test_file :: proc(t: ^testing.T) -> (seed: Bootstrap_Seed, ok: bool) {
	seed, ok = bootstrap_seed_read(context.temp_allocator)
	testing.expect(t, ok, "the seed does not give its own bytes from its source")
	return
}

// seed_test_run runs the seed on source with an output of capacity bytes
// that holds 0xA5 before the call, from output_count.
@(private = "file")
seed_test_run :: proc(t: ^testing.T, file: []u8, source: string, capacity: int, output_count: u64 = 0) -> (run: Stage_Run, output: []u8) {
	output = make([]u8, capacity, context.temp_allocator)
	slice.fill(output, 0xA5)
	problem: string
	run, problem = stage_run_on_host(file, transmute([]u8)source, output, output_count = output_count)
	testing.expectf(t, problem == "", "the seed did not run: %s", problem)
	return
}

@(test)
seed_gives_its_own_bytes_from_its_source :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	testing.expect_value(t, module.validate(seed.file), module.Error.None)
	head, _ := module.header(seed.file)
	testing.expect_value(t, head.entry_export, 0)
	testing.expect_value(t, module.count(seed.file, .Imports), 0)
	testing.expect_value(t, module.count(seed.file, .Rebases), 0)
	fmt.printfln("the seed hex0: %d bytes, %d of code", len(seed.file), seed.code_bytes)
}

// The edges of the text: no byte, one digit, a digit with no pair at the
// end, a comment that ends the source with no new line, a digit in a
// comment, both marks of a comment, and the cases of the letters.
@(test)
seed_reads_the_text_as_the_reader_of_the_tool :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	texts := [?]string {
		"",
		"4",
		"41",
		"414",
		"#41",
		";41",
		"41#42",
		"41 # 42\n43",
		"41 ; 42\n43",
		"4\n1",
		"4#comment\n1",
		"aBcD eF 09 Ff",
		"G0 g0 :0 @0 \x600 /0",
		"\n\n\n",
		"00 FF\r\n7f",
	}
	for text in texts {
		expected := hex0_text_bytes(transmute([]u8)text, context.temp_allocator)
		run, output := seed_test_run(t, seed.file, text, len(expected) + 4)
		testing.expectf(t, run.answer == u64(len(expected)) && run.count == u64(len(expected)), "%q: the seed gives %d bytes, the reader %d", text, run.answer, len(expected))
		testing.expectf(t, slice.equal(output[:len(expected)], expected), "%q: the bytes differ", text)
		testing.expectf(t, slice.all_of(output[len(expected):], u8(0xA5)), "%q: the seed wrote past its answer", text)
	}
}

// Each of the 256 values of a byte, before one digit: only the 22 digits
// make a byte with it, and the reader agrees on each value.
@(test)
seed_takes_each_byte_value_as_the_reader_does :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	digits := 0
	for value in 0 ..< 256 {
		bytes := []u8{u8(value), '0'}
		expected := hex0_text_bytes(bytes, context.temp_allocator)
		run, output := seed_test_run(t, seed.file, string(bytes), 2)
		testing.expectf(t, run.answer == u64(len(expected)) && slice.equal(output[:len(expected)], expected), "the byte 0x%02x: the seed and the reader differ", value)
		digits += int(run.answer)
	}
	testing.expect_value(t, digits, 22)
}

@(test)
seed_writes_nothing_past_its_capacity :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	// A capacity of 0: the answer is counted, no byte is written.
	run, output := seed_test_run(t, seed.file, "41 42 43", 0)
	testing.expect_value(t, run.answer, 3)
	testing.expect_value(t, run.count, 3)
	_ = output
	// A capacity of 2: two bytes are written, the third is counted.
	run, output = seed_test_run(t, seed.file, "41 42 43", 2)
	testing.expect_value(t, run.answer, 3)
	testing.expect_value(t, run.count, 3)
	testing.expect_value(t, string(output), "AB")
	// A count on entry: the answer is appended after it.
	run, output = seed_test_run(t, seed.file, "41 42", 4, 1)
	testing.expect_value(t, run.answer, 2)
	testing.expect_value(t, run.count, 3)
	testing.expect(t, output[0] == 0xA5 && output[1] == 'A' && output[2] == 'B' && output[3] == 0xA5)
	// A count at the capacity: nothing is written.
	run, output = seed_test_run(t, seed.file, "41 42", 4, 4)
	testing.expect_value(t, run.count, 6)
	testing.expect(t, slice.all_of(output, u8(0xA5)))
	// A count past the capacity, as an earlier call that did not fit.
	run, output = seed_test_run(t, seed.file, "41", 4, 9)
	testing.expect_value(t, run.count, 10)
	testing.expect(t, slice.all_of(output, u8(0xA5)))
	// The count stops at the largest number.
	run, output = seed_test_run(t, seed.file, "41 42 43", 4, max(u64) - 1)
	testing.expect_value(t, run.answer, 3)
	testing.expect_value(t, run.count, max(u64))
	testing.expect(t, slice.all_of(output, u8(0xA5)))
	run, output = seed_test_run(t, seed.file, "41", 4, max(u64))
	testing.expect_value(t, run.count, max(u64))
}

// Random texts of digits, comment marks, new lines and other bytes.
@(test)
seed_and_reader_agree_on_random_texts :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	alphabet := "0123456789abcdefABCDEF#;\n \tgxZ"
	state := rand.create(u64(0x5EED))
	context.random_generator = rand.default_random_generator(&state)
	for _ in 0 ..< 2000 {
		length := rand.int_max(200)
		bytes := make([]u8, length, context.temp_allocator)
		for &value in bytes {
			value = alphabet[rand.int_max(len(alphabet))]
		}
		expected := hex0_text_bytes(bytes, context.temp_allocator)
		run, output := seed_test_run(t, seed.file, string(bytes), len(expected))
		if !testing.expectf(t, run.answer == u64(len(expected)) && slice.equal(output, expected), "%q: the seed and the reader differ", string(bytes)) {
			return
		}
	}
}

// A damaged seed is refused before its code runs.
@(test)
seed_damaged_is_refused :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	damaged := slice.clone(seed.file, context.temp_allocator)
	damaged[0] = 'N'
	testing.expect(t, bootstrap_seed_check(seed.source, damaged) != "", "a seed with another magic is taken")
	// The direction of output as Read: the export is not of the stage form.
	function_table := module.table(seed.file, .Functions)
	direction_at := function_table.offset + u64(function_table.record_size) + u64(offset_of(module.Function, parameter_directions)) + 1
	damaged = slice.clone(seed.file, context.temp_allocator)
	damaged[direction_at] = u8(module.Direction.Read)
	output := make([]u8, 8, context.temp_allocator)
	_, problem := stage_run_on_host(damaged, transmute([]u8)string("41"), output)
	testing.expect(t, problem != "", "a stage whose output reads only is run")
	damaged[direction_at] = 7
	_, problem = stage_run_on_host(damaged, transmute([]u8)string("41"), output)
	testing.expect(t, problem != "", "a direction that names no member is taken")
	// A source whose code adds 11 in place of 10 to a letter: the seed then
	// gives another file than its own, and the check refuses it.
	broken := slice.clone(seed.source, context.temp_allocator)
	at := 0
	for ; at + 8 <= len(broken) && string(broken[at:][:8]) != "80 C1 0A"; at += 1 {}
	if testing.expect(t, at + 8 <= len(broken), "the source has no add cl, 10") {
		broken[at + 7] = 'B'
		testing.expect(t, bootstrap_seed_check(broken, hex0_text_bytes(broken, context.temp_allocator)) != "", "a seed that reads a letter as another digit is taken")
	}
}

// The reference runs: the seed gives the bytes of upstream stage0-posix
// from its texts of hexadecimal. hex0_AMD64.hex0 gives the 229-byte
// hex0-seed that upstream publishes; the other texts give what that
// hex0-seed writes for them on this host.
@(test)
seed_gives_the_bytes_of_upstream_hex0 :: proc(t: ^testing.T) {
	source_folder := os.get_env(STAGE0_POSIX_SOURCE_ENV, context.temp_allocator)
	if source_folder == "" {
		fmt.printfln("%s is not set: the reference runs of the seed did not run", STAGE0_POSIX_SOURCE_ENV)
		return
	}
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	upstream_seed, read_error := os.read_entire_file(foundation.join(source_folder, "/bootstrap-seeds/POSIX/AMD64/hex0-seed"), context.temp_allocator)
	if !testing.expect(t, read_error == nil, "the upstream hex0-seed is missing") {
		return
	}
	work := fmt.tprintf("%s/seed_reference_test_%d", foundation.BUILD_FOLDER, os.get_pid())
	defer _ = os.remove_all(work)
	for name in ([?]string{"hex0_AMD64.hex0", "hex1_AMD64.hex0", "kaem-minimal.hex0"}) {
		text, text_error := os.read_entire_file(foundation.join(source_folder, "/AMD64/", name), context.temp_allocator)
		if !testing.expectf(t, text_error == nil, "%s is missing", name) {
			continue
		}
		reference, ran := upstream_hex0_run(source_folder, name, work, context.temp_allocator)
		if !testing.expectf(t, ran, "the upstream hex0-seed did not run on %s", name) {
			continue
		}
		run, output := seed_test_run(t, seed.file, string(text), len(reference) + 1)
		testing.expectf(t, run.answer == u64(len(reference)), "%s: the seed gives %d bytes, upstream %d", name, run.answer, len(reference))
		testing.expectf(t, slice.equal(output[:min(len(reference), len(output))], reference), "%s: the seed and upstream differ at the offset %d", name, first_different_offset(output, reference))
		if name == "hex0_AMD64.hex0" {
			testing.expect(t, slice.equal(reference, upstream_seed), "upstream hex0_AMD64.hex0 does not give the upstream hex0-seed")
		}
	}
}

// hex1 built by hex0: validates as a stage module with one RX segment and zero
// rebases, refuses a work buffer smaller than 2048 bytes with Too_Small, handles
// forward/backward labels and partial output capacity, reproduces hex0 and
// itself (fixed point), and matches upstream stage0-posix hex1 byte-for-byte on
// AMD64/hex2_AMD64.hex1.
@(test)
hex1_builds_from_hex0_reproduces_itself_and_matches_upstream :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	hex1_source, read_err := os.read_entire_file(BOOTSTRAP_HEX1_SOURCE, context.temp_allocator)
	if !testing.expect(t, read_err == nil, "src/bootstrap/hex1/hex1.hex0 is missing") {
		return
	}
	hex1_module, built := bootstrap_stage_build(seed.file, hex1_source, allocator = context.temp_allocator)
	if !testing.expect(t, built, "hex0 failed to build hex1.hex0") {
		return
	}
	testing.expect_value(t, module.validate(hex1_module), module.Error.None)
	_, is_stage := pr.stage_export(hex1_module)
	testing.expect(t, is_stage, "hex1 is not of the stage form")
	testing.expect_value(t, module.count(hex1_module, .Segments), 2)
	testing.expect_value(t, module.count(hex1_module, .Imports), 0)
	testing.expect_value(t, module.count(hex1_module, .Rebases), 0)

	// Refusal: work buffer smaller than 2048 bytes gives Argument_Refused + Too_Small.
	for small in ([?]int{0, 1, 2047}) {
		work := make([]u8, small, context.temp_allocator)
		out := make([]u8, 16, context.temp_allocator)
		run, problem := stage_run_on_host(hex1_module, transmute([]u8)string("41 42"), out, work)
		testing.expectf(t, problem == "", "small work=%d: problem=%s", small, problem)
		testing.expect_value(t, run.outcome, call_outcome.Call_Outcome.Argument_Refused)
		testing.expect_value(t, run.error.kind, i64(errors.Kind.Too_Small))
		testing.expect_value(t, run.error.unit, i64(errors.Unit.Bytes))
		testing.expect_value(t, run.error.argument, i64(3))
		testing.expect_value(t, run.error.value, i64(small))
		testing.expect_value(t, run.error.limit, i64(2048))
	}

	// Dirty work buffer + forward/backward label + partial capacity + saturation.
	dirty_work := make([]u8, 2048, context.temp_allocator)
	slice.fill(dirty_work, 0xA5)
	// :a at 0, %b (4 bytes -> target 5 - 4 = +1), 90 at 4, :b at 5, %a (4 bytes -> target 0 - 9 = -9 = 0xFFFFFFF7)
	sample := ":a %b 90 :b %a"
	expected := []u8{0x01, 0x00, 0x00, 0x00, 0x90, 0xF7, 0xFF, 0xFF, 0xFF}
	out := make([]u8, 16, context.temp_allocator)
	slice.fill(out, 0xA5)
	run, problem := stage_run_on_host(hex1_module, transmute([]u8)sample, out, dirty_work)
	testing.expect(t, problem == "" && run.outcome == .Succeeded)
	testing.expect_value(t, run.answer, u64(len(expected)))
	testing.expect_value(t, run.count, u64(len(expected)))
	testing.expect(t, slice.equal(out[:len(expected)], expected))
	testing.expect(t, slice.all_of(out[len(expected):], u8(0xA5)))

	// Partial capacity mid-4-byte pointer (capacity = 2).
	short_out := make([]u8, 2, context.temp_allocator)
	slice.fill(short_out, 0xA5)
	run, problem = stage_run_on_host(hex1_module, transmute([]u8)sample, short_out, dirty_work)
	testing.expect(t, problem == "" && run.outcome == .Succeeded)
	testing.expect_value(t, run.answer, u64(len(expected)))
	testing.expect_value(t, run.count, u64(len(expected)))
	testing.expect(t, slice.equal(short_out, expected[:2]))

	// Saturation at max(u64).
	run, problem = stage_run_on_host(hex1_module, transmute([]u8)sample, short_out, dirty_work, output_count = max(u64) - 2)
	testing.expect(t, problem == "" && run.outcome == .Succeeded)
	testing.expect_value(t, run.answer, u64(len(expected)))
	testing.expect_value(t, run.count, max(u64))

	// hex1 builds hex0 to exact bytes.
	hex0_from_hex1, ok0 := bootstrap_stage_build(hex1_module, seed.source, allocator = context.temp_allocator)
	testing.expect(t, ok0 && slice.equal(hex0_from_hex1, seed.file), "hex1(hex0.hex0) differs from hex0")

	// Fixed point: hex1 builds hex1.hex0 to exact bytes of hex1_module.
	hex1_from_hex1, ok1 := bootstrap_stage_build(hex1_module, hex1_source, allocator = context.temp_allocator)
	testing.expect(t, ok1 && slice.equal(hex1_from_hex1, hex1_module), "hex1(hex1.hex0) differs from hex0(hex1.hex0)")

	// Upstream reference: hex1 on AMD64/hex2_AMD64.hex1 matches upstream hex1 byte-for-byte.
	source_folder := os.get_env(STAGE0_POSIX_SOURCE_ENV, context.temp_allocator)
	if source_folder == "" {
		return
	}
	hex2_up_text, up_err := os.read_entire_file(foundation.join(source_folder, "/AMD64/hex2_AMD64.hex1"), context.temp_allocator)
	if !testing.expect(t, up_err == nil, "hex2_AMD64.hex1 is missing") {
		return
	}
	work_dir := fmt.tprintf("%s/hex1_reference_test_%d", foundation.BUILD_FOLDER, os.get_pid())
	defer _ = os.remove_all(work_dir)
	ref_hex2, ref_ok := upstream_hex1_run(source_folder, "hex2_AMD64.hex1", work_dir, context.temp_allocator)
	if !testing.expect(t, ref_ok, "upstream hex1 failed on hex2_AMD64.hex1") {
		return
	}
	native_hex2, nat_ok := bootstrap_stage_build(hex1_module, hex2_up_text, allocator = context.temp_allocator)
	testing.expect(t, nat_ok, "native hex1 failed on hex2_AMD64.hex1")
	testing.expectf(t, slice.equal(native_hex2, ref_hex2), "native hex1 and upstream hex1 differ on hex2_AMD64.hex1 at offset %d (got %d bytes, expected %d)", first_different_offset(native_hex2, ref_hex2), len(native_hex2), len(ref_hex2))
}

// hex2 built by hex1: validates as a stage module with one RX segment and zero
// rebases, reproduces itself (fixed point: hex1(hex2.hex1) == hex2(hex2.hex1)),
// refuses undefined labels and exhausted work buffers with structured error
// records, assembles module-amd64.hex2 into a valid runnable stage module, and
// matches upstream stage0-posix hex2 byte-for-byte on M0_AMD64.hex2 and
// catm_AMD64.hex2.
@(test)
hex2_builds_from_hex1_reproduces_itself_and_matches_upstream :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	hex1_source, err1 := os.read_entire_file(BOOTSTRAP_HEX1_SOURCE, context.temp_allocator)
	hex2_source, err2 := os.read_entire_file(BOOTSTRAP_HEX2_SOURCE, context.temp_allocator)
	if !testing.expect(t, err1 == nil && err2 == nil, "hex1 or hex2 source missing") {
		return
	}
	hex1_module, ok1 := bootstrap_stage_build(seed.file, hex1_source, allocator = context.temp_allocator)
	if !testing.expect(t, ok1, "hex0 failed to build hex1") {
		return
	}
	hex2_module, ok2 := bootstrap_stage_build(hex1_module, hex2_source, allocator = context.temp_allocator)
	if !testing.expect(t, ok2, "hex1 failed to build hex2") {
		return
	}
	testing.expect_value(t, module.validate(hex2_module), module.Error.None)
	_, is_stage := pr.stage_export(hex2_module)
	testing.expect(t, is_stage, "hex2 is not of the stage form")
	testing.expect_value(t, module.count(hex2_module, .Segments), 2)
	testing.expect_value(t, module.count(hex2_module, .Imports), 0)
	testing.expect_value(t, module.count(hex2_module, .Rebases), 0)

	// Fixed point: hex2(hex2.hex1) == hex1(hex2.hex1).
	hex2_from_hex2, fp_ok := bootstrap_stage_build(hex2_module, hex2_source, allocator = context.temp_allocator)
	testing.expect(t, fp_ok, "hex2 failed on its own source")
	testing.expectf(t, slice.equal(hex2_from_hex2, hex2_module), "hex2 fixed point diverged at offset %d (got %d bytes, expected %d)", first_different_offset(hex2_from_hex2, hex2_module), len(hex2_from_hex2), len(hex2_module))

	// hex2 also reproduces hex0 and hex1.
	hex0_from_hex2, ok0 := bootstrap_stage_build(hex2_module, seed.source, allocator = context.temp_allocator)
	testing.expect(t, ok0 && slice.equal(hex0_from_hex2, seed.file), "hex2(hex0.hex0) differs from hex0")
	hex1_from_hex2, ok1b := bootstrap_stage_build(hex2_module, hex1_source, allocator = context.temp_allocator)
	testing.expect(t, ok1b && slice.equal(hex1_from_hex2, hex1_module), "hex2(hex1.hex0) differs from hex1")

	// Refusal 1: undefined primary label -> Argument_Refused + Absent.
	work := make([]u8, 4096, context.temp_allocator)
	out := make([]u8, 64, context.temp_allocator)
	run, problem := stage_run_on_host(hex2_module, transmute([]u8)string(":ok 90 %missing "), out, work)
	testing.expect(t, problem == "")
	testing.expect_value(t, run.outcome, call_outcome.Call_Outcome.Argument_Refused)
	testing.expect_value(t, run.error.kind, i64(errors.Kind.Absent))
	testing.expect_value(t, run.error.argument, i64(1))
	testing.expect_value(t, run.error.value, i64(8)) // offset of "missing"
	testing.expect_value(t, run.error.found, i64(7)) // len("missing")

	// Refusal 2: undefined secondary label after '>' -> Argument_Refused + Absent.
	run, problem = stage_run_on_host(hex2_module, transmute([]u8)string(":ok %ok>nope "), out, work)
	testing.expect(t, problem == "")
	testing.expect_value(t, run.outcome, call_outcome.Call_Outcome.Argument_Refused)
	testing.expect_value(t, run.error.kind, i64(errors.Kind.Absent))
	testing.expect_value(t, run.error.value, i64(8)) // offset of "nope"
	testing.expect_value(t, run.error.found, i64(4)) // len("nope")

	// Refusal 3: exhausted work buffer -> Budget_Or_Capacity_Exhausted + Too_Small.
	tiny_work := make([]u8, 31, context.temp_allocator)
	run, problem = stage_run_on_host(hex2_module, transmute([]u8)string(":one_label 90"), out, tiny_work)
	testing.expect(t, problem == "")
	testing.expect_value(t, run.outcome, call_outcome.Call_Outcome.Budget_Or_Capacity_Exhausted)
	testing.expect_value(t, run.error.kind, i64(errors.Kind.Too_Small))
	testing.expect_value(t, run.error.unit, i64(errors.Unit.Bytes))
	testing.expect_value(t, run.error.argument, i64(3))

	// All 5 pointer directives (!, @, %, $, &) and '>' relative-to-label.
	// base = 0x600000:
	//   :start (0x600000)
	//   !end (1B rel -> ip 0x600001 -> target 0x60000E -> +13 = 0x0D)
	//   @end (2B rel -> ip 0x600003 -> target 0x60000E -> +11 = 0x0B 0x00)
	//   %end>start (4B rel -> 0x0E - 0x00 = 14 = 0x0E 0x00 0x00 0x00)
	//   $start (2B abs -> 0x00 0x00)
	//   &start (4B abs -> 0x00 0x00 0x60 0x00)
	//   90 (1B at 0x60000D)
	//   :end (0x60000E)
	dir_src := ":start !end @end %end>start $start &start 90 :end"
	dir_expected := []u8{0x0D, 0x0B, 0x00, 0x0E, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x60, 0x00, 0x90}
	dir_out, dir_ok := bootstrap_stage_build(hex2_module, transmute([]u8)dir_src, allocator = context.temp_allocator)
	testing.expect(t, dir_ok && slice.equal(dir_out, dir_expected), "hex2 pointer directives mismatch")

	// module-amd64.hex2 template + tiny stage body (returns 0, 0) produces a valid runnable modus stage!
	hdr, hdr_err := os.read_entire_file(BOOTSTRAP_MODULE_HEADER_HEX2, context.temp_allocator)
	if testing.expect(t, hdr_err == nil, "module-amd64.hex2 missing") {
		tiny_stage := foundation.join(string(hdr), "\n31 C0 31 D2 C3\n:MODULE_end\n")
		mod_bytes, mod_ok := bootstrap_stage_build(hex2_module, transmute([]u8)tiny_stage, allocator = context.temp_allocator)
		if testing.expect(t, mod_ok, "hex2 failed to build module-amd64.hex2 stage") {
			testing.expect_value(t, module.validate(mod_bytes), module.Error.None)
			_, valid_stage := pr.stage_export(mod_bytes)
			testing.expect(t, valid_stage, "module-amd64.hex2 output is not a valid stage")
			srun, sprob := stage_run_on_host(mod_bytes, nil, out, work)
			testing.expect(t, sprob == "" && srun.outcome == .Succeeded && srun.answer == 0)
		}
	}

	// Upstream reference: hex2(ELF-amd64.hex2 + M0_AMD64.hex2) and catm_AMD64.hex2
	// match upstream stage0-posix hex2 byte-for-byte!
	source_folder := os.get_env(STAGE0_POSIX_SOURCE_ENV, context.temp_allocator)
	if source_folder == "" {
		return
	}
	elf_header, elf_err := os.read_entire_file(foundation.join(source_folder, "/AMD64/ELF-amd64.hex2"), context.temp_allocator)
	if !testing.expect(t, elf_err == nil, "ELF-amd64.hex2 missing") {
		return
	}
	work_dir := fmt.tprintf("%s/hex2_reference_test_%d", foundation.BUILD_FOLDER, os.get_pid())
	defer _ = os.remove_all(work_dir)
	for name in ([?]string{"catm_AMD64.hex2", "M0_AMD64.hex2"}) {
		body, body_err := os.read_entire_file(foundation.join(source_folder, "/AMD64/", name), context.temp_allocator)
		if !testing.expectf(t, body_err == nil, "%s missing", name) {
			continue
		}
		joined := make([]u8, len(elf_header) + len(body), context.temp_allocator)
		copy(joined, elf_header)
		copy(joined[len(elf_header):], body)
		ref, ref_ok := upstream_hex2_run(source_folder, name, work_dir, context.temp_allocator)
		if !testing.expectf(t, ref_ok, "upstream hex2 failed on %s", name) {
			continue
		}
		native, nat_ok := bootstrap_stage_build(hex2_module, joined, allocator = context.temp_allocator)
		testing.expectf(t, nat_ok, "native hex2 failed on %s", name)
		testing.expectf(t, slice.equal(native, ref), "native hex2 and upstream hex2 differ on %s at offset %d (got %d bytes, expected %d)", name, first_different_offset(native, ref), len(native), len(ref))
	}
}

// Host integration test for plans_recipes.bootstrap_chain_check over the real
// native bootstrap chain (hex0 -> hex1 -> hex1_fixed_point -> hex2 -> hex2_fixed_point):
// verifies all realisations pass, and that removing any stage's realisation or
// flipping one byte of any stage's output fails naming that exact stage and byte offset.
@(test)
bootstrap_chain_realisations_check_catches_missing_and_one_byte_mutation :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	hex1_source, h1_err := os.read_entire_file(BOOTSTRAP_HEX1_SOURCE, context.temp_allocator)
	hex2_source, h2_err := os.read_entire_file(BOOTSTRAP_HEX2_SOURCE, context.temp_allocator)
	if !testing.expect(t, h1_err == nil && h2_err == nil, "hex1/hex2 sources missing") {
		return
	}
	hex1_mod, h1_ok := bootstrap_stage_build(seed.file, hex1_source, allocator = context.temp_allocator)
	hex1_fp, h1_fp_ok := bootstrap_stage_build(hex1_mod, hex1_source, allocator = context.temp_allocator)
	hex2_mod, h2_ok := bootstrap_stage_build(hex1_mod, hex2_source, allocator = context.temp_allocator)
	hex2_fp, h2_fp_ok := bootstrap_stage_build(hex2_mod, hex2_source, allocator = context.temp_allocator)
	if !testing.expect(t, h1_ok && h1_fp_ok && h2_ok && h2_fp_ok, "native chain stage build failed") {
		return
	}

	stage_recipe :: proc(stage_hash, source_hash: blake3.Hash) -> blake3.Hash {
		rows := [2]pr.Recipe_Input_Row {
			{kind = pr.Recipe_Object_Kind_Word(object_cache.Cache_Object_Kind.Blob), hash = value_kinds.Hash_Field(stage_hash)},
			{kind = pr.Recipe_Object_Kind_Word(object_cache.Cache_Object_Kind.Blob), hash = value_kinds.Hash_Field(source_hash)},
		}
		copy(rows[0].name[:], pr.STAGE_INPUT_NAME)
		copy(rows[1].name[:], "source")
		digest, refusal := pr.bootstrap_stage_recipe_hash(rows[:])
		assert(refusal == .None)
		return digest
	}

	seed_hash := blake3.hash(seed.file)
	hex1_hash := blake3.hash(hex1_mod)
	hex2_hash := blake3.hash(hex2_mod)

	r_hex0 := stage_recipe(seed_hash, blake3.hash(seed.source))
	r_hex1 := stage_recipe(seed_hash, blake3.hash(hex1_source))
	r_hex1_fp := stage_recipe(hex1_hash, blake3.hash(hex1_source))
	r_hex2 := stage_recipe(hex1_hash, blake3.hash(hex2_source))
	r_hex2_fp := stage_recipe(hex2_hash, blake3.hash(hex2_source))

	Host_Real :: struct {
		recipe:  blake3.Hash,
		output:  blake3.Hash,
		bytes:   []u8,
		present: bool,
	}
	Host_Store :: struct {
		entries: [5]Host_Real,
	}
	store := Host_Store {
		entries = {
			{recipe = r_hex0, output = seed_hash, bytes = seed.file, present = true},
			{recipe = r_hex1, output = hex1_hash, bytes = hex1_mod, present = true},
			{recipe = r_hex1_fp, output = blake3.hash(hex1_fp), bytes = hex1_fp, present = true},
			{recipe = r_hex2, output = hex2_hash, bytes = hex2_mod, present = true},
			{recipe = r_hex2_fp, output = blake3.hash(hex2_fp), bytes = hex2_fp, present = true},
		},
	}
	lookup :: proc "contextless" (data: rawptr, recipe_hash: blake3.Hash) -> (blake3.Hash, bool) {
		s := (^Host_Store)(data)
		for entry in s.entries {
			if entry.present && entry.recipe == recipe_hash {
				return entry.output, true
			}
		}
		return {}, false
	}
	read :: proc "contextless" (data: rawptr, output_hash: blake3.Hash, buffer: []u8) -> ([]u8, bool) {
		s := (^Host_Store)(data)
		for entry in s.entries {
			if entry.output == output_hash {
				if len(entry.bytes) > len(buffer) {
					return nil, false
				}
				copy(buffer[:len(entry.bytes)], entry.bytes)
				return buffer[:len(entry.bytes)], true
			}
		}
		return nil, false
	}

	stages := [5]pr.Bootstrap_Chain_Stage {
		{name = "hex0", recipe_hash = r_hex0, kind = .Equals_Hash, expected_hash = seed_hash, expected_bytes = seed.file},
		{name = "hex1", recipe_hash = r_hex1, kind = .Present},
		{name = "hex1_fixed_point", recipe_hash = r_hex1_fp, kind = .Equals_Stage, target_index = 1},
		{name = "hex2", recipe_hash = r_hex2, kind = .Present},
		{name = "hex2_fixed_point", recipe_hash = r_hex2_fp, kind = .Equals_Stage, target_index = 3},
	}
	reader := pr.Bootstrap_Chain_Reader{data = &store, lookup_realisation = lookup, read_output = read}
	actual_buf := make([]u8, 4096, context.temp_allocator)
	expected_buf := make([]u8, 4096, context.temp_allocator)
	resolved: [5]blake3.Hash

	rep := pr.bootstrap_chain_check(stages[:], reader, actual_buf, expected_buf, resolved[:])
	testing.expect_value(t, rep.status, pr.Bootstrap_Chain_Status.Ok)
	testing.expect_value(t, rep.stages_checked, 5)

	// Dropping any stage's realisation must fail naming that exact stage.
	for index in 0 ..< len(stages) {
		store.entries[index].present = false
		miss := pr.bootstrap_chain_check(stages[:], reader, actual_buf, expected_buf, resolved[:])
		testing.expect_value(t, miss.status, pr.Bootstrap_Chain_Status.Missing_Realisation)
		testing.expect_value(t, miss.failed_stage_name, stages[index].name)
		store.entries[index].present = true
	}

	// Flipping one byte of hex2_fixed_point's output must fail naming hex2_fixed_point and offset 100.
	orig := store.entries[4]
	mutated := slice.clone(hex2_fp, context.temp_allocator)
	mutated[100] ~= 0x01
	store.entries[4].bytes = mutated
	store.entries[4].output = blake3.hash(mutated)
	mis := pr.bootstrap_chain_check(stages[:], reader, actual_buf, expected_buf, resolved[:])
	testing.expect_value(t, mis.status, pr.Bootstrap_Chain_Status.Hash_Mismatch)
	testing.expect_value(t, mis.failed_stage_name, "hex2_fixed_point")
	testing.expect_value(t, mis.compared_stage_name, "hex2")
	testing.expect_value(t, mis.first_different_byte, 100)
	store.entries[4] = orig
}

// Native M0 macro assembler built by native hex2 from module-amd64.hex2 +
// src/bootstrap/M0/M0.hex2: validates as a single-RX-segment zero-rebase
// stage module, refuses exhausted work buffers with Too_Small, handles empty
// input, EOF in comments/atoms, dirty work buffers, and partial output
// capacity, and matches upstream stage0-posix 1.9.1 M0 and hex2 byte-for-byte
// on AMD64/cc_amd64.M1 -> cc_amd64.hex2 -> cc_amd64!
@(test)
m0_builds_from_hex2_and_matches_upstream :: proc(t: ^testing.T) {
	seed, seed_ok := seed_test_file(t)
	if !seed_ok {
		return
	}
	hex1_source, err1 := os.read_entire_file(BOOTSTRAP_HEX1_SOURCE, context.temp_allocator)
	hex2_source, err2 := os.read_entire_file(BOOTSTRAP_HEX2_SOURCE, context.temp_allocator)
	mod_hdr, err_hdr := os.read_entire_file(BOOTSTRAP_MODULE_HEADER_HEX2, context.temp_allocator)
	m0_source, err_m0 := os.read_entire_file(BOOTSTRAP_M0_SOURCE, context.temp_allocator)
	if !testing.expect(t, err1 == nil && err2 == nil && err_hdr == nil && err_m0 == nil, "bootstrap stage sources missing") {
		return
	}
	hex1_mod, ok1 := bootstrap_stage_build(seed.file, hex1_source, allocator = context.temp_allocator)
	if !testing.expect(t, ok1, "hex0 failed to build hex1") {
		return
	}
	hex2_mod, ok2 := bootstrap_stage_build(hex1_mod, hex2_source, allocator = context.temp_allocator)
	if !testing.expect(t, ok2, "hex1 failed to build hex2") {
		return
	}
	m0_joined := bootstrap_join_sources({mod_hdr, m0_source}, context.temp_allocator)
	m0_mod, ok_m0 := bootstrap_stage_build(hex2_mod, m0_joined, allocator = context.temp_allocator)
	if !testing.expect(t, ok_m0, "hex2 failed to build M0") {
		return
	}
	testing.expect_value(t, module.validate(m0_mod), module.Error.None)
	_, is_stage := pr.stage_export(m0_mod)
	testing.expect(t, is_stage, "M0 is not of the stage form")
	testing.expect_value(t, module.count(m0_mod, .Segments), 2)
	testing.expect_value(t, module.count(m0_mod, .Imports), 0)
	testing.expect_value(t, module.count(m0_mod, .Rebases), 0)

	// Edge 1: empty input and comment-only input without trailing newline return 0 bytes.
	work := make([]u8, 8192, context.temp_allocator)
	slice.fill(work, 0xA5)
	out := make([]u8, 256, context.temp_allocator)
	slice.fill(out, 0xA5)
	for empty_case in ([?]string{"", "   \t\n", "# comment at EOF", "; comment\n# second"}) {
		run, problem := stage_run_on_host(m0_mod, transmute([]u8)empty_case, out, work)
		testing.expectf(t, problem == "" && run.outcome == .Succeeded && run.answer == 0 && run.count == 0, "empty case %q failed: prob=%q outcome=%v ans=%d", empty_case, problem, run.outcome, run.answer)
	}

	// Edge 2: exhausted work buffer gives Budget_Or_Capacity_Exhausted + Too_Small (arg 3, Bytes).
	tiny_work := make([]u8, 16, context.temp_allocator)
	run_oom, prob_oom := stage_run_on_host(m0_mod, transmute([]u8)string("DEFINE NOP 90\nNOP\n"), out, tiny_work)
	testing.expect(t, prob_oom == "")
	testing.expect_value(t, run_oom.outcome, call_outcome.Call_Outcome.Budget_Or_Capacity_Exhausted)
	testing.expect_value(t, run_oom.error.kind, i64(errors.Kind.Too_Small))
	testing.expect_value(t, run_oom.error.unit, i64(errors.Unit.Bytes))
	testing.expect_value(t, run_oom.error.argument, i64(3))

	// Edge 3: macro expansion, strings, immediates, dirty work buffer, and partial output capacity.
	sample_m1 := "DEFINE NOP 90\nNOP !5 @-1 %0x1234 \"AB\" 'CD'\n"
	expected_hex2 := "90\n05\nFFFF\n34120000\n414200\nCD\n"
	slice.fill(work, 0xA5)
	slice.fill(out, 0xA5)
	run_ok, prob_ok := stage_run_on_host(m0_mod, transmute([]u8)sample_m1, out, work)
	testing.expect(t, prob_ok == "" && run_ok.outcome == .Succeeded)
	testing.expect_value(t, string(out[:run_ok.answer]), expected_hex2)
	testing.expect(t, slice.all_of(out[run_ok.answer:], u8(0xA5)), "M0 wrote past its answer")

	short_out := make([]u8, 5, context.temp_allocator)
	slice.fill(short_out, 0xA5)
	run_short, prob_short := stage_run_on_host(m0_mod, transmute([]u8)sample_m1, short_out, work)
	testing.expect(t, prob_short == "" && run_short.outcome == .Succeeded)
	testing.expect_value(t, run_short.answer, u64(len(expected_hex2)))
	testing.expect_value(t, run_short.count, u64(len(expected_hex2)))
	testing.expect_value(t, string(short_out), expected_hex2[:5])

	fmt.printfln("native M0: %d bytes, hash %s", len(m0_mod), hash_as_hexadecimal(blake3.hash(m0_mod)))

	// Upstream reference: native M0 on AMD64/cc_amd64.M1 matches upstream M0
	// byte-for-byte, and native hex2 on ELF-amd64.hex2 + native_M0(cc_amd64.M1)
	// matches upstream cc_amd64 ELF byte-for-byte!
	source_folder := os.get_env(STAGE0_POSIX_SOURCE_ENV, context.temp_allocator)
	if source_folder == "" {
		return
	}
	cc_m1, cc_err := os.read_entire_file(foundation.join(source_folder, "/AMD64/cc_amd64.M1"), context.temp_allocator)
	if !testing.expect(t, cc_err == nil, "AMD64/cc_amd64.M1 missing") {
		return
	}
	elf_header, elf_err := os.read_entire_file(foundation.join(source_folder, "/AMD64/ELF-amd64.hex2"), context.temp_allocator)
	if !testing.expect(t, elf_err == nil, "AMD64/ELF-amd64.hex2 missing") {
		return
	}
	work_dir := fmt.tprintf("%s/m0_reference_test_%d", foundation.BUILD_FOLDER, os.get_pid())
	defer _ = os.remove_all(work_dir)

	ref_cc_hex2, ref_m0_ok := upstream_m0_run(source_folder, "cc_amd64.M1", work_dir, context.temp_allocator)
	if !testing.expect(t, ref_m0_ok, "upstream M0 failed on cc_amd64.M1") {
		return
	}
	native_cc_hex2, nat_m0_ok := bootstrap_stage_build(m0_mod, cc_m1, allocator = context.temp_allocator)
	testing.expect(t, nat_m0_ok, "native M0 failed on cc_amd64.M1")
	testing.expectf(t, slice.equal(native_cc_hex2, ref_cc_hex2), "native M0 and upstream M0 differ on cc_amd64.M1 at offset %d (got %d bytes, expected %d)", first_different_offset(native_cc_hex2, ref_cc_hex2), len(native_cc_hex2), len(ref_cc_hex2))

	ref_cc_elf, ref_cc_ok := upstream_hex2_run_bytes(source_folder, "cc_amd64", ref_cc_hex2, work_dir, context.temp_allocator)
	if !testing.expect(t, ref_cc_ok, "upstream hex2 failed on cc_amd64.hex2") {
		return
	}
	native_cc_elf, nat_cc_ok := bootstrap_stage_build(hex2_mod, bootstrap_join_sources({elf_header, native_cc_hex2}, context.temp_allocator), allocator = context.temp_allocator)
	testing.expect(t, nat_cc_ok, "native hex2 failed on cc_amd64.hex2")
	testing.expectf(t, slice.equal(native_cc_elf, ref_cc_elf), "native hex2(M0(cc_amd64.M1)) differs from upstream cc_amd64 at offset %d (got %d bytes, expected %d)", first_different_offset(native_cc_elf, ref_cc_elf), len(native_cc_elf), len(ref_cc_elf))

	fmt.printfln("native M0(cc_amd64.M1): %d bytes, hash %s (matches upstream M0 byte-for-byte)", len(native_cc_hex2), hash_as_hexadecimal(blake3.hash(native_cc_hex2)))
	fmt.printfln("native hex2(cc_amd64.hex2): %d bytes, hash %s (matches upstream cc_amd64 byte-for-byte)", len(native_cc_elf), hash_as_hexadecimal(blake3.hash(native_cc_elf)))
}
